use crate::{CONTRACT_VERSION, PksHandle, hash_embedding};
use rusqlite::{Connection, OptionalExtension, TransactionBehavior, params};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
    collections::HashSet,
    ffi::{CStr, CString, c_char},
    path::{Path, PathBuf},
    ptr,
    time::Duration,
};

const EMBEDDING_DIMENSIONS: usize = 256;
const CHUNK_MAX_CHARS: usize = 1_800;
const CHUNK_OVERLAP_CHARS: usize = 180;
// Provisional operational threshold; tune with DL-15 storage measurements.
const WAL_MAINTENANCE_BYTES: u64 = 16 * 1024 * 1024;
const COMPACTION_THRESHOLD_BYTES: u64 = 16 * 1024 * 1024;
const COMPACTION_HEADROOM_BYTES: u64 = 64 * 1024 * 1024;
pub const EMBEDDED_SCHEMA_VERSION: u32 = 1;
pub const EMBEDDED_PARSER_VERSION: u32 = 1;
pub const EMBEDDED_TOKENIZER: &str = "unicode61";
pub const EMBEDDED_INDEX_GENERATION: i64 = 1;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct EmbeddedIndexVersion {
    pub schema_version: u32,
    pub parser_version: u32,
    pub chunk_max_chars: usize,
    pub chunk_overlap_chars: usize,
    pub embedding_provider: String,
    pub embedding_dimensions: usize,
    pub tokenizer: String,
    pub index_generation: i64,
}

impl EmbeddedIndexVersion {
    pub fn current() -> Self {
        Self {
            schema_version: EMBEDDED_SCHEMA_VERSION,
            parser_version: EMBEDDED_PARSER_VERSION,
            chunk_max_chars: CHUNK_MAX_CHARS,
            chunk_overlap_chars: CHUNK_OVERLAP_CHARS,
            embedding_provider: format!("hash-ngram-v1-{EMBEDDING_DIMENSIONS}"),
            embedding_dimensions: EMBEDDING_DIMENSIONS,
            tokenizer: EMBEDDED_TOKENIZER.to_string(),
            index_generation: EMBEDDED_INDEX_GENERATION,
        }
    }

