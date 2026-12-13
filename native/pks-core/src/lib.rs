mod embedded;

pub use embedded::{
    EMBEDDED_INDEX_GENERATION, EMBEDDED_PARSER_VERSION, EMBEDDED_SCHEMA_VERSION,
    EMBEDDED_TOKENIZER, EmbeddedDocumentRequest, EmbeddedIndexResponse, EmbeddedIndexVersion,
    EmbeddedIndexVersionStatus, EmbeddedRecoveryResult, EmbeddedStorageMaintenance,
    ExpiredIndexPurgeResult, FinalizeSourceRequest, FinalizeSourceResponse,
    MaintainStorageRequest, MaintainStorageResponse, PurgeExpiredIndexDataRequest,
    PurgeExpiredIndexDataResponse, PurgeSourceRequest, PurgeSourceResponse, ShadowPromoteResult,
};

use rusqlite::{Connection, OpenFlags, OptionalExtension, params};
use serde::{Deserialize, Serialize};
use std::{
    cell::RefCell,
    ffi::{CStr, CString, c_char},
    path::Path,
    ptr,
};

pub const CONTRACT_VERSION: u32 = 1;

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SearchRequest {
    pub contract_version: Option<u32>,
    pub query: String,
    pub mode: Option<String>,
    pub source: Option<String>,
    pub document_type: Option<String>,
    pub date_from: Option<String>,
    pub date_to: Option<String>,
    pub limit: Option<usize>,
    pub exclude_uri: Option<String>,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct SearchResult {
    pub document_id: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub chunk_id: Option<String>,
    pub title: String,
    pub uri: String,
    pub source_type: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub document_type: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub modified_at: Option<String>,
    pub snippet: String,
    pub score: f64,
    pub reasons: Vec<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub page: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub heading_path: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub index_status: Option<String>,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SearchResponse {
    pub contract_version: u32,
    pub results: Vec<SearchResult>,
}

const SEMANTIC_CACHE_VECTOR_BUDGET_BYTES: usize = 12 * 1024 * 1024;

#[derive(Debug, Clone)]
struct SemanticCandidate {
    document_id: String,
    chunk_id: String,
    title: String,
    uri: String,
    source_type: String,
    source_id: String,
    document_type: Option<String>,
    modified_at: Option<String>,
    text: String,
    page: Option<i64>,
    heading_path: Option<String>,
    index_status: Option<String>,
    vector: Vec<f32>,
    norm: f64,
}

#[derive(Debug)]
struct SemanticCache {
    revision: (i64, i64),
    dimensions: i64,
    candidates: Vec<SemanticCandidate>,
}

// Bounded single-view cache for the Han-script literal substring fallback in
// fts() below. At large corpus scale (220k+ chunks) that fallback is a full
// chunks.text scan (instr(c.text,?)>0); without a cache, repeated identical
// short-Chinese-term queries re-ran that scan every time (including "warm"
// repeats through the persistent native handle used by the long-running PKS
// server process). Same revision-invalidation discipline as SemanticCache:
// SQLite remains canonical, this is purely a derived, rebuildable view.
#[derive(Debug, Clone)]
struct LiteralCandidate {
    hit: SearchResult,
    text: String,
    source_id: String,
}

#[derive(Debug)]
struct LiteralCache {
    revision: (i64, i64),
    key: String,
    candidates: Vec<LiteralCandidate>,
}

// Bounded single-view cache for the metadata() catalog scan used by every
// auto-mode search. At real corpus scale (7,500+ documents) this is a full
// documents-table + corrections-table (aliases) read on every single call,
// including repeated identical queries through the persistent native handle
// used by the long-running PKS server process. Same revision-invalidation
// discipline as SemanticCache/LiteralCache: cached rows are unfiltered (the
// existing per-row source/type/date/pdf/needle filtering below still runs
// fresh every call against the cached rows), so correctness is unchanged.
#[derive(Debug, Clone)]
struct CatalogRow {
    id: String,
    title: String,
    uri: String,
    source_id: String,
    source_type: String,
    document_type: Option<String>,
    modified_at: Option<String>,
    index_status: Option<String>,
    title_key: String,
    path_key: String,
    is_pdf: bool,
    aliases: Vec<String>,
    tags: Vec<String>,
}

#[derive(Debug)]
struct CatalogCache {
    revision: (i64, i64),
    rows: Vec<CatalogRow>,
}

pub struct PksHandle {
    db: Connection,
    semantic_cache: RefCell<Option<SemanticCache>>,
    literal_cache: RefCell<Option<LiteralCache>>,
    catalog_cache: RefCell<Option<CatalogCache>>,
}

impl PksHandle {
    pub(crate) fn from_connection(db: Connection) -> Self {
        Self {
            db,
            semantic_cache: RefCell::new(None),
            literal_cache: RefCell::new(None),
            catalog_cache: RefCell::new(None),
        }
    }

    pub fn open(path: impl AsRef<Path>) -> rusqlite::Result<Self> {
        let db = Connection::open_with_flags(
            path,
            OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
        )?;
        db.busy_timeout(std::time::Duration::from_secs(2))?;
        db.pragma_update(None, "query_only", "ON")?;
        Ok(Self::from_connection(db))
    }

    pub fn search(&self, request: &SearchRequest) -> rusqlite::Result<SearchResponse> {
        if request.contract_version.unwrap_or(CONTRACT_VERSION) != CONTRACT_VERSION {
            return Err(rusqlite::Error::InvalidParameterName(
                "unsupported contractVersion".into(),
            ));
        }
        let limit = request.limit.unwrap_or(12).clamp(1, 50);
        let mode = request.mode.as_deref().unwrap_or("auto");
        if mode == "auto" && looks_structured(&request.query) {
            return Ok(SearchResponse {
                contract_version: CONTRACT_VERSION,
                results: self.structured(request, limit)?,
            });
        }
        let mut results = match mode {
            "metadata" => self.metadata(request, limit)?,
            "fts" => self.fts(request, limit)?,
            "auto" => self.auto(request, limit)?,
            "semantic" => self.semantic(request, limit)?,
            "related" => self.related(request, limit)?,
            "structured" => self.structured(request, limit)?,
            // Unknown modes are rejected rather than silently changing retrieval semantics.
            _ => {
                return Err(rusqlite::Error::InvalidParameterName(
                    "unsupported search mode".into(),
                ));
            }
        };
        results.truncate(limit);
        Ok(SearchResponse {
            contract_version: CONTRACT_VERSION,
            results,
        })
    }

    fn metadata(&self, req: &SearchRequest, limit: usize) -> rusqlite::Result<Vec<SearchResult>> {
        let pdf_only = req
            .query
            .split(|c: char| !c.is_alphanumeric())
            .any(|part| part.eq_ignore_ascii_case("pdf"));
        let subject = req
            .query
            .split_whitespace()
            .filter(|part| !part.eq_ignore_ascii_case("pdf"))
            .collect::<Vec<_>>()
            .join(" ");
        let needle = normalize(&subject);
        if needle.is_empty() {
            return Ok(Vec::new());
        }

        let catalog_revision = self.semantic_revision()?;
        let cache_hit = self
            .catalog_cache
            .borrow()
            .as_ref()
            .is_some_and(|cache| cache.revision == catalog_revision);
        if !cache_hit {
            let mut aliases = std::collections::HashMap::<String, Vec<String>>::new();
            let mut alias_stmt = self.db.prepare("SELECT target_id,new_value FROM corrections WHERE field='search_aliases' ORDER BY rowid DESC")?;
            for row in alias_stmt
                .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?
            {
                let (document_id, encoded) = row?;
                if aliases.contains_key(&document_id) {
                    continue;
                }
                let values = serde_json::from_str::<Vec<String>>(&encoded)
                    .unwrap_or_default()
                    .into_iter()
                    .map(|value| normalize(&value))
                    .collect();
                aliases.insert(document_id, values);
            }

            let mut stmt = self.db.prepare("SELECT id,title,uri,source_id,source_type,document_type,modified_at,index_status,tags_json FROM documents WHERE deleted_at IS NULL ORDER BY title COLLATE NOCASE")?;
            let rows = stmt.query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, String>(2)?,
                    r.get::<_, String>(3)?,
                    r.get::<_, String>(4)?,
                    r.get::<_, Option<String>>(5)?,
                    r.get::<_, Option<String>>(6)?,
                    r.get::<_, Option<String>>(7)?,
                    r.get::<_, Option<String>>(8)?,
                ))
            })?;
            let mut catalog_rows = Vec::new();
            for row in rows {
                let (
                    id,
                    title,
                    uri,
                    source_id,
                    source_type,
                    document_type,
                    modified_at,
                    index_status,
                    tags_json,
                ) = row?;
                let title_key = normalize(&title);
                let path_key = normalize(&uri);
                let is_pdf = uri.len() >= 4
                    && uri.as_bytes()[uri.len() - 4..].eq_ignore_ascii_case(b".pdf");
                let row_aliases = aliases.remove(&id).unwrap_or_default();
                let tags = tags_json
                    .as_deref()
                    .and_then(|value| serde_json::from_str::<Vec<String>>(value).ok())
                    .unwrap_or_default()
                    .into_iter()
                    .map(|value| normalize(&value))
                    .collect::<Vec<_>>();
                catalog_rows.push(CatalogRow {
                    id,
                    title,
                    uri,
                    source_id,
                    source_type,
                    document_type,
                    modified_at,
                    index_status,
                    title_key,
                    path_key,
                    is_pdf,
                    aliases: row_aliases,
                    tags,
                });
            }
            *self.catalog_cache.borrow_mut() = Some(CatalogCache {
                revision: catalog_revision,
                rows: catalog_rows,
            });
        }
        let cache = self.catalog_cache.borrow();
        let catalog_rows = &cache
            .as_ref()
            .expect("catalog cache populated")
            .rows;
        let mut out: Vec<SearchResult> = Vec::with_capacity(limit.min(32));
        for row in catalog_rows {
            if !matches_filters(
                req,
                &row.source_id,
                row.document_type.as_deref(),
                row.modified_at.as_deref(),
            ) {
                continue;
            }
            if pdf_only && !row.is_pdf {
                continue;
            }

            let exact_alias = row.aliases.iter().any(|value| value == &needle);
            let title_exact = row.title_key == needle
                || row.title_key.strip_suffix("pdf") == Some(needle.as_str());
            let alias_contains = row.aliases.iter().any(|value| value.contains(&needle));
            let (score, reason): (f64, &str) = if exact_alias {
                (1.0, "verified_alias")
            } else if title_exact {
                (0.99, "metadata")
            } else if row.title_key.starts_with(&needle) {
                (0.975, "metadata")
            } else if row.title_key.contains(&needle) {
                (0.96, "metadata")
            } else if alias_contains {
                (0.95, "verified_alias")
            } else if row.path_key.contains(&needle) {
                (0.88, "metadata")
            } else if row.tags.iter().any(|value| value.contains(&needle)) {
                (0.72, "metadata")
            } else {
                continue;
            };

            if out.len() >= limit {
                let worst = out.last().unwrap();
                match score.total_cmp(&worst.score) {
                    std::cmp::Ordering::Less => continue,
                    std::cmp::Ordering::Equal if row.title.as_str() >= worst.title.as_str() => {
                        continue;
                    }
                    _ => {}
                }
            }

            let idx = out.partition_point(|existing| match existing.score.total_cmp(&score) {
                std::cmp::Ordering::Greater => true,
                std::cmp::Ordering::Equal => existing.title.as_str() < row.title.as_str(),
                std::cmp::Ordering::Less => false,
            });
            if idx >= limit {
                continue;
            }

            let snippet = match row.index_status.as_deref() {
                Some("deferred") => {
                    "Cloud placeholder: filename/path known; PDF text not locally accessible."
                        .to_string()
                }
                Some("metadata_only") if row.is_pdf => {
                    "PDF metadata only: no extractable native text.".to_string()
                }
                Some("metadata_only") => "File name only: content is not indexed.".to_string(),
                _ => row.uri.clone(),
            };
            let reason = if reason == "metadata" && row.index_status.as_deref() == Some("deferred")
            {
                "metadata_deferred"
            } else {
                reason
            };
            out.insert(
                idx,
                SearchResult {
                    document_id: row.id.clone(),
                    chunk_id: None,
                    title: row.title.clone(),
                    uri: row.uri.clone(),
                    source_type: row.source_type.clone(),
                    document_type: row.document_type.clone(),
                    modified_at: row.modified_at.clone(),
                    snippet,
                    score,
                    reasons: vec![reason.into()],
                    page: None,
                    heading_path: None,
                    index_status: row.index_status.clone(),
                },
            );
            if out.len() > limit {
                out.pop();
            }
        }
        Ok(out)
    }

    fn fts(&self, req: &SearchRequest, limit: usize) -> rusqlite::Result<Vec<SearchResult>> {
        let terms = tokens(&req.query);
        if terms.is_empty() {
            return Ok(Vec::new());
        }
        let minimum = if terms.len() == 1 {
            1
        } else {
            2.max((terms.len() + 1) / 2)
        };
        let candidate_limit = (limit * 4).min(200);
        let match_expr = terms
            .iter()
            .map(|t| format!("\"{}\"", t.replace('"', "")))
            .collect::<Vec<_>>()
            .join(" OR ");
        let mut filter_clauses = vec!["d.deleted_at IS NULL".to_string()];
        let mut filter_args: Vec<rusqlite::types::Value> = Vec::new();
        if let Some(source) = req.source.as_deref() {
            filter_clauses.push("d.source_id = ?".to_string());
            filter_args.push(rusqlite::types::Value::Text(source.to_string()));
        }
        if let Some(doc_type) = req.document_type.as_deref() {
            filter_clauses.push("d.document_type = ?".to_string());
            filter_args.push(rusqlite::types::Value::Text(doc_type.to_string()));
        }
        if let Some(date_from) = req.date_from.as_deref() {
            filter_clauses.push("d.modified_at >= ?".to_string());
            filter_args.push(rusqlite::types::Value::Text(date_from.to_string()));
        }
        if let Some(date_to) = req.date_to.as_deref() {
            filter_clauses.push("d.modified_at <= ?".to_string());
            filter_args.push(rusqlite::types::Value::Text(date_to.to_string()));
        }
        if let Some(exclude_uri) = req.exclude_uri.as_deref() {
            filter_clauses.push("d.uri != ?".to_string());
            filter_args.push(rusqlite::types::Value::Text(exclude_uri.to_string()));
        }
        let filter_sql = filter_clauses.join(" AND ");
        let fts_sql = format!(
            "SELECT d.id,c.id,d.title,d.uri,d.source_type,d.source_id,d.document_type,d.modified_at,c.text,c.page,c.heading_path,d.index_status,bm25(chunks_fts) AS rank FROM chunks_fts JOIN chunks c ON c.id=chunks_fts.chunk_id JOIN documents d ON d.id=c.document_id WHERE chunks_fts MATCH ? AND {filter_sql} ORDER BY rank LIMIT ?"
        );
        let mut fts_args = Vec::with_capacity(filter_args.len() + 2);
        fts_args.push(rusqlite::types::Value::Text(match_expr));
        fts_args.extend(filter_args.iter().cloned());
        fts_args.push(rusqlite::types::Value::Integer(candidate_limit as i64));
        let mut stmt = self.db.prepare(&fts_sql)?;
        let rows = stmt.query_map(rusqlite::params_from_iter(fts_args), fts_sql_row)?;
        let mut found: Vec<(usize, usize, SearchResult)> = Vec::new();
        let mut seen = std::collections::HashSet::new();
        for row in rows {
            let (hit, text, source_id) = row?;
            add_fts_evidence(
                req,
                &source_id,
                &terms,
                minimum,
                hit,
                &text,
                "full_text",
                &mut seen,
                &mut found,
            );
        }

        // unicode61 indexes a long Han run as one token, so searching for
        // shorter Han phrases can miss exact content. Reuse the canonical
        // chunks table only when FTS recall is sparse; never create an index.
        let phrases = req
            .query
            .split(|ch: char| !is_han(ch))
            .filter(|part| part.chars().count() >= 2)
            .collect::<Vec<_>>();
        if found.len() < limit && !phrases.is_empty() {
            let literal_key = format!(
                "{}\u{1f}{}\u{1f}{}\u{1f}{}\u{1f}{}\u{1f}{}\u{1f}{}",
                phrases.join("\u{1e}"),
                candidate_limit,
                req.source.as_deref().unwrap_or(""),
                req.document_type.as_deref().unwrap_or(""),
                req.date_from.as_deref().unwrap_or(""),
                req.date_to.as_deref().unwrap_or(""),
                req.exclude_uri.as_deref().unwrap_or(""),
            );
            let literal_revision = self.semantic_revision()?;
            let cache_hit = self
                .literal_cache
                .borrow()
                .as_ref()
                .is_some_and(|cache| cache.key == literal_key && cache.revision == literal_revision);
            if !cache_hit {
                let predicate = vec!["instr(c.text,?)>0"; phrases.len()].join(" AND ");
                let sql = format!(
                    "SELECT d.id,c.id,d.title,d.uri,d.source_type,d.source_id,d.document_type,d.modified_at,c.text,c.page,c.heading_path,d.index_status FROM chunks c JOIN documents d ON d.id=c.document_id WHERE {predicate} AND {filter_sql} ORDER BY d.modified_at DESC LIMIT ?"
                );
                let mut args = phrases
                    .iter()
                    .map(|phrase| rusqlite::types::Value::Text((*phrase).to_string()))
                    .collect::<Vec<_>>();
                args.extend(filter_args);
                args.push(rusqlite::types::Value::Integer(candidate_limit as i64));
                let mut fallback = self.db.prepare(&sql)?;
                let rows = fallback.query_map(rusqlite::params_from_iter(args), fts_sql_row)?;
                let mut candidates = Vec::new();
                for row in rows {
                    let (hit, text, source_id) = row?;
                    candidates.push(LiteralCandidate {
                        hit,
                        text,
                        source_id,
                    });
                }
                *self.literal_cache.borrow_mut() = Some(LiteralCache {
                    revision: literal_revision,
                    key: literal_key,
                    candidates,
                });
            }
            let cache = self.literal_cache.borrow();
            for candidate in &cache.as_ref().expect("literal cache populated").candidates {
                add_fts_evidence(
                    req,
                    &candidate.source_id,
                    &terms,
                    minimum,
                    candidate.hit.clone(),
                    &candidate.text,
                    "literal_substring",
                    &mut seen,
                    &mut found,
                );
            }
        }
        found.sort_by(|a, b| {
            b.0.cmp(&a.0)
                .then_with(|| b.2.score.total_cmp(&a.2.score))
                .then_with(|| a.1.cmp(&b.1))
        });
        Ok(found
            .into_iter()
            .take(limit)
            .map(|(_, _, hit)| hit)
            .collect())
    }

    fn structured(&self, req: &SearchRequest, limit: usize) -> rusqlite::Result<Vec<SearchResult>> {
        let query = req.query.to_lowercase();
        let observation_type = if query.contains("胱抑素") || query.contains("cystatin") {
            "cystatin_c"
        } else if query.contains("肌酐") || query.contains("creatinine") {
            "creatinine"
        } else if query.contains("他克莫司") || query.contains("tacrolimus") {
            "tacrolimus_trough"
        } else {
            return Ok(Vec::new());
        };
        let mut stmt=self.db.prepare("SELECT m.source_document_id,d.title,d.uri,d.source_type,m.observation_type,m.value,m.unit,m.observed_at FROM medical_observations m JOIN documents d ON d.id=m.source_document_id WHERE m.observation_type=?1 AND d.deleted_at IS NULL ORDER BY m.observed_at DESC LIMIT ?2")?;
        let rows = stmt.query_map(params![observation_type, limit as i64], |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?,
                r.get::<_, String>(3)?,
                r.get::<_, String>(4)?,
                r.get::<_, String>(5)?,
                r.get::<_, Option<String>>(6)?,
                r.get::<_, Option<String>>(7)?,
            ))
        })?;
        let mut results = Vec::new();
        for (index, row) in rows.enumerate() {
            let (document_id, title, uri, source_type, kind, value, unit, observed_at) = row?;
            let snippet = format!(
                "{}: {}{} ({})",
                kind,
                value,
                unit.as_deref().map(|u| format!(" {u}")).unwrap_or_default(),
                observed_at.as_deref().unwrap_or("date unknown")
            );
            results.push(SearchResult {
                document_id,
                chunk_id: None,
                title,
                uri,
                source_type,
                document_type: Some("health_report".into()),
                modified_at: observed_at,
                snippet,
                score: 1.0 - index as f64 * 0.02,
                reasons: vec!["structured_health".into()],
                page: None,
                heading_path: None,
                index_status: None,
            });
        }
        Ok(results)
    }

    fn semantic_revision(&self) -> rusqlite::Result<(i64, i64)> {
        let total_changes = self
            .db
            .query_row("SELECT total_changes()", [], |row| row.get::<_, i64>(0))?;
        let data_version = self
            .db
            .query_row("PRAGMA data_version", [], |row| row.get::<_, i64>(0))?;
        Ok((total_changes, data_version))
    }

    fn rank_semantic_candidates(
        &self,
        req: &SearchRequest,
        limit: usize,
        query_vector: &[f64],
        candidates: &[SemanticCandidate],
    ) -> Vec<SearchResult> {
        let q_norm = vector_norm_f64(query_vector);
        let mut ranked: Vec<SearchResult> = Vec::with_capacity(limit.min(32));
        for candidate in candidates {
            if req.exclude_uri.as_deref() == Some(candidate.uri.as_str())
                || !matches_filters(
                    req,
                    &candidate.source_id,
                    candidate.document_type.as_deref(),
                    candidate.modified_at.as_deref(),
                )
            {
                continue;
            }
            let similarity =
                cosine_with_norms(query_vector, q_norm, &candidate.vector, candidate.norm);
            if similarity <= 0.12 {
                continue;
            }
            let weighted = similarity * 0.82;
            if ranked.len() >= limit && weighted <= ranked.last().unwrap().score {
                continue;
            }
            let idx = ranked.partition_point(|existing| existing.score >= weighted);
            if idx >= limit {
                continue;
            }
            ranked.insert(
                idx,
                SearchResult {
                    document_id: candidate.document_id.clone(),
                    chunk_id: Some(candidate.chunk_id.clone()),
                    title: candidate.title.clone(),
                    uri: candidate.uri.clone(),
                    source_type: candidate.source_type.clone(),
                    document_type: candidate.document_type.clone(),
                    modified_at: candidate.modified_at.clone(),
                    snippet: make_snippet(&candidate.text, &req.query),
                    score: weighted,
                    reasons: vec!["semantic_hash".into()],
                    page: candidate.page,
                    heading_path: candidate.heading_path.clone(),
                    index_status: candidate.index_status.clone(),
                },
            );
            if ranked.len() > limit {
                ranked.pop();
            }
        }
        ranked
    }

    fn semantic(&self, req: &SearchRequest, limit: usize) -> rusqlite::Result<Vec<SearchResult>> {
        let revision = self.semantic_revision()?;
        {
            let cache = self.semantic_cache.borrow();
            if let Some(cache) = cache.as_ref().filter(|cache| cache.revision == revision) {
                let query_vector = hash_embedding(&req.query, cache.dimensions as usize);
                return Ok(self.rank_semantic_candidates(
                    req,
                    limit,
                    &query_vector,
                    &cache.candidates,
                ));
            }
        }

        let dimensions: Option<i64> = self.db.query_row(
            "SELECT embedding_dim FROM chunks WHERE embedding_json IS NOT NULL AND embedding_provider LIKE 'hash-ngram-v1-%' AND embedding_dim IS NOT NULL LIMIT 1",
            [], |row| row.get(0)
        ).optional()?;
        let Some(dimensions) = dimensions.filter(|d| *d > 0 && *d <= 4096) else {
            self.semantic_cache.borrow_mut().take();
            return Ok(Vec::new());
        };
        let query_vector = hash_embedding(&req.query, dimensions as usize);
        let q_norm = vector_norm_f64(&query_vector);
        let provider = format!("hash-ngram-v1-{dimensions}");
        let batch_size: i64 = 1000;
        let mut last_rowid: i64 = 0;
        let mut total_scanned: usize = 0;
        let mut vector_bytes: usize = 0;
        let mut cache_eligible = true;
        let mut small_corpus_cache: Vec<SemanticCandidate> = Vec::new();
        let mut top_k: Vec<SearchResult> = Vec::new();

        let mut stmt = self.db.prepare(
            "SELECT c.rowid,d.id,c.id,d.title,d.uri,d.source_type,d.source_id,d.document_type,d.modified_at,c.text,c.page,c.heading_path,d.index_status,c.embedding_json FROM chunks c JOIN documents d ON d.id=c.document_id WHERE c.rowid>?1 AND c.embedding_json IS NOT NULL AND c.embedding_provider=?2 AND c.embedding_dim=?3 AND d.deleted_at IS NULL ORDER BY c.rowid ASC LIMIT ?4",
        )?;

        loop {
            let rows = stmt.query_map(params![last_rowid, provider, dimensions, batch_size], |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, String>(2)?,
                    r.get::<_, String>(3)?,
                    r.get::<_, String>(4)?,
                    r.get::<_, String>(5)?,
                    r.get::<_, String>(6)?,
                    r.get::<_, Option<String>>(7)?,
                    r.get::<_, Option<String>>(8)?,
                    r.get::<_, String>(9)?,
                    r.get::<_, Option<i64>>(10)?,
                    r.get::<_, Option<String>>(11)?,
                    r.get::<_, Option<String>>(12)?,
                    r.get::<_, String>(13)?,
                ))
            })?;

            let mut batch_count: i64 = 0;
            for row in rows {
                batch_count += 1;
                let (
                    rowid,
                    document_id,
                    chunk_id,
                    title,
                    uri,
                    source_type,
                    source_id,
                    document_type,
                    modified_at,
                    text,
                    page,
                    heading_path,
                    index_status,
                    encoded,
                ) = row?;
                last_rowid = rowid;
                total_scanned += 1;
                let vector: Vec<f32> = match serde_json::from_str(&encoded) {
                    Ok(vector) => vector,
                    Err(_) => continue,
                };
                vector_bytes += vector.len() * std::mem::size_of::<f32>();
                let norm = vector_norm_f32(&vector);
                let candidate = SemanticCandidate {
                    document_id,
                    chunk_id,
                    title,
                    uri,
                    source_type,
                    source_id,
                    document_type,
                    modified_at,
                    text,
                    page,
                    heading_path,
                    index_status,
                    vector,
                    norm,
                };
                if cache_eligible {
                    if total_scanned > 5000 || vector_bytes > SEMANTIC_CACHE_VECTOR_BUDGET_BYTES {
                        cache_eligible = false;
                        small_corpus_cache.clear();
                    } else {
                        small_corpus_cache.push(candidate.clone());
                    }
                }
                if req.exclude_uri.as_deref() != Some(candidate.uri.as_str())
                    && matches_filters(
                        req,
                        &candidate.source_id,
                        candidate.document_type.as_deref(),
                        candidate.modified_at.as_deref(),
                    )
                {
                    let similarity = cosine_with_norms(
                        &query_vector,
                        q_norm,
                        &candidate.vector,
                        candidate.norm,
                    );
                    if similarity > 0.12 {
                        let weighted = similarity * 0.82;
                        if top_k.len() < limit || weighted > top_k.last().unwrap().score {
                            let idx = top_k.partition_point(|existing| existing.score >= weighted);
                            if idx < limit {
                                let hit = SearchResult {
                                    document_id: candidate.document_id,
                                    chunk_id: Some(candidate.chunk_id),
                                    title: candidate.title,
                                    uri: candidate.uri,
                                    source_type: candidate.source_type,
                                    document_type: candidate.document_type,
                                    modified_at: candidate.modified_at,
                                    index_status: candidate.index_status,
                                    snippet: make_snippet(&candidate.text, &req.query),
                                    score: weighted,
                                    reasons: vec!["semantic_hash".into()],
                                    page: candidate.page,
                                    heading_path: candidate.heading_path,
                                };
                                top_k.insert(idx, hit);
                                if top_k.len() > limit {
                                    top_k.pop();
                                }
                            }
                        }
                    }
                }
            }
            if batch_count < batch_size {
                break;
            }
        }

        if cache_eligible {
            *self.semantic_cache.borrow_mut() = Some(SemanticCache {
                revision,
                dimensions,
                candidates: small_corpus_cache,
            });
        } else {
            self.semantic_cache.borrow_mut().take();
        }
        Ok(top_k)
    }

    fn related(&self, req: &SearchRequest, limit: usize) -> rusqlite::Result<Vec<SearchResult>> {
        let evidence_terms = related_evidence_terms(&req.query);
        if evidence_terms.len() < 2 {
            return Ok(Vec::new());
        }
        let keywords = related_keywords(&req.query);
        if keywords.len() < 2 {
            return Ok(Vec::new());
        }
        let mut fts_request = req.clone();
        fts_request.query = keywords
            .iter()
            .take(12)
            .cloned()
            .collect::<Vec<_>>()
            .join(" ");
        let mut candidates = self.fts(&fts_request, (limit * 6).max(40))?;
        candidates.extend(self.semantic(req, (limit * 6).max(40))?);
        let mut ranked: Vec<SearchResult> = Vec::new();
        for mut hit in candidates {
            if req.exclude_uri.as_deref() == Some(hit.uri.as_str()) {
                continue;
            }
            let evidence = normalize(&hit.snippet);
            let matches = evidence_terms
                .iter()
                .filter(|term| evidence.contains(&normalize(term)))
                .count();
            let coverage = matches as f64 / evidence_terms.len() as f64;
            if matches < 2 || coverage < 0.24 {
                continue;
            }
            let similarity = if hit.reasons.iter().any(|r| r == "semantic_hash") {
                hit.score / 0.82
            } else {
                0.0
            };
            hit.score = coverage * 0.8 + similarity * 0.2;
            hit.reasons.insert(0, "related_content".into());
            if let Some(existing) = ranked.iter_mut().find(|r| r.document_id == hit.document_id) {
                if hit.score > existing.score {
                    *existing = hit;
                }
            } else {
                ranked.push(hit);
            }
        }
        ranked.sort_by(|a, b| {
            b.score
                .total_cmp(&a.score)
                .then_with(|| a.title.cmp(&b.title))
        });
        ranked.truncate(limit);
        Ok(ranked)
    }

    fn auto(&self, req: &SearchRequest, limit: usize) -> rusqlite::Result<Vec<SearchResult>> {
        let metadata = self.metadata(req, (limit * 2).max(20))?;
        let fts = self.fts(req, (limit * 3).max(20))?;
        let mut merged: Vec<SearchResult> = fts;
        for m in metadata {
            if let Some(hit) = merged.iter_mut().find(|r| r.document_id == m.document_id) {
                hit.score = hit.score.max(m.score);
                for reason in m.reasons.iter().rev() {
                    if !hit.reasons.contains(reason) {
                        hit.reasons.insert(0, reason.clone());
                    }
                }
            } else {
                merged.push(m);
            }
        }
        merged.sort_by(|a, b| {
            evidence_rank(a)
                .cmp(&evidence_rank(b))
                .then_with(|| b.score.total_cmp(&a.score))
        });
        merged.truncate(limit);
        Ok(merged)
    }
}

fn is_han(ch: char) -> bool {
    matches!(ch,'\u{3400}'..='\u{9fff}' | '\u{20000}'..='\u{2ebef}')
}
fn fts_sql_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<(SearchResult, String, String)> {
    let source_id: String = row.get(5)?;
    let text: String = row.get(8)?;
    Ok((
        SearchResult {
            document_id: row.get(0)?,
            chunk_id: Some(row.get(1)?),
            title: row.get(2)?,
            uri: row.get(3)?,
            source_type: row.get(4)?,
            document_type: row.get(6)?,
            modified_at: row.get(7)?,
            snippet: String::new(),
            score: 0.0,
            reasons: Vec::new(),
            page: row.get(9)?,
            heading_path: row.get(10)?,
            index_status: row.get(11)?,
        },
        text,
        source_id,
    ))
}
fn add_fts_evidence(
    req: &SearchRequest,
    source_id: &str,
    terms: &[String],
    minimum: usize,
    mut hit: SearchResult,
    text: &str,
    reason: &str,
    seen: &mut std::collections::HashSet<String>,
    out: &mut Vec<(usize, usize, SearchResult)>,
) {
    let chunk_id = hit.chunk_id.as_deref().unwrap_or("");
    if seen.contains(chunk_id)
        || req.exclude_uri.as_deref() == Some(hit.uri.as_str())
        || !matches_filters(
            req,
            source_id,
            hit.document_type.as_deref(),
            hit.modified_at.as_deref(),
        )
    {
        return;
    }
    let evidence = text.to_lowercase();
    let ranges = terms
        .iter()
        .filter_map(|term| evidence.find(term).map(|start| (start, start + term.len())))
        .collect::<Vec<_>>();
    let matches = ranges.len();
    if matches < minimum {
        return;
    }
    let span = if matches > 1 {
        ranges.iter().map(|x| x.1).max().unwrap() - ranges.iter().map(|x| x.0).min().unwrap()
    } else {
        ranges[0].1 - ranges[0].0
    };
    let gap = span.saturating_sub(ranges.iter().map(|(start, end)| end - start).sum());
    let proximity = if matches > 1 {
        1.0 / (1.0 + gap as f64 / 80.0)
    } else {
        0.5
    };
    let phrase = evidence.contains(&req.query.to_lowercase());
    let heading = evidence
        .lines()
        .take(24)
        .any(|line| line.trim_start().starts_with('#') && terms.iter().all(|t| line.contains(t)));
    let coverage = matches as f64 / terms.len() as f64;
    let relevance = (coverage * 0.62
        + proximity * 0.20
        + if phrase { 0.12 } else { 0.0 }
        + if heading { 0.06 } else { 0.0 })
    .min(1.0);
    hit.score = (0.45 + relevance * 0.5).min(0.96);
    hit.snippet = make_snippet(text, &req.query);
    hit.reasons.push(reason.to_string());
    seen.insert(chunk_id.to_string());
    out.push((matches, out.len(), hit));
}