    /// Deterministic SHA-256 fingerprint across schema, parser, chunking, embedding,
    /// tokenizer, and index generation parameters (DL-08).
    pub fn config_fingerprint(&self) -> String {
        let canonical = format!(
            "schema={}|parser={}|chunk={}:{}|emb={}:{}|tok={}|gen={}",
            self.schema_version,
            self.parser_version,
            self.chunk_max_chars,
            self.chunk_overlap_chars,
            self.embedding_provider,
            self.embedding_dimensions,
            self.tokenizer,
            self.index_generation,
        );
        digest_hex(&canonical)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct EmbeddedIndexVersionStatus {
    pub contract_version: u32,
    pub version: EmbeddedIndexVersion,
    pub config_fingerprint: String,
    pub previous_fingerprint: Option<String>,
    pub invalidation_scope: String,
    pub pending_reindex_count: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ShadowPromoteResult {
    pub contract_version: u32,
    pub promoted: bool,
    pub rollback_path: Option<String>,
    pub cleaned_stale_files: usize,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EmbeddedDocumentRequest {
    pub contract_version: Option<u32>,
    pub source_id: String,
    #[serde(default = "default_source_type")]
    pub source_type: String,
    pub source_name: Option<String>,
    pub root_uri: Option<String>,
    pub uri: String,
    pub title: String,
    pub text: Option<String>,
    pub created_at: Option<String>,
    pub modified_at: Option<String>,
    pub document_type: Option<String>,
    #[serde(default)]
    pub tags: Vec<String>,
    pub index_status: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FinalizeSourceRequest {
    pub contract_version: Option<u32>,
    pub source_id: String,
    #[serde(default)]
    pub seen_uris: Vec<String>,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EmbeddedIndexResponse {
    pub contract_version: u32,
    pub document_id: String,
    pub changed: bool,
    pub index_status: String,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FinalizeSourceResponse {
    pub contract_version: u32,
    pub source_id: String,
    pub deleted: usize,
    pub maintenance: Option<EmbeddedStorageMaintenance>,
}

/// Aggregate SQLite storage diagnostics only; never contains source paths or text.
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EmbeddedStorageMaintenance {
    pub page_size: u64,
    pub page_count: u64,
    pub freelist_count: u64,
    pub reclaimable_bytes: u64,
    pub wal_bytes_before: u64,
    pub wal_bytes_after: u64,
    pub checkpoint: &'static str,
    pub compaction: &'static str,
    pub index_generation: i64,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MaintainStorageRequest {
    pub contract_version: Option<u32>,
    pub available_disk_bytes: Option<u64>,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MaintainStorageResponse {
    pub contract_version: u32,
    pub maintenance: EmbeddedStorageMaintenance,
}

#[derive(Debug, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct EmbeddedRecoveryResult {
    pub contract_version: u32,
    pub recovered: bool,
    pub quarantined_path: Option<String>,
}

#[derive(Debug, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct EmbeddedIntegrityCheckResult {
    pub contract_version: u32,
    pub healthy: bool,
    pub detail: String,
}

#[derive(Debug, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ExpiredIndexPurgeResult {
    pub purged_documents: usize,
    pub purged_chunks: usize,
    pub purged_sync_states: usize,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PurgeSourceRequest {
    pub contract_version: Option<u32>,
    pub source_id: String,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PurgeSourceResponse {
    pub contract_version: u32,
    pub source_id: String,
    pub purged_documents: usize,
    pub purged_chunks: usize,
    pub purged_sync_states: usize,
    pub maintenance: Option<EmbeddedStorageMaintenance>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PurgeExpiredIndexDataRequest {
    pub contract_version: Option<u32>,
    #[serde(default = "default_retention_days")]
    pub retention_days: u32,
}

#[derive(Debug, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct PurgeExpiredIndexDataResponse {
    pub contract_version: u32,
    pub purged_documents: usize,
    pub purged_chunks: usize,
    pub purged_sync_states: usize,
}

fn default_retention_days() -> u32 {
    30
}

#[derive(Debug)]
struct Chunk {
    ordinal: usize,
    text: String,
    start_offset: usize,
    end_offset: usize,
    heading_path: Option<String>,
}

fn default_source_type() -> String {
    "local".to_string()
}

fn validate_contract(version: Option<u32>) -> rusqlite::Result<()> {
    if version.unwrap_or(CONTRACT_VERSION) == CONTRACT_VERSION {
        Ok(())
    } else {
        Err(rusqlite::Error::InvalidParameterName(
            "unsupported contractVersion".into(),
        ))
    }
}

fn digest_hex(value: &str) -> String {
    hex::encode(Sha256::digest(value.as_bytes()))
}

fn stable_id(prefix: &str, value: &str) -> String {
    format!("{prefix}_{}", &digest_hex(value)[..24])
}

fn database_now(db: &Connection) -> rusqlite::Result<String> {
    db.query_row("SELECT strftime('%Y-%m-%dT%H:%M:%fZ','now')", [], |row| {
        row.get(0)
    })
}

fn heading_level(line: &str) -> Option<(usize, &str)> {
    let trimmed = line.trim_start();
    let hashes = trimmed.chars().take_while(|c| *c == '#').count();
    if !(1..=6).contains(&hashes) {
        return None;
    }
    let rest = trimmed.get(hashes..)?;
    if !rest.starts_with(char::is_whitespace) {
        return None;
    }
    Some((hashes, rest.trim()))
}

fn sections(text: &str) -> Vec<(Option<String>, String)> {
    let mut result = Vec::new();
    let mut headings: Vec<String> = Vec::new();
    let mut current_heading: Option<String> = None;
    let mut buffer: Vec<&str> = Vec::new();

    let flush = |result: &mut Vec<(Option<String>, String)>,
                 heading: &Option<String>,
                 buffer: &mut Vec<&str>| {
        let body = buffer.join("\n");
        let body = body.trim();
        if !body.is_empty() {
            result.push((heading.clone(), body.to_string()));
        }
        buffer.clear();
    };

    for line in text.lines() {
        if let Some((level, title)) = heading_level(line) {
            flush(&mut result, &current_heading, &mut buffer);
            headings.truncate(level.saturating_sub(1));
            while headings.len() < level.saturating_sub(1) {
                headings.push(String::new());
            }
            if headings.len() == level.saturating_sub(1) {
                headings.push(title.to_string());
            } else {
                headings[level - 1] = title.to_string();
            }
            current_heading = Some(
                headings
                    .iter()
                    .filter(|part| !part.is_empty())
                    .cloned()
                    .collect::<Vec<_>>()
                    .join(" > "),
            );
        } else {
            buffer.push(line);
        }
    }
    flush(&mut result, &current_heading, &mut buffer);
    if result.is_empty() && !text.trim().is_empty() {
        result.push((None, text.trim().to_string()));
    }
    result
}

fn chunks(text: &str) -> Vec<Chunk> {
    let mut result = Vec::new();
    let mut ordinal = 0usize;
    let mut source_offset = 0usize;

    for (heading_path, section) in sections(text) {
        let chars = section.chars().collect::<Vec<_>>();
        let mut start = 0usize;
        while start < chars.len() {
            let end = (start + CHUNK_MAX_CHARS).min(chars.len());
            let part = chars[start..end]
                .iter()
                .collect::<String>()
                .trim()
                .to_string();
            if !part.is_empty() {
                result.push(Chunk {
                    ordinal,
                    text: part,
                    start_offset: source_offset + start,
                    end_offset: source_offset + end,
                    heading_path: heading_path.clone(),
                });
                ordinal += 1;
            }
            if end == chars.len() {
                break;
            }
            start += CHUNK_MAX_CHARS - CHUNK_OVERLAP_CHARS;
        }
        source_offset += chars.len() + 1;
    }
    result
}

fn migrate(db: &Connection) -> rusqlite::Result<()> {
    db.execute_batch(
        r#"
CREATE TABLE IF NOT EXISTS sources(
  id TEXT PRIMARY KEY,type TEXT NOT NULL,name TEXT NOT NULL,root_uri TEXT NOT NULL,
  config_json TEXT NOT NULL DEFAULT '{}',enabled INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL,updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS documents(
  id TEXT PRIMARY KEY,source_id TEXT NOT NULL,source_type TEXT NOT NULL,
  uri TEXT NOT NULL UNIQUE,canonical_uri TEXT NOT NULL,title TEXT NOT NULL,
  mime_type TEXT,created_at TEXT,modified_at TEXT,content_hash TEXT,size INTEGER,
  language TEXT,document_type TEXT,sensitivity TEXT DEFAULT 'normal',
  tags_json TEXT DEFAULT '[]',index_status TEXT NOT NULL DEFAULT 'pending',
  last_indexed_at TEXT,deleted_at TEXT,metadata_json TEXT DEFAULT '{}'
);
CREATE INDEX IF NOT EXISTS idx_documents_source ON documents(source_id,deleted_at);
CREATE INDEX IF NOT EXISTS idx_documents_type_date ON documents(document_type,modified_at);
CREATE TABLE IF NOT EXISTS chunks(
  id TEXT PRIMARY KEY,document_id TEXT NOT NULL,ordinal INTEGER NOT NULL,
  text TEXT NOT NULL,start_offset INTEGER,end_offset INTEGER,page INTEGER,
  heading_path TEXT,embedding_json TEXT,embedding_provider TEXT,
  embedding_dim INTEGER,content_hash TEXT NOT NULL,
  FOREIGN KEY(document_id) REFERENCES documents(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_chunks_document ON chunks(document_id,ordinal);
CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts USING fts5(
  chunk_id UNINDEXED,document_id UNINDEXED,title,text,tokenize='unicode61'
);
CREATE TABLE IF NOT EXISTS corrections(
  id TEXT PRIMARY KEY,target_id TEXT NOT NULL,field TEXT NOT NULL,
  old_value TEXT,new_value TEXT NOT NULL,reason TEXT,created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS medical_observations(
  id TEXT PRIMARY KEY,observation_type TEXT NOT NULL,value REAL NOT NULL,
  unit TEXT,observed_at TEXT,source_document_id TEXT NOT NULL,source_anchor TEXT,
  extraction_method TEXT NOT NULL,confidence REAL NOT NULL,
  verified INTEGER NOT NULL DEFAULT 0,created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS structured_records(
  id TEXT PRIMARY KEY,domain TEXT NOT NULL,record_type TEXT NOT NULL,
  entity_key TEXT NOT NULL,data_json TEXT NOT NULL,source_document_id TEXT,
  authority TEXT NOT NULL,confidence REAL NOT NULL,observed_at TEXT,
  created_at TEXT NOT NULL,updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS sync_state(
  source_id TEXT PRIMARY KEY,cursor TEXT,last_scan_at TEXT,last_error TEXT,
  stats_json TEXT DEFAULT '{}'
);
CREATE TABLE IF NOT EXISTS index_meta(
  key TEXT PRIMARY KEY,value TEXT NOT NULL,updated_at TEXT NOT NULL
);
"#,
    )
}

impl PksHandle {
    pub fn open_embedded(path: impl AsRef<Path>) -> rusqlite::Result<Self> {
        if let Some(parent) = path.as_ref().parent() {
            std::fs::create_dir_all(parent)
                .map_err(|error| rusqlite::Error::ToSqlConversionFailure(Box::new(error)))?;
        }
        let db = Connection::open(path)?;
        db.busy_timeout(Duration::from_secs(5))?;
        db.execute_batch(
            "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON; PRAGMA temp_store=MEMORY; PRAGMA journal_size_limit=16777216;",
        )?;
        migrate(&db)?;
        Self::reconcile_index_version(&db, &EmbeddedIndexVersion::current())?;
        Ok(Self::from_connection(db))
    }

    pub fn reconcile_index_generation(db: &Connection, expected: i64) -> rusqlite::Result<bool> {
        let mut version = EmbeddedIndexVersion::current();
        version.index_generation = expected;
        let scope = Self::reconcile_index_version(db, &version)?;
        Ok(scope != "none")
    }

    /// Compares persisted `index_meta` descriptor/fingerprint and `user_version` against
    /// `expected`. When drifted, performs targeted invalidation while preserving live
    /// searchable chunks/FTS until incremental re-indexing completes, and preserving
    /// soft-deleted tombstones and user-authored tables (`corrections`,
    /// `medical_observations`, `structured_records`).
    pub fn reconcile_index_version(
        db: &Connection,
        expected: &EmbeddedIndexVersion,
    ) -> rusqlite::Result<String> {
        let current_gen: i64 = db.pragma_query_value(None, "user_version", |r| r.get(0))?;
        let stored_desc_json: Option<String> = db
            .query_row(
                "SELECT value FROM index_meta WHERE key='index_version_descriptor'",
                [],
                |r| r.get(0),
            )
            .optional()?;
        let stored_fp: Option<String> = db
            .query_row(
                "SELECT value FROM index_meta WHERE key='config_fingerprint'",
                [],
                |r| r.get(0),
            )
            .optional()?;
        let expected_fp = expected.config_fingerprint();
        let expected_json = serde_json::to_string(expected)
            .map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?;
        let now = database_now(db)?;

        let write_meta = |conn: &Connection, prev_fp: Option<&str>, scope: &str| -> rusqlite::Result<()> {
            conn.execute(
                "INSERT INTO index_meta(key,value,updated_at) VALUES('index_version_descriptor',?1,?2)
                 ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_at=excluded.updated_at",
                params![expected_json, now],
            )?;
            conn.execute(
                "INSERT INTO index_meta(key,value,updated_at) VALUES('config_fingerprint',?1,?2)
                 ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_at=excluded.updated_at",
                params![expected_fp, now],
            )?;
            conn.execute(
                "INSERT INTO index_meta(key,value,updated_at) VALUES('last_invalidation_scope',?1,?2)
                 ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_at=excluded.updated_at",
                params![scope, now],
            )?;
            if let Some(prev) = prev_fp {
                conn.execute(
                    "INSERT INTO index_meta(key,value,updated_at) VALUES('previous_fingerprint',?1,?2)
                     ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_at=excluded.updated_at",
                    params![prev, now],
                )?;
            }
            conn.pragma_update(None, "user_version", expected.index_generation)?;
            Ok(())
        };

        // Fresh DB (user_version == 0 and no stored descriptor): initialize metadata cleanly.
        if current_gen == 0 && stored_desc_json.is_none() {
            write_meta(db, None, "none")?;
            return Ok("none".to_string());
        }

        // Legacy DB created before index_meta existed with matching generation: backfill without invalidating.
        if current_gen == expected.index_generation && stored_desc_json.is_none() && stored_fp.is_none() {
            write_meta(db, None, "none")?;
            return Ok("none".to_string());
        }

        // Already up to date.
        if current_gen == expected.index_generation && stored_fp.as_deref() == Some(expected_fp.as_str()) {
            return Ok("none".to_string());
        }

        let stored_desc: Option<EmbeddedIndexVersion> = stored_desc_json
            .as_deref()
            .and_then(|raw| serde_json::from_str(raw).ok());

        let scope = match stored_desc.as_ref() {
            Some(prev)
                if prev.schema_version == expected.schema_version
                    && prev.index_generation == expected.index_generation
                    && prev.tokenizer == expected.tokenizer
                    && (prev.parser_version != expected.parser_version
                        || prev.chunk_max_chars != expected.chunk_max_chars
                        || prev.chunk_overlap_chars != expected.chunk_overlap_chars
                        || prev.embedding_provider != expected.embedding_provider
                        || prev.embedding_dimensions != expected.embedding_dimensions) =>
            {
                "content_chunks"
            }
            _ => "schema_generation",
        };

        db.execute_batch("BEGIN IMMEDIATE;")?;
        let res = (|| -> rusqlite::Result<()> {
            if scope == "content_chunks" {
                db.execute(
                    "UPDATE documents SET content_hash=NULL, index_status='pending'
                     WHERE deleted_at IS NULL AND index_status != 'metadata_only'",
                    [],
                )?;
            } else {
                db.execute(
                    "UPDATE documents SET content_hash=NULL, index_status='pending'
                     WHERE deleted_at IS NULL",
                    [],
                )?;
            }
            write_meta(db, stored_fp.as_deref(), scope)?;
            db.execute_batch("COMMIT;")?;
            Ok(())
        })();
        if res.is_err() {
            let _ = db.execute_batch("ROLLBACK;");
        }
        res.map(|()| scope.to_string())
    }

    pub fn index_generation(&self) -> rusqlite::Result<i64> {
        self.db.pragma_query_value(None, "user_version", |r| r.get(0))
    }

    pub fn index_version_status(&self) -> rusqlite::Result<EmbeddedIndexVersionStatus> {
        let version: EmbeddedIndexVersion = self
            .db
            .query_row(
                "SELECT value FROM index_meta WHERE key='index_version_descriptor'",
                [],
                |r| r.get::<_, String>(0),
            )
            .optional()?
            .and_then(|raw| serde_json::from_str(&raw).ok())
            .unwrap_or_else(EmbeddedIndexVersion::current);
        let config_fingerprint = self
            .db
            .query_row(
                "SELECT value FROM index_meta WHERE key='config_fingerprint'",
                [],
                |r| r.get::<_, String>(0),
            )
            .optional()?
            .unwrap_or_else(|| version.config_fingerprint());
        let previous_fingerprint = self
            .db
            .query_row(
                "SELECT value FROM index_meta WHERE key='previous_fingerprint'",
                [],
                |r| r.get::<_, String>(0),
            )
            .optional()?;
        let invalidation_scope = self
            .db
            .query_row(
                "SELECT value FROM index_meta WHERE key='last_invalidation_scope'",
                [],
                |r| r.get::<_, String>(0),
            )
            .optional()?
            .unwrap_or_else(|| "none".to_string());
        let pending_reindex_count: i64 = self.db.query_row(
            "SELECT COUNT(*) FROM documents WHERE deleted_at IS NULL AND index_status='pending'",
            [],
            |r| r.get(0),
        )?;
        Ok(EmbeddedIndexVersionStatus {
            contract_version: CONTRACT_VERSION,
            version,
            config_fingerprint,
            previous_fingerprint,
            invalidation_scope,
            pending_reindex_count: pending_reindex_count.max(0) as usize,
        })
    }

    /// Computes a same-directory shadow DB path so atomic `rename` stays on the same filesystem.
    pub fn shadow_database_path(live_path: impl AsRef<Path>, target_generation: i64) -> PathBuf {
        let live = live_path.as_ref();
        let file_name = live
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("knowledge.db");
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        live.with_file_name(format!(
            "{file_name}.gen-{target_generation}.shadow-{stamp}-{}",
            std::process::id()
        ))
    }

    /// Opens a fresh shadow embedded DB for `target_version` in the same directory as `live_path`.
    /// Copies preserved user-authored records (`corrections`, verified `medical_observations`,
    /// `user_correction` `structured_records`) from `live_path` if present so atomic promotion
    /// never drops Class B user data.
    pub fn open_shadow_embedded(
        live_path: impl AsRef<Path>,
        target_version: &EmbeddedIndexVersion,
    ) -> rusqlite::Result<(Self, PathBuf)> {
        let live = live_path.as_ref();
        let shadow_path = Self::shadow_database_path(live, target_version.index_generation);
        if let Some(parent) = shadow_path.parent() {
            std::fs::create_dir_all(parent)
                .map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?;
        }
        let db = Connection::open(&shadow_path)?;
        db.busy_timeout(Duration::from_secs(5))?;
        db.execute_batch(
            "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON; PRAGMA temp_store=MEMORY; PRAGMA journal_size_limit=16777216;",
        )?;
        migrate(&db)?;
        Self::reconcile_index_version(&db, target_version)?;

        if live.exists()
            && let Ok(src) = Connection::open_with_flags(live, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)
        {
            let _ = db.execute_batch("BEGIN IMMEDIATE;");
            let copy_res = (|| -> rusqlite::Result<()> {
                if let Ok(mut stmt) = src.prepare(
                    "SELECT id,target_id,field,old_value,new_value,reason,created_at FROM corrections",
                ) {
                    let rows = stmt.query_map([], |r| {
                        Ok((
                            r.get::<_, String>(0)?,
                            r.get::<_, String>(1)?,
                            r.get::<_, String>(2)?,
                            r.get::<_, Option<String>>(3)?,
                            r.get::<_, String>(4)?,
                            r.get::<_, Option<String>>(5)?,
                            r.get::<_, String>(6)?,
                        ))
                    })?;
                    for row in rows.flatten() {
                        db.execute(
                            "INSERT OR REPLACE INTO corrections(id,target_id,field,old_value,new_value,reason,created_at) VALUES(?1,?2,?3,?4,?5,?6,?7)",
                            params![row.0, row.1, row.2, row.3, row.4, row.5, row.6],
                        )?;
                    }
                }
                if let Ok(mut stmt) = src.prepare(
                    "SELECT id,observation_type,value,unit,observed_at,source_document_id,source_anchor,extraction_method,confidence,verified,created_at FROM medical_observations WHERE verified=1",
                ) {
                    let rows = stmt.query_map([], |r| {
                        Ok((
                            r.get::<_, String>(0)?,
                            r.get::<_, String>(1)?,
                            r.get::<_, f64>(2)?,
                            r.get::<_, Option<String>>(3)?,
                            r.get::<_, Option<String>>(4)?,
                            r.get::<_, String>(5)?,
                            r.get::<_, Option<String>>(6)?,
                            r.get::<_, String>(7)?,
                            r.get::<_, f64>(8)?,
                            r.get::<_, i64>(9)?,
                            r.get::<_, String>(10)?,
                        ))
                    })?;
                    for row in rows.flatten() {
                        db.execute(
                            "INSERT OR REPLACE INTO medical_observations(id,observation_type,value,unit,observed_at,source_document_id,source_anchor,extraction_method,confidence,verified,created_at) VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11)",
                            params![row.0, row.1, row.2, row.3, row.4, row.5, row.6, row.7, row.8, row.9, row.10],
                        )?;
                    }
                }
                if let Ok(mut stmt) = src.prepare(
                    "SELECT id,domain,record_type,entity_key,data_json,source_document_id,authority,confidence,observed_at,created_at,updated_at FROM structured_records WHERE authority='user_correction'",
                ) {
                    let rows = stmt.query_map([], |r| {
                        Ok((
                            r.get::<_, String>(0)?,
                            r.get::<_, String>(1)?,
                            r.get::<_, String>(2)?,
                            r.get::<_, String>(3)?,
                            r.get::<_, String>(4)?,
                            r.get::<_, Option<String>>(5)?,
                            r.get::<_, String>(6)?,
                            r.get::<_, f64>(7)?,
                            r.get::<_, Option<String>>(8)?,
                            r.get::<_, String>(9)?,
                            r.get::<_, String>(10)?,
                        ))
                    })?;
                    for row in rows.flatten() {
                        db.execute(
                            "INSERT OR REPLACE INTO structured_records(id,domain,record_type,entity_key,data_json,source_document_id,authority,confidence,observed_at,created_at,updated_at) VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11)",
                            params![row.0, row.1, row.2, row.3, row.4, row.5, row.6, row.7, row.8, row.9, row.10],
                        )?;
                    }
                }
                db.execute_batch("COMMIT;")?;
                Ok(())
            })();
            if copy_res.is_err() {
                let _ = db.execute_batch("ROLLBACK;");
            }
        }

        Ok((Self::from_connection(db), shadow_path))
    }

    fn remove_sqlite_sidecars(path: &Path) {
        for suffix in ["-wal", "-shm"] {
            let mut sidecar = std::ffi::OsString::from(path);
            sidecar.push(suffix);
            let _ = std::fs::remove_file(Path::new(&sidecar));
        }
    }

    fn move_sqlite_sidecars(from: &Path, to: &Path) {
        for suffix in ["-wal", "-shm"] {
            let mut src = std::ffi::OsString::from(from);
            src.push(suffix);
            let src_path = Path::new(&src);
            if src_path.exists() {
                let mut dst = std::ffi::OsString::from(to);
                dst.push(suffix);
                let _ = std::fs::rename(src_path, Path::new(&dst));
            }
        }
    }

    /// Atomically promotes a verified shadow DB into `live_path` with rollback protection
    /// and stale generation cleanup (DL-08).
    pub fn promote_shadow_database(
        live_path: impl AsRef<Path>,
        shadow_path: impl AsRef<Path>,
        keep_rollback_count: usize,
    ) -> rusqlite::Result<ShadowPromoteResult> {
        let live = live_path.as_ref();
        let shadow = shadow_path.as_ref();
        if !shadow.exists() {
            return Err(rusqlite::Error::InvalidParameterName(
                "shadow database does not exist".into(),
            ));
        }

        // Verify shadow DB integrity and flush WAL before touching live DB.
        {
            let conn = Connection::open(shadow)?;
            conn.busy_timeout(Duration::from_secs(5))?;
            let quick: String = conn.query_row("PRAGMA quick_check(1)", [], |r| r.get(0))?;
            if quick != "ok" {
                return Err(rusqlite::Error::SqliteFailure(
                    rusqlite::ffi::Error::new(rusqlite::ffi::SQLITE_CORRUPT),
                    Some(quick),
                ));
            }
            conn.execute("INSERT INTO chunks_fts(chunks_fts) VALUES('integrity-check')", [])?;
            let _ = conn.execute_batch("PRAGMA wal_checkpoint(TRUNCATE);");
        }
        Self::remove_sqlite_sidecars(shadow);

        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let file_name = live
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("knowledge.db");

        let mut rollback_path: Option<PathBuf> = None;
        if live.exists() {
            let old_gen: i64 = Connection::open_with_flags(live, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)
                .ok()
                .and_then(|c| c.pragma_query_value(None, "user_version", |r| r.get(0)).ok())
                .unwrap_or(0);
            let backup = live.with_file_name(format!("{file_name}.gen-{old_gen}.prev-{stamp}"));
            std::fs::rename(live, &backup)
                .map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?;
            Self::move_sqlite_sidecars(live, &backup);
            rollback_path = Some(backup);
        }

        if let Err(err) = std::fs::rename(shadow, live) {
            if let Some(backup) = rollback_path.as_ref() {
                let _ = std::fs::rename(backup, live);
                Self::move_sqlite_sidecars(backup, live);
            }
            return Err(rusqlite::Error::ToSqlConversionFailure(Box::new(err)));
        }

        let cleaned_stale_files = Self::cleanup_stale_generations(live, keep_rollback_count)?;
        let retained_rollback = rollback_path
            .filter(|p| p.exists())
            .map(|p| p.display().to_string());

        Ok(ShadowPromoteResult {
            contract_version: CONTRACT_VERSION,
            promoted: true,
            rollback_path: retained_rollback,
            cleaned_stale_files,
        })
    }

    /// Rolls back `live_path` to a previously retained `.prev-*` snapshot after verifying integrity.
    pub fn rollback_shadow_database(
        live_path: impl AsRef<Path>,
        rollback_path: impl AsRef<Path>,
    ) -> rusqlite::Result<bool> {
        let live = live_path.as_ref();
        let backup = rollback_path.as_ref();
        if !backup.exists() {
            return Ok(false);
        }
        {
            let conn = Connection::open(backup)?;
            let quick: String = conn.query_row("PRAGMA quick_check(1)", [], |r| r.get(0))?;
            if quick != "ok" {
                return Err(rusqlite::Error::SqliteFailure(
                    rusqlite::ffi::Error::new(rusqlite::ffi::SQLITE_CORRUPT),
                    Some(quick),
                ));
            }
        }
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let file_name = live
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("knowledge.db");
        let displaced = live.with_file_name(format!("{file_name}.rollback-displaced-{stamp}"));
        if live.exists() {
            std::fs::rename(live, &displaced)
                .map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?;
            Self::remove_sqlite_sidecars(live);
        }
        if let Err(err) = std::fs::rename(backup, live) {
            if displaced.exists() {
                let _ = std::fs::rename(&displaced, live);
            }
            return Err(rusqlite::Error::ToSqlConversionFailure(Box::new(err)));
        }
        Self::move_sqlite_sidecars(backup, live);
        let _ = std::fs::remove_file(&displaced);
        Self::remove_sqlite_sidecars(&displaced);
        Ok(true)
    }

    /// Removes stale `.gen-*.shadow-*` files and excess `.gen-*.prev-*` rollback snapshots beyond
    /// `keep_rollback_count`. Never deletes `live_path` or `.corrupt-*` quarantine files.
    pub fn cleanup_stale_generations(
        live_path: impl AsRef<Path>,
        keep_rollback_count: usize,
    ) -> rusqlite::Result<usize> {
        let live = live_path.as_ref();
        let Some(parent) = live.parent() else {
            return Ok(0);
        };
        let Some(file_name) = live.file_name().and_then(|n| n.to_str()) else {
            return Ok(0);
        };
        let prefix = format!("{file_name}.gen-");
        let Ok(entries) = std::fs::read_dir(parent) else {
            return Ok(0);
        };
        let mut shadows: Vec<PathBuf> = Vec::new();
        let mut prevs: Vec<(String, PathBuf)> = Vec::new();
        for entry in entries.flatten() {
            let path = entry.path();
            let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
                continue;
            };
            if !name.starts_with(&prefix) || name.ends_with("-wal") || name.ends_with("-shm") {
                continue;
            }
            if name.contains(".shadow-") {
                shadows.push(path);
            } else if name.contains(".prev-") {
                prevs.push((name.to_string(), path));
            }
        }
        let mut removed = 0usize;
        for shadow in shadows {
            if std::fs::remove_file(&shadow).is_ok() {
                removed += 1;
            }
            Self::remove_sqlite_sidecars(&shadow);
        }
        // Sort descending by filename (nanosecond stamp suffix) so newest rollbacks are kept.
        prevs.sort_by(|a, b| b.0.cmp(&a.0));
        for (_, old_prev) in prevs.into_iter().skip(keep_rollback_count) {
            if std::fs::remove_file(&old_prev).is_ok() {
                removed += 1;
            }
            Self::remove_sqlite_sidecars(&old_prev);
        }
        Ok(removed)
    }

    pub fn check_embedded_integrity(&self) -> rusqlite::Result<()> {
        let quick: String = self
            .db
            .query_row("PRAGMA quick_check(1)", [], |r| r.get(0))?;
        if quick != "ok" {
            return Err(rusqlite::Error::SqliteFailure(
                rusqlite::ffi::Error::new(rusqlite::ffi::SQLITE_CORRUPT),
                Some(quick),
            ));
        }
        self.db
            .execute("INSERT INTO chunks_fts(chunks_fts) VALUES('integrity-check')", [])?;
        Ok(())
    }

    pub fn check_embedded_integrity_report(&self) -> rusqlite::Result<EmbeddedIntegrityCheckResult> {
        match self.check_embedded_integrity() {
            Ok(()) => Ok(EmbeddedIntegrityCheckResult {
                contract_version: CONTRACT_VERSION,
                healthy: true,
                detail: "ok".to_string(),
            }),
            Err(err) => Ok(EmbeddedIntegrityCheckResult {
                contract_version: CONTRACT_VERSION,
                healthy: false,
                detail: format!("integrity_check_failed: {err}"),
            }),
        }
    }

    pub fn recover_corrupt_embedded_database(
        path: impl AsRef<Path>,
    ) -> rusqlite::Result<EmbeddedRecoveryResult> {
        let path = path.as_ref();
        if path.exists()
            && let Ok(handle) = Self::open_embedded(path)
            && handle.check_embedded_integrity().is_ok()
        {
            return Ok(EmbeddedRecoveryResult {
                contract_version: CONTRACT_VERSION,
                recovered: false,
                quarantined_path: None,
            });
        }

        if !path.exists() {
            let _ = Self::open_embedded(path)?;
            return Ok(EmbeddedRecoveryResult {
                contract_version: CONTRACT_VERSION,
                recovered: false,
                quarantined_path: None,
            });
        }

        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_millis())
            .unwrap_or(0);
        let file_name = path
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("knowledge.db");
        let quarantine = path.with_file_name(format!("{file_name}.corrupt-{stamp}"));
        std::fs::rename(path, &quarantine)
            .map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?;

        for suffix in ["-wal", "-shm"] {
            let mut sidecar = std::ffi::OsString::from(path);
            sidecar.push(suffix);
            let sidecar_path = Path::new(&sidecar);
            if sidecar_path.exists() {
                let mut q_sidecar = std::ffi::OsString::from(&quarantine);
                q_sidecar.push(suffix);
                let _ = std::fs::rename(sidecar_path, Path::new(&q_sidecar));
            }
        }

        let _ = Self::open_embedded(path)?;
        Ok(EmbeddedRecoveryResult {
            contract_version: CONTRACT_VERSION,
            recovered: true,
            quarantined_path: Some(quarantine.display().to_string()),
        })
    }

    /// Reuse free pages and reclaim an oversized WAL only when readers permit it.
    /// This must run outside a write transaction, on the owning core executor.
    /// Never VACUUM automatically or delete SQLite sidecar files.
    pub fn maintain_embedded_storage(&self) -> rusqlite::Result<EmbeddedStorageMaintenance> {
        self.maintain_embedded_storage_with_options(
            WAL_MAINTENANCE_BYTES,
            COMPACTION_THRESHOLD_BYTES,
            None,
        )
    }

    pub fn maintain_embedded_storage_with_contract(
        &self,
        request: &MaintainStorageRequest,
    ) -> rusqlite::Result<MaintainStorageResponse> {
        validate_contract(request.contract_version)?;
        let maintenance = self.maintain_embedded_storage_with_options(
            WAL_MAINTENANCE_BYTES,
            COMPACTION_THRESHOLD_BYTES,
            request.available_disk_bytes,
        )?;
        Ok(MaintainStorageResponse {
            contract_version: CONTRACT_VERSION,
            maintenance,
        })
    }

    pub fn maintain_embedded_storage_with_options(
        &self,
        wal_threshold_bytes: u64,
        compaction_threshold_bytes: u64,
        available_disk_bytes: Option<u64>,
    ) -> rusqlite::Result<EmbeddedStorageMaintenance> {
        if !self.db.is_autocommit() {
            return Err(rusqlite::Error::InvalidParameterName(
                "maintenance requires autocommit".into(),
            ));
        }
        let wal_bytes = || -> rusqlite::Result<u64> {
            let Some(path) = self.db.path().filter(|path| !path.is_empty()) else {
                return Ok(0);
            };
            let mut wal = std::ffi::OsString::from(path);
            wal.push("-wal");
            match std::fs::metadata(wal) {
                Ok(meta) => Ok(meta.len()),
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(0),
                Err(error) => Err(rusqlite::Error::ToSqlConversionFailure(Box::new(error))),
            }
        };
        let pragma_u64 = |name: &str| -> rusqlite::Result<u64> {
            Ok(self
                .db
                .pragma_query_value(None, name, |r| r.get::<_, i64>(0))?
                .max(0) as u64)
        };
        let page_size = pragma_u64("page_size")?;
        let mut page_count = pragma_u64("page_count")?;
        let mut freelist_count = pragma_u64("freelist_count")?;
        let wal_bytes_before = wal_bytes()?;
        let mut checkpoint = "below_threshold";
        if wal_bytes_before >= wal_threshold_bytes {
            let (busy, log, copied): (i64, i64, i64) =
                self.db
                    .query_row("PRAGMA wal_checkpoint(PASSIVE)", [], |r| {
                        Ok((r.get(0)?, r.get(1)?, r.get(2)?))
                    })?;
            checkpoint = "deferred";
            if busy == 0 && log >= 0 && log == copied {
                self.db.busy_timeout(Duration::ZERO)?;
                let result = self
                    .db
                    .query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |r| {
                        r.get::<_, i64>(0)
                    });
                self.db.busy_timeout(Duration::from_secs(5))?;
                if result? == 0 {
                    checkpoint = "truncated";
                }
            }
        }

        let mut reclaimable_bytes = page_size.saturating_mul(freelist_count);
        let mut compaction = "below_threshold";
        if reclaimable_bytes >= compaction_threshold_bytes
            && freelist_count.saturating_mul(4) >= page_count
        {
            let db_bytes = page_size.saturating_mul(page_count);
            let required_bytes = db_bytes
                .saturating_mul(2)
                .saturating_add(COMPACTION_HEADROOM_BYTES);
            if let Some(avail) = available_disk_bytes
                && avail < required_bytes
            {
                compaction = "skipped_low_disk";
            } else {
                self.db.busy_timeout(Duration::ZERO)?;
                let _ = self
                    .db
                    .execute("INSERT INTO chunks_fts(chunks_fts) VALUES('optimize')", []);
                let vac_res = self.db.execute_batch("VACUUM");
                self.db.busy_timeout(Duration::from_secs(5))?;
                match vac_res {
                    Ok(()) => {
                        compaction = "vacuumed";
                        page_count = pragma_u64("page_count")?;
                        freelist_count = pragma_u64("freelist_count")?;
                        reclaimable_bytes = page_size.saturating_mul(freelist_count);
                    }
                    Err(_) => {
                        compaction = "deferred";
                    }
                }
            }
        }

        Ok(EmbeddedStorageMaintenance {
            page_size,
            page_count,
            freelist_count,
            reclaimable_bytes,
            wal_bytes_before,
            wal_bytes_after: wal_bytes()?,
            checkpoint,
            compaction,
            index_generation: self.index_generation().unwrap_or(EMBEDDED_INDEX_GENERATION),
        })
    }

    pub fn index_embedded_document(
        &mut self,
        request: &EmbeddedDocumentRequest,
    ) -> rusqlite::Result<EmbeddedIndexResponse> {
        validate_contract(request.contract_version)?;
        let now = database_now(&self.db)?;
        let status = request.index_status.clone().unwrap_or_else(|| {
            if request.text.is_some() {
                "indexed"
            } else {
                "metadata_only"
            }
            .to_string()
        });
        if !matches!(status.as_str(), "indexed" | "metadata_only" | "deferred") {
            return Err(rusqlite::Error::InvalidParameterName(
                "unsupported indexStatus".into(),
            ));
        }

        let content_hash = request.text.as_deref().map(digest_hex);
        let document_id = stable_id("doc", &request.uri);
        let existing: Option<(Option<String>, String, String, Option<String>)> = self
            .db
            .query_row(
                "SELECT content_hash,title,index_status,deleted_at FROM documents WHERE id=?1",
                params![document_id],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?)),
            )
            .optional()?;
        let requires_reindex = match existing.as_ref() {
            None => true,
            Some((existing_hash, existing_title, existing_status, deleted_at)) => {
                existing_hash != &content_hash
                    || existing_title != &request.title
                    || existing_status != &status
                    || deleted_at.is_some()
            }
        };
        let changed = requires_reindex;

        let source_name = request.source_name.as_deref().unwrap_or(&request.source_id);
        let root_uri = request.root_uri.as_deref().unwrap_or(&request.uri);
        let created_at = request.created_at.as_deref().unwrap_or(&now);
        let modified_at = request.modified_at.as_deref().unwrap_or(&now);
        let document_type = request.document_type.as_deref().unwrap_or("generic");
        let tags_json = serde_json::to_string(&request.tags)
            .map_err(|error| rusqlite::Error::ToSqlConversionFailure(Box::new(error)))?;

        let prepared = if requires_reindex {
            request
                .text
                .as_deref()
                .filter(|_| status == "indexed")
                .map(chunks)
                .unwrap_or_default()
        } else {
            Vec::new()
        };

        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        tx.execute(
            "INSERT INTO sources(id,type,name,root_uri,enabled,created_at,updated_at)
             VALUES(?1,?2,?3,?4,1,?5,?5)
             ON CONFLICT(id) DO UPDATE SET type=excluded.type,name=excluded.name,
               root_uri=excluded.root_uri,enabled=1,updated_at=excluded.updated_at",
            params![
                request.source_id,
                request.source_type,
                source_name,
                root_uri,
                now
            ],
        )?;
        tx.execute(
            "INSERT INTO documents(
               id,source_id,source_type,uri,canonical_uri,title,mime_type,
               created_at,modified_at,content_hash,size,document_type,tags_json,
               index_status,last_indexed_at,metadata_json,deleted_at
             ) VALUES(?1,?2,?3,?4,?4,?5,'application/octet-stream',?6,?7,?8,?9,?10,?11,?12,?13,'{}',NULL)
             ON CONFLICT(id) DO UPDATE SET
               source_id=excluded.source_id,source_type=excluded.source_type,
               uri=excluded.uri,canonical_uri=excluded.canonical_uri,title=excluded.title,
               modified_at=excluded.modified_at,content_hash=excluded.content_hash,
               size=excluded.size,document_type=excluded.document_type,tags_json=excluded.tags_json,
               index_status=excluded.index_status,last_indexed_at=excluded.last_indexed_at,
               deleted_at=NULL",
            params![
                document_id,
                request.source_id,
                request.source_type,
                request.uri,
                request.title,
                created_at,
                modified_at,
                content_hash,
                request.text.as_ref().map(|text| text.len() as i64),
                document_type,
                tags_json,
                status,
                now
            ],
        )?;
        if requires_reindex {
            if existing.is_some() {
                tx.execute(
                    "DELETE FROM chunks_fts WHERE document_id=?1",
                    params![document_id],
                )?;
                tx.execute(
                    "DELETE FROM chunks WHERE document_id=?1",
                    params![document_id],
                )?;
            }

            for chunk in prepared {
                let chunk_hash = digest_hex(&chunk.text);
                let chunk_id = stable_id(
                    "chk",
                    &format!("{}:{}:{}", document_id, chunk.ordinal, chunk_hash),
                );
                let embedding = hash_embedding(&chunk.text, EMBEDDING_DIMENSIONS);
                let embedding_json = serde_json::to_string(&embedding)
                    .map_err(|error| rusqlite::Error::ToSqlConversionFailure(Box::new(error)))?;
                tx.execute(
                    "INSERT INTO chunks(
                       id,document_id,ordinal,text,start_offset,end_offset,page,heading_path,
                       embedding_json,embedding_provider,embedding_dim,content_hash
                     ) VALUES(?1,?2,?3,?4,?5,?6,NULL,?7,?8,?9,?10,?11)",
                    params![
                        chunk_id,
                        document_id,
                        chunk.ordinal as i64,
                        chunk.text,
                        chunk.start_offset as i64,
                        chunk.end_offset as i64,
                        chunk.heading_path,
                        embedding_json,
                        format!("hash-ngram-v1-{EMBEDDING_DIMENSIONS}"),
                        EMBEDDING_DIMENSIONS as i64,
                        chunk_hash
                    ],
                )?;
                tx.execute(
                    "INSERT INTO chunks_fts(chunk_id,document_id,title,text) VALUES(?1,?2,?3,?4)",
                    params![chunk_id, document_id, request.title, chunk.text],
                )?;
            }
        }
        tx.commit()?;

        Ok(EmbeddedIndexResponse {
            contract_version: CONTRACT_VERSION,
            document_id,
            changed,
            index_status: status,
        })
    }

    /// Marks documents absent from a completed scan as deleted, AND physically purges
    /// their derived chunks/FTS rows in the same transaction (DL-03 / Issue #47).
    ///
    /// Before this fix, finalize only set documents.deleted_at/index_status='deleted'
    /// and left chunks + chunks_fts (full text, chunk text, and embedding vectors)
    /// physically present. Search correctly excluded deleted_at rows, but the raw
    /// content never left disk — including when a user removed an entire embedded
    /// library (macOS calls finalize(seenURIs: []), which deletes every document in
    /// that source in one call). This purges the same derived rows that
    /// index_embedded_document already deletes on reindex (chunks_fts then chunks),
    /// for every document whose deleted_at is newly set by this call.
    ///
    /// Scope: this only purges chunks and chunks_fts rows for documents transitioning from
    /// not-deleted to deleted in THIS call. It intentionally does not retroactively
    /// purge documents that were already soft-deleted by the pre-fix code path — that
    /// is a separate, one-time historical-residue cleanup decision (tracked in Issue
    /// #47 DL-03) that must not be run against a live user database without an explicit,
    /// reviewed migration.
    pub fn finalize_embedded_source(
        &mut self,
        request: &FinalizeSourceRequest,
    ) -> rusqlite::Result<FinalizeSourceResponse> {
        validate_contract(request.contract_version)?;
        let seen = request.seen_uris.iter().cloned().collect::<HashSet<_>>();
        let now = database_now(&self.db)?;
        let candidates = {
            let mut stmt = self.db.prepare(
                "SELECT id,uri FROM documents WHERE source_id=?1 AND deleted_at IS NULL",
            )?;
            stmt.query_map(params![request.source_id], |row| {
                Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?))
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?
        };
        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let mut deleted = 0usize;
        for (id, uri) in candidates {
            if !seen.contains(&uri) {
                deleted += tx.execute(
                    "UPDATE documents SET deleted_at=?2,index_status='deleted' WHERE id=?1",
                    params![id, now],
                )?;
                // Same purge pattern index_embedded_document already uses on reindex:
                // delete the FTS shadow row before the owning chunks row.
                tx.execute("DELETE FROM chunks_fts WHERE document_id=?1", params![id])?;
                tx.execute("DELETE FROM chunks WHERE document_id=?1", params![id])?;
            }
        }
        tx.execute(
            "INSERT INTO sync_state(source_id,last_scan_at,stats_json,last_error)
             VALUES(?1,?2,?3,NULL)
             ON CONFLICT(source_id) DO UPDATE SET
               last_scan_at=excluded.last_scan_at,stats_json=excluded.stats_json,last_error=NULL",
            params![
                request.source_id,
                now,
                serde_json::json!({"seen": seen.len(), "deleted": deleted}).to_string()
            ],
        )?;
        tx.commit()?;
        Ok(FinalizeSourceResponse {
            contract_version: CONTRACT_VERSION,
            source_id: request.source_id.clone(),
            deleted,
            // Finalization already committed; maintenance failure must not turn
            // successful indexing into a reported failure. Null is unavailable.
            maintenance: self.maintain_embedded_storage().ok(),
        })
    }

    /// Physically purges soft-deleted tombstones older than `retention_days` (along
    /// with any residual chunks/FTS rows) and orphaned `sync_state` rows whose source
    /// has no remaining documents and whose `last_scan_at` also exceeds `retention_days`.
    pub fn purge_expired_index_data(
        &mut self,
        retention_days: u32,
    ) -> rusqlite::Result<ExpiredIndexPurgeResult> {
        let days = i64::from(retention_days.max(1));
        let expired_ids = {
            let mut stmt = self.db.prepare(
                "SELECT id FROM documents
                 WHERE deleted_at IS NOT NULL
                   AND julianday(deleted_at) < julianday('now') - ?1",
            )?;
            stmt.query_map(params![days], |row| row.get::<_, String>(0))?
                .collect::<rusqlite::Result<Vec<_>>>()?
        };

        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;

        // DL-03 historical & orphan derived-content purge: soft-deleted tombstones
        // (even within the retention window) and dangling document_ids must never
        // retain full body text in `chunks` or `chunks_fts`.
        tx.execute(
            "DELETE FROM chunks_fts
             WHERE document_id NOT IN (SELECT id FROM documents WHERE deleted_at IS NULL)",
            [],
        )?;
        let purged_chunks = tx.execute(
            "DELETE FROM chunks
             WHERE document_id NOT IN (SELECT id FROM documents WHERE deleted_at IS NULL)",
            [],
        )?;

        let mut purged_documents = 0usize;
        for id in &expired_ids {
            purged_documents += tx.execute("DELETE FROM documents WHERE id=?1", params![id])?;
        }

        let purged_sync_states = tx.execute(
            "DELETE FROM sync_state
             WHERE julianday(last_scan_at) < julianday('now') - ?1
               AND NOT EXISTS (SELECT 1 FROM documents WHERE documents.source_id = sync_state.source_id)",
            params![days],
        )?;

        tx.commit()?;
        Ok(ExpiredIndexPurgeResult {
            purged_documents,
            purged_chunks,
            purged_sync_states,
        })
    }

    pub fn purge_expired_index_data_with_contract(
        &mut self,
        request: &PurgeExpiredIndexDataRequest,
    ) -> rusqlite::Result<PurgeExpiredIndexDataResponse> {
        validate_contract(request.contract_version)?;
        let result = self.purge_expired_index_data(request.retention_days)?;
        Ok(PurgeExpiredIndexDataResponse {
            contract_version: CONTRACT_VERSION,
            purged_documents: result.purged_documents,
            purged_chunks: result.purged_chunks,
            purged_sync_states: result.purged_sync_states,
        })
    }

    /// Physically removes an entire source scope (`chunks_fts`, `chunks`, `documents`,
    /// `sync_state`, and `sources`) in a single atomic transaction. Idempotent for retries.
    pub fn purge_embedded_source(
        &mut self,
        request: &PurgeSourceRequest,
    ) -> rusqlite::Result<PurgeSourceResponse> {
        validate_contract(request.contract_version)?;
        let doc_ids = {
            let mut stmt = self
                .db
                .prepare("SELECT id FROM documents WHERE source_id=?1")?;
            stmt.query_map(params![request.source_id], |row| row.get::<_, String>(0))?
                .collect::<rusqlite::Result<Vec<_>>>()?
        };

        let tx = self
            .db
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let mut purged_chunks = 0usize;
        for id in &doc_ids {
            tx.execute("DELETE FROM chunks_fts WHERE document_id=?1", params![id])?;
            purged_chunks += tx.execute("DELETE FROM chunks WHERE document_id=?1", params![id])?;
        }
        let purged_documents = tx.execute(
            "DELETE FROM documents WHERE source_id=?1",
            params![request.source_id],
        )?;
        let purged_sync_states = tx.execute(
            "DELETE FROM sync_state WHERE source_id=?1",
            params![request.source_id],
        )?;
        tx.execute("DELETE FROM sources WHERE id=?1", params![request.source_id])?;
        tx.commit()?;

        Ok(PurgeSourceResponse {
            contract_version: CONTRACT_VERSION,
            source_id: request.source_id.clone(),
            purged_documents,
            purged_chunks,
            purged_sync_states,
            maintenance: self.maintain_embedded_storage().ok(),
        })
    }
}

fn json_result<T: Serialize>(value: rusqlite::Result<T>) -> *mut c_char {
    value
        .ok()
        .and_then(|result| serde_json::to_string(&result).ok())
        .and_then(|json| CString::new(json).ok())
        .map_or(ptr::null_mut(), CString::into_raw)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pks_recover_embedded_json(path: *const c_char) -> *mut c_char {
    if path.is_null() {
        return ptr::null_mut();
    }
    let path = unsafe { CStr::from_ptr(path) }.to_string_lossy();
    json_result(PksHandle::recover_corrupt_embedded_database(path.as_ref()))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pks_open_embedded(path: *const c_char) -> *mut PksHandle {
    if path.is_null() {
        return ptr::null_mut();
    }
    let path = unsafe { CStr::from_ptr(path) }.to_string_lossy();
    match PksHandle::open_embedded(path.as_ref()) {
        Ok(handle) => Box::into_raw(Box::new(handle)),
        Err(_) => ptr::null_mut(),
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pks_index_document_json(
    handle: *mut PksHandle,
    request_json: *const c_char,
) -> *mut c_char {
    if handle.is_null() || request_json.is_null() {
        return ptr::null_mut();
    }
    let input = unsafe { CStr::from_ptr(request_json) }.to_string_lossy();
    let request: EmbeddedDocumentRequest = match serde_json::from_str(&input) {
        Ok(request) => request,
        Err(_) => return ptr::null_mut(),
    };
    json_result(unsafe { &mut *handle }.index_embedded_document(&request))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pks_finalize_source_json(
    handle: *mut PksHandle,
    request_json: *const c_char,
) -> *mut c_char {
    if handle.is_null() || request_json.is_null() {
        return ptr::null_mut();
    }
    let input = unsafe { CStr::from_ptr(request_json) }.to_string_lossy();
    let request: FinalizeSourceRequest = match serde_json::from_str(&input) {
        Ok(request) => request,
        Err(_) => return ptr::null_mut(),
    };
    json_result(unsafe { &mut *handle }.finalize_embedded_source(&request))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pks_purge_expired_index_data_json(
    handle: *mut PksHandle,
    request_json: *const c_char,
) -> *mut c_char {
    if handle.is_null() || request_json.is_null() {
        return ptr::null_mut();
    }
    let input = unsafe { CStr::from_ptr(request_json) }.to_string_lossy();
    let request: PurgeExpiredIndexDataRequest = match serde_json::from_str(&input) {
        Ok(request) => request,
        Err(_) => return ptr::null_mut(),
    };
    json_result(unsafe { &mut *handle }.purge_expired_index_data_with_contract(&request))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pks_purge_source_json(
    handle: *mut PksHandle,
    request_json: *const c_char,
) -> *mut c_char {
    if handle.is_null() || request_json.is_null() {
        return ptr::null_mut();
    }
    let input = unsafe { CStr::from_ptr(request_json) }.to_string_lossy();
    let request: PurgeSourceRequest = match serde_json::from_str(&input) {
        Ok(request) => request,
        Err(_) => return ptr::null_mut(),
    };
    json_result(unsafe { &mut *handle }.purge_embedded_source(&request))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pks_maintain_storage_json(
    handle: *mut PksHandle,
    request_json: *const c_char,
) -> *mut c_char {
    if handle.is_null() || request_json.is_null() {
        return ptr::null_mut();
    }
    let input = unsafe { CStr::from_ptr(request_json) }.to_string_lossy();
    let request: MaintainStorageRequest = match serde_json::from_str(&input) {
        Ok(request) => request,
        Err(_) => return ptr::null_mut(),
    };
    json_result(unsafe { &mut *handle }.maintain_embedded_storage_with_contract(&request))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pks_index_version_status_json(handle: *mut PksHandle) -> *mut c_char {
    if handle.is_null() {
        return ptr::null_mut();
    }
    json_result(unsafe { &*handle }.index_version_status())
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pks_check_integrity_json(handle: *mut PksHandle) -> *mut c_char {
    if handle.is_null() {
        return ptr::null_mut();
    }
    json_result(unsafe { &*handle }.check_embedded_integrity_report())
}