fn looks_structured(query: &str) -> bool {
    let q = query.to_lowercase();
    q.contains("肌酐")
        || q.contains("胱抑素")
        || q.contains("cystatin")
        || q.contains("creatinine")
        || q.contains("他克莫司")
        || q.contains("tacrolimus")
}
fn related_keywords(query: &str) -> Vec<String> {
    const IGNORE: &[&str] = &[
        "my",
        "the",
        "and",
        "about",
        "with",
        "from",
        "this",
        "that",
        "your",
        "for",
        "are",
        "was",
        "were",
        "into",
        "page",
        "notes",
        "note",
        "markdown",
        "file",
        "files",
        "folder",
        "folders",
        "document",
        "documents",
        "search",
        "content",
        "pdf",
        "path",
        "paths",
        "location",
        "where",
        "find",
        "locate",
        "please",
        "help",
        "all",
        "every",
        "is",
        "a",
        "an",
        "to",
        "of",
        "in",
        "on",
        "at",
        "by",
        "as",
        "or",
        "but",
        "how",
        "what",
        "when",
        "which",
        "who",
        "why",
        "can",
        "could",
        "should",
        "would",
        "it",
        "you",
        "we",
        "our",
        "i",
        "me",
        "app",
        "apps",
        "ui",
        "ux",
    ];
    tokens(query)
        .into_iter()
        .filter(|t| t.chars().count() >= 2 && !IGNORE.contains(&t.as_str()))
        .take(24)
        .collect()
}
fn related_evidence_terms(query: &str) -> Vec<String> {
    related_keywords(query)
        .into_iter()
        .filter(|t| t.chars().count() >= 2)
        .collect()
}
pub fn embedding_words(text: &str) -> Vec<String> {
    let mut words = Vec::new();
    let mut current = String::new();
    for c in text.chars().flat_map(char::to_lowercase) {
        if c.is_alphanumeric() {
            current.push(c);
        } else if !current.is_empty() {
            words.push(std::mem::take(&mut current));
        }
    }
    if !current.is_empty() {
        words.push(current);
    }
    words
}
pub fn hash_embedding(text: &str, dimensions: usize) -> Vec<f64> {
    let mut vector = vec![0.0f64; dimensions];
    let lower = text.to_lowercase();
    let mut features = embedding_words(&lower)
        .into_iter()
        .take(800)
        .collect::<Vec<_>>();
    let chars = lower
        .chars()
        .filter(|c| !c.is_whitespace())
        .collect::<Vec<_>>();
    for pair in chars.windows(2).take(1200) {
        features.push(pair.iter().collect());
    }
    for feature in features {
        let mut hash = 2166136261u32;
        for unit in feature.encode_utf16() {
            hash ^= unit as u32;
            hash = hash.wrapping_mul(16777619);
        }
        let index = (hash as usize) % dimensions;
        vector[index] += if ((hash >> 8) & 1) == 1 {
            1.0f64
        } else {
            -1.0f64
        };
    }
    let norm = vector.iter().map(|v| v * v).sum::<f64>().sqrt().max(1.0);
    vector.iter_mut().for_each(|v| *v /= norm);
    vector
}
fn vector_norm_f64(v: &[f64]) -> f64 {
    v.iter().map(|&x| x * x).sum::<f64>().sqrt()
}
fn vector_norm_f32(v: &[f32]) -> f64 {
    v.iter()
        .map(|&x| {
            let d = x as f64;
            d * d
        })
        .sum::<f64>()
        .sqrt()
}
fn cosine_with_norms(a: &[f64], a_norm: f64, b: &[f32], b_norm: f64) -> f64 {
    if a.len() != b.len() {
        return cosine(a, b);
    }
    let mut dot = 0.0f64;
    for (&av, &bv) in a.iter().zip(b.iter()) {
        dot += av * (bv as f64);
    }
    dot / ((a_norm * b_norm).max(1.0))
}
fn cosine(a: &[f64], b: &[f32]) -> f64 {
    let n = a.len().min(b.len());
    let mut dot = 0.0f64;
    let mut aa = 0.0f64;
    let mut bb = 0.0f64;
    for i in 0..n {
        dot += a[i] * (b[i] as f64);
        aa += a[i].powi(2);
        bb += (b[i] as f64).powi(2);
    }
    dot / ((aa.sqrt() * bb.sqrt()).max(1.0))
}
fn evidence_rank(r: &SearchResult) -> u8 {
    if r.reasons
        .iter()
        .any(|x| x == "verified_alias" || x == "metadata" && r.score >= 0.88)
    {
        0
    } else if r
        .reasons
        .iter()
        .any(|x| x == "full_text" || x == "literal_substring")
    {
        1
    } else {
        2
    }
}
fn matches_filters(
    req: &SearchRequest,
    source: &str,
    doc_type: Option<&str>,
    modified: Option<&str>,
) -> bool {
    if req.source.as_deref().is_some_and(|x| x != source) {
        return false;
    }
    if req
        .document_type
        .as_deref()
        .is_some_and(|x| Some(x) != doc_type)
    {
        return false;
    }
    if req
        .date_from
        .as_deref()
        .is_some_and(|x| modified.is_none_or(|m| m < x))
    {
        return false;
    }
    if req
        .date_to
        .as_deref()
        .is_some_and(|x| modified.is_none_or(|m| m > x))
    {
        return false;
    }
    true
}
fn normalize(s: &str) -> String {
    s.chars()
        .flat_map(char::to_lowercase)
        .filter(|c| c.is_alphanumeric())
        .collect()
}
fn tokens(s: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut current = String::new();
    for c in s.chars().flat_map(char::to_lowercase) {
        if c.is_alphanumeric() {
            current.push(c);
        } else if !current.is_empty() {
            if !out.contains(&current) {
                out.push(std::mem::take(&mut current));
            } else {
                current.clear();
            }
        }
    }
    if !current.is_empty() && !out.contains(&current) {
        out.push(current);
    }
    out
}
fn make_snippet(text: &str, query: &str) -> String {
    let lower = text.to_lowercase();
    let pos = tokens(query)
        .iter()
        .filter_map(|t| lower.find(t))
        .min()
        .unwrap_or(0);
    let start = pos.saturating_sub(100);
    let end = (pos + 320).min(text.len());
    let start = text.floor_char_boundary(start);
    let end = text.floor_char_boundary(end);
    text[start..end]
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pks_open(path: *const c_char) -> *mut PksHandle {
    if path.is_null() {
        return ptr::null_mut();
    }
    let path = unsafe { CStr::from_ptr(path) }.to_string_lossy();
    match PksHandle::open(path.as_ref()) {
        Ok(h) => Box::into_raw(Box::new(h)),
        Err(_) => ptr::null_mut(),
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pks_search_json(
    handle: *mut PksHandle,
    request_json: *const c_char,
) -> *mut c_char {
    if handle.is_null() || request_json.is_null() {
        return ptr::null_mut();
    }
    let input = unsafe { CStr::from_ptr(request_json) }.to_string_lossy();
    let response = (|| {
        let request: SearchRequest = serde_json::from_str(&input).ok()?;
        let handle = unsafe { &*handle };
        let response = handle.search(&request).ok()?;
        serde_json::to_string(&response).ok()
    })();
    response
        .and_then(|s| CString::new(s).ok())
        .map_or(ptr::null_mut(), |s| s.into_raw())
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pks_string_free(value: *mut c_char) {
    if !value.is_null() {
        drop(unsafe { CString::from_raw(value) });
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pks_close(handle: *mut PksHandle) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn db() -> PksHandle {
        let db = Connection::open_in_memory().unwrap();
        db.execute_batch("CREATE TABLE documents(id TEXT PRIMARY KEY,title TEXT,uri TEXT,source_id TEXT,source_type TEXT,document_type TEXT,modified_at TEXT,index_status TEXT,tags_json TEXT,deleted_at TEXT); CREATE TABLE corrections(target_id TEXT,field TEXT,new_value TEXT); CREATE TABLE chunks(id TEXT PRIMARY KEY,document_id TEXT,text TEXT,page INTEGER,heading_path TEXT,embedding_json TEXT,embedding_provider TEXT,embedding_dim INTEGER); CREATE VIRTUAL TABLE chunks_fts USING fts5(chunk_id UNINDEXED,document_id UNINDEXED,title,text); INSERT INTO documents VALUES('d1','Night Piano','/docs/Night Piano.md','docs','local','note','2026-01-01','indexed','[\"keyboard\"]',NULL); INSERT INTO chunks(id,document_id,text) VALUES('c1','d1','Night piano practice with exact content.'); INSERT INTO chunks_fts VALUES('c1','d1','Night Piano','Night piano practice with exact content.'); INSERT INTO documents VALUES('d2','Practice','/docs/Practice.md','docs','local','note','2026-01-02','indexed','[]',NULL); INSERT INTO chunks(id,document_id,text) VALUES('c2','d2','Night piano practice for another note.'); INSERT INTO chunks_fts VALUES('c2','d2','Practice','Night piano practice for another note.'); INSERT INTO documents VALUES('d3','Chord Finger Exercises','/docs/Chord Finger Exercises.md','docs','local','note','2026-01-03','indexed','[]',NULL); INSERT INTO chunks(id,document_id,text) VALUES('c3','d3','Guitar chord switching and finger positioning exercises improve transitions.'); INSERT INTO chunks_fts VALUES('c3','d3','Chord Finger Exercises','Guitar chord switching and finger positioning exercises improve transitions.');").unwrap();
        PksHandle::from_connection(db)
    }
    #[test]
    fn metadata_exact_title_has_metadata_reason() {
        let r = db()
            .search(&SearchRequest {
                contract_version: Some(1),
                query: "Night Piano".into(),
                mode: Some("metadata".into()),
                source: None,
                document_type: None,
                date_from: None,
                date_to: None,
                limit: Some(5),
                exclude_uri: None,
            })
            .unwrap();
        assert_eq!(r.results[0].title, "Night Piano");
        assert_eq!(r.results[0].reasons, vec!["metadata"]);
    }
    #[test]
    fn fts_returns_content_evidence_and_reason() {
        let r = db()
            .search(&SearchRequest {
                contract_version: Some(1),
                query: "night piano practice".into(),
                mode: Some("fts".into()),
                source: None,
                document_type: None,
                date_from: None,
                date_to: None,
                limit: Some(5),
                exclude_uri: None,
            })
            .unwrap();
        assert_eq!(r.results.len(), 2);
        assert!(
            r.results
                .iter()
                .all(|x| x.reasons.contains(&"full_text".into()))
        );
    }
    #[test]
    fn semantic_hash_retrieval_matches_stored_hash_vectors() {
        let handle = db();
        let vector = hash_embedding("Night piano practice", 128);
        handle.db.execute("UPDATE chunks SET embedding_json=?1,embedding_provider=?2,embedding_dim=?3 WHERE id='c1'",
             params![serde_json::to_string(&vector).unwrap(),"hash-ngram-v1-128",128]).unwrap();
        let r = handle
            .search(&SearchRequest {
                contract_version: Some(1),
                query: "Night piano practice".into(),
                mode: Some("semantic".into()),
                source: None,
                document_type: None,
                date_from: None,
                date_to: None,
                limit: Some(5),
                exclude_uri: None,
            })
            .unwrap();
        assert_eq!(r.results[0].document_id, "d1");
        assert!(r.results[0].reasons.contains(&"semantic_hash".into()));
    }
    #[test]
    fn semantic_cache_reuses_and_invalidates_same_connection_changes() {
        let handle = db();
        let query_vector = hash_embedding("Night piano practice", 128);
        let other_vector = hash_embedding("Guitar shopping", 128);
        handle
            .db
            .execute(
                "UPDATE chunks SET embedding_json=?1,embedding_provider='hash-ngram-v1-128',embedding_dim=128 WHERE id='c1'",
                params![serde_json::to_string(&query_vector).unwrap()],
            )
            .unwrap();
        handle
            .db
            .execute(
                "UPDATE chunks SET embedding_json=?1,embedding_provider='hash-ngram-v1-128',embedding_dim=128 WHERE id='c2'",
                params![serde_json::to_string(&other_vector).unwrap()],
            )
            .unwrap();

        let request = SearchRequest {
            contract_version: Some(1),
            query: "Night piano practice".into(),
            mode: Some("semantic".into()),
            source: None,
            document_type: None,
            date_from: None,
            date_to: None,
            limit: Some(5),
            exclude_uri: None,
        };
        let first = handle.search(&request).unwrap();
        assert_eq!(first.results[0].document_id, "d1");
        let (first_ptr, first_revision) = {
            let cache = handle.semantic_cache.borrow();
            let cache = cache.as_ref().expect("semantic cache should be populated");
            (cache.candidates.as_ptr(), cache.revision)
        };

        let repeated = handle.search(&request).unwrap();
        assert_eq!(repeated.results[0].document_id, "d1");
        let repeated_ptr = {
            let cache = handle.semantic_cache.borrow();
            cache
                .as_ref()
                .expect("semantic cache should be reused")
                .candidates
                .as_ptr()
        };
        assert_eq!(first_ptr, repeated_ptr);

        handle
            .db
            .execute(
                "UPDATE chunks SET embedding_json=?1 WHERE id='c1'",
                params![serde_json::to_string(&other_vector).unwrap()],
            )
            .unwrap();
        handle
            .db
            .execute(
                "UPDATE chunks SET embedding_json=?1 WHERE id='c2'",
                params![serde_json::to_string(&query_vector).unwrap()],
            )
            .unwrap();

        let changed = handle.search(&request).unwrap();
        assert_eq!(changed.results[0].document_id, "d2");
        let changed_revision = handle
            .semantic_cache
            .borrow()
            .as_ref()
            .expect("semantic cache should be rebuilt")
            .revision;
        assert_ne!(first_revision, changed_revision);
    }

    #[test]
    fn semantic_cache_invalidates_after_external_commit() {
        use std::time::{SystemTime, UNIX_EPOCH};

        let nonce = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let path = std::env::temp_dir().join(format!(
            "pks-semantic-cache-{}-{nonce}.sqlite",
            std::process::id()
        ));
        let _ = std::fs::remove_file(&path);

        let writer = Connection::open(&path).unwrap();
        writer
            .execute_batch(
                "CREATE TABLE documents(id TEXT PRIMARY KEY,title TEXT,uri TEXT,source_id TEXT,source_type TEXT,document_type TEXT,modified_at TEXT,index_status TEXT,tags_json TEXT,deleted_at TEXT);
                 CREATE TABLE chunks(id TEXT PRIMARY KEY,document_id TEXT,text TEXT,page INTEGER,heading_path TEXT,embedding_json TEXT,embedding_provider TEXT,embedding_dim INTEGER);
                 INSERT INTO documents VALUES('d1','First','/first.md','docs','local','note','2026-01-01','indexed','[]',NULL);
                 INSERT INTO documents VALUES('d2','Second','/second.md','docs','local','note','2026-01-02','indexed','[]',NULL);
                 INSERT INTO chunks(id,document_id,text) VALUES('c1','d1','first semantic candidate');
                 INSERT INTO chunks(id,document_id,text) VALUES('c2','d2','second semantic candidate');",
            )
            .unwrap();
        let query_vector = hash_embedding("semantic target", 128);
        let other_vector = hash_embedding("unrelated material", 128);
        writer
            .execute(
                "UPDATE chunks SET embedding_json=?1,embedding_provider='hash-ngram-v1-128',embedding_dim=128 WHERE id='c1'",
                params![serde_json::to_string(&query_vector).unwrap()],
            )
            .unwrap();
        writer
            .execute(
                "UPDATE chunks SET embedding_json=?1,embedding_provider='hash-ngram-v1-128',embedding_dim=128 WHERE id='c2'",
                params![serde_json::to_string(&other_vector).unwrap()],
            )
            .unwrap();
        drop(writer);

        let handle = PksHandle::open(&path).unwrap();
        let request = SearchRequest {
            contract_version: Some(1),
            query: "semantic target".into(),
            mode: Some("semantic".into()),
            source: None,
            document_type: None,
            date_from: None,
            date_to: None,
            limit: Some(5),
            exclude_uri: None,
        };
        assert_eq!(
            handle.search(&request).unwrap().results[0].document_id,
            "d1"
        );
        let first_revision = handle
            .semantic_cache
            .borrow()
            .as_ref()
            .expect("semantic cache should be populated")
            .revision;

        let external = Connection::open(&path).unwrap();
        external
            .execute(
                "UPDATE chunks SET embedding_json=?1 WHERE id='c1'",
                params![serde_json::to_string(&other_vector).unwrap()],
            )
            .unwrap();
        external
            .execute(
                "UPDATE chunks SET embedding_json=?1 WHERE id='c2'",
                params![serde_json::to_string(&query_vector).unwrap()],
            )
            .unwrap();
        drop(external);

        assert_eq!(
            handle.search(&request).unwrap().results[0].document_id,
            "d2"
        );
        let changed_revision = handle
            .semantic_cache
            .borrow()
            .as_ref()
            .expect("semantic cache should be rebuilt after external commit")
            .revision;
        assert_ne!(first_revision, changed_revision);

        drop(handle);
        let _ = std::fs::remove_file(path);
    }

    #[test]
    fn related_requires_multiple_content_terms_and_excludes_self() {
        let r = db()
            .search(&SearchRequest {
                contract_version: Some(1),
                query: "Guitar chord switching finger positioning exercises".into(),
                mode: Some("related".into()),
                source: None,
                document_type: None,
                date_from: None,
                date_to: None,
                limit: Some(5),
                exclude_uri: Some("/docs/Guitar Practice.md".into()),
            })
            .unwrap();
        assert_eq!(r.results[0].title, "Chord Finger Exercises");
        assert!(r.results[0].reasons.contains(&"related_content".into()));
        let weak = db()
            .search(&SearchRequest {
                contract_version: Some(1),
                query: "Guitar".into(),
                mode: Some("related".into()),
                source: None,
                document_type: None,
                date_from: None,
                date_to: None,
                limit: Some(5),
                exclude_uri: None,
            })
            .unwrap();
        assert!(weak.results.is_empty());
    }
    #[test]
    fn metadata_alias_tag_and_deferred_states_match_service_contract() {
        let handle = db();
        handle
            .db
            .execute(
                "INSERT INTO corrections VALUES('d1','search_aliases','[\"evening keys\"]')",
                [],
            )
            .unwrap();
        let alias = handle
            .search(&SearchRequest {
                contract_version: Some(1),
                query: "evening keys".into(),
                mode: Some("metadata".into()),
                source: None,
                document_type: None,
                date_from: None,
                date_to: None,
                limit: Some(5),
                exclude_uri: None,
            })
            .unwrap();
        assert_eq!(alias.results[0].document_id, "d1");
        assert_eq!(alias.results[0].reasons, vec!["verified_alias"]);
        let tag = handle
            .search(&SearchRequest {
                contract_version: Some(1),
                query: "keyboard".into(),
                mode: Some("metadata".into()),
                source: None,
                document_type: None,
                date_from: None,
                date_to: None,
                limit: Some(5),
                exclude_uri: None,
            })
            .unwrap();
        assert_eq!(tag.results[0].document_id, "d1");
        handle
            .db
            .execute(
                "UPDATE documents SET index_status='deferred' WHERE id='d2'",
                [],
            )
            .unwrap();
        let deferred = handle
            .search(&SearchRequest {
                contract_version: Some(1),
                query: "Practice".into(),
                mode: Some("metadata".into()),
                source: None,
                document_type: None,
                date_from: None,
                date_to: None,
                limit: Some(5),
                exclude_uri: None,
            })
            .unwrap();
        assert_eq!(deferred.results[0].reasons, vec!["metadata_deferred"]);
        assert!(deferred.results[0].snippet.contains("Cloud placeholder"));
    }
    #[test]
    fn source_filter_and_limit_are_enforced() {
        let handle = db();
        let docs = SearchRequest {
            contract_version: Some(1),
            query: "night piano practice".into(),
            mode: Some("fts".into()),
            source: Some("docs".into()),
            document_type: None,
            date_from: None,
            date_to: None,
            limit: Some(99),
            exclude_uri: None,
        };
        assert_eq!(handle.search(&docs).unwrap().results.len(), 2);
        let managed = SearchRequest {
            source: Some("managed".into()),
            ..docs.clone()
        };
        assert!(handle.search(&managed).unwrap().results.is_empty());
        let all = SearchRequest {
            source: None,
            ..docs
        };
        assert!(handle.search(&all).unwrap().results.len() <= 50);
    }

    #[test]
    fn semantic_source_filter_matches_source_id_on_cold_and_warm_paths() {
        let handle = db();
        let vector = hash_embedding("Night piano practice", 128);
        handle
            .db
            .execute(
                "UPDATE chunks SET embedding_json=?1,embedding_provider='hash-ngram-v1-128',embedding_dim=128 WHERE id='c1'",
                params![serde_json::to_string(&vector).unwrap()],
            )
            .unwrap();

        let by_source_id = SearchRequest {
            contract_version: Some(1),
            query: "Night piano practice".into(),
            mode: Some("semantic".into()),
            source: Some("docs".into()),
            document_type: None,
            date_from: None,
            date_to: None,
            limit: Some(5),
            exclude_uri: None,
        };
        // Cold (streaming) semantic scan must filter by source_id, not source_type.
        let cold = handle.search(&by_source_id).unwrap();
        assert_eq!(cold.results.len(), 1);
        assert_eq!(cold.results[0].document_id, "d1");

        // Warm (cached) semantic scan must match the cold path.
        let warm = handle.search(&by_source_id).unwrap();
        assert_eq!(warm.results.len(), 1);
        assert_eq!(warm.results[0].document_id, "d1");

        // Filtering by source_type ("local") when source_id is "docs" must return empty on cold & warm paths.
        handle.semantic_cache.borrow_mut().take();
        let by_source_type = SearchRequest {
            source: Some("local".into()),
            ..by_source_id.clone()
        };
        assert!(handle.search(&by_source_type).unwrap().results.is_empty());
        assert!(handle.search(&by_source_type).unwrap().results.is_empty());
    }

    #[test]
    fn catalog_cache_reuses_and_invalidates_on_document_and_alias_changes() {
        let handle = db();
        let req = SearchRequest {
            contract_version: Some(1),
            query: "Night Piano".into(),
            mode: Some("metadata".into()),
            source: None,
            document_type: None,
            date_from: None,
            date_to: None,
            limit: Some(5),
            exclude_uri: None,
        };
        let first = handle.search(&req).unwrap();
        assert_eq!(first.results[0].document_id, "d1");
        let (first_ptr, first_rev) = {
            let cache = handle.catalog_cache.borrow();
            let cache = cache.as_ref().expect("catalog cache should be populated");
            (cache.rows.as_ptr(), cache.revision)
        };

        let second = handle.search(&req).unwrap();
        assert_eq!(second.results[0].document_id, "d1");
        let second_ptr = handle
            .catalog_cache
            .borrow()
            .as_ref()
            .expect("catalog cache should be reused")
            .rows
            .as_ptr();
        assert_eq!(first_ptr, second_ptr);

        handle
            .db
            .execute(
                "INSERT INTO corrections VALUES('d2','search_aliases','[\"Night Piano\"]')",
                [],
            )
            .unwrap();
        let after_alias = handle.search(&req).unwrap();
        assert_eq!(after_alias.results[0].document_id, "d2");
        assert_eq!(after_alias.results[0].reasons, vec!["verified_alias"]);
        let new_rev = handle
            .catalog_cache
            .borrow()
            .as_ref()
            .expect("catalog cache should be rebuilt")
            .revision;
        assert_ne!(first_rev, new_rev);
    }

    #[test]
    fn literal_cache_reuses_and_invalidates_on_chunk_changes() {
        let handle = db();
        handle
            .db
            .execute(
                "INSERT INTO documents(id,title,uri,source_id,source_type,document_type,modified_at,index_status,tags_json,deleted_at) VALUES('han_1','Han Note 1','/han1.md','docs','local','note','2026-12-11','indexed','[]',NULL)",
                [],
            )
            .unwrap();
        handle
            .db
            .execute(
                "INSERT INTO chunks(id,document_id,text) VALUES('han_c1','han_1','英语学习基础笔记')",
                [],
            )
            .unwrap();
        let req = SearchRequest {
            contract_version: Some(1),
            query: "英语学习".into(),
            mode: Some("fts".into()),
            source: None,
            document_type: None,
            date_from: None,
            date_to: None,
            limit: Some(5),
            exclude_uri: None,
        };
        let first = handle.search(&req).unwrap();
        assert_eq!(first.results.len(), 1);
        assert_eq!(first.results[0].document_id, "han_1");
        let (first_ptr, first_rev) = {
            let cache = handle.literal_cache.borrow();
            let cache = cache.as_ref().expect("literal cache should be populated");
            (cache.candidates.as_ptr(), cache.revision)
        };

        let second = handle.search(&req).unwrap();
        assert_eq!(second.results.len(), 1);
        let second_ptr = handle
            .literal_cache
            .borrow()
            .as_ref()
            .expect("literal cache should be reused")
            .candidates
            .as_ptr();
        assert_eq!(first_ptr, second_ptr);

        handle
            .db
            .execute(
                "INSERT INTO documents(id,title,uri,source_id,source_type,document_type,modified_at,index_status,tags_json,deleted_at) VALUES('han_2','Han Note 2','/han2.md','docs','local','note','2026-12-12','indexed','[]',NULL)",
                [],
            )
            .unwrap();
        handle
            .db
            .execute(
                "INSERT INTO chunks(id,document_id,text) VALUES('han_c2','han_2','英语学习进阶笔记')",
                [],
            )
            .unwrap();
        let third = handle.search(&req).unwrap();
        assert_eq!(third.results.len(), 2);
        let new_rev = handle
            .literal_cache
            .borrow()
            .as_ref()
            .expect("literal cache should be rebuilt")
            .revision;
        assert_ne!(first_rev, new_rev);
    }

    #[test]
    fn fts_and_literal_pushdown_filters_survive_crowding_by_other_sources() {
        let handle = db();
        for i in 0..220 {
            let doc_id = format!("crowd_doc_{i}");
            let chunk_id = format!("crowd_chk_{i}");
            let uri = format!("/crowd/{i}.md");
            let text = "crowdedtoken 英语学习测试语料";
            handle
                .db
                .execute(
                    "INSERT INTO documents(id,title,uri,source_id,source_type,document_type,modified_at,index_status,tags_json,deleted_at) VALUES(?1,?2,?3,'local','local','generic','2026-12-11','indexed','[]',NULL)",
                    params![doc_id, format!("Crowd {i}"), uri],
                )
                .unwrap();
            handle
                .db
                .execute(
                    "INSERT INTO chunks(id,document_id,text) VALUES(?1,?2,?3)",
                    params![chunk_id, doc_id, text],
                )
                .unwrap();
            handle
                .db
                .execute(
                    "INSERT INTO chunks_fts VALUES(?1,?2,?3,?4)",
                    params![chunk_id, doc_id, format!("Crowd {i}"), text],
                )
                .unwrap();
        }
        handle
            .db
            .execute(
                "INSERT INTO documents(id,title,uri,source_id,source_type,document_type,modified_at,index_status,tags_json,deleted_at) VALUES('target_doc','Target Note','/target.md','target_src','local','book_note','2026-01-01','indexed','[]',NULL)",
                [],
            )
            .unwrap();
        handle
            .db
            .execute(
                "INSERT INTO chunks(id,document_id,text) VALUES('target_chk','target_doc','crowdedtoken 英语学习目标段落')",
                [],
            )
            .unwrap();
        handle
            .db
            .execute(
                "INSERT INTO chunks_fts VALUES('target_chk','target_doc','Target Note','crowdedtoken 英语学习目标段落')",
                [],
            )
            .unwrap();

        let fts_filtered = handle
            .search(&SearchRequest {
                contract_version: Some(1),
                query: "crowdedtoken".into(),
                mode: Some("fts".into()),
                source: Some("target_src".into()),
                document_type: Some("book_note".into()),
                date_from: Some("2026-01-01".into()),
                date_to: Some("2026-01-31".into()),
                limit: Some(5),
                exclude_uri: None,
            })
            .unwrap();
        assert_eq!(fts_filtered.results.len(), 1);
        assert_eq!(fts_filtered.results[0].document_id, "target_doc");

        let han_filtered = handle
            .search(&SearchRequest {
                contract_version: Some(1),
                query: "英语学习".into(),
                mode: Some("fts".into()),
                source: Some("target_src".into()),
                document_type: Some("book_note".into()),
                date_from: Some("2026-01-01".into()),
                date_to: Some("2026-01-31".into()),
                limit: Some(5),
                exclude_uri: None,
            })
            .unwrap();
        assert_eq!(han_filtered.results.len(), 1);
        assert_eq!(han_filtered.results[0].document_id, "target_doc");
    }
}
