use super::*;
use rusqlite::{Connection, Transaction, params};

pub(super) fn copy_preserved_user_records_logged(src: &Connection, dst: &Connection, live: &Path) {
    if let Err(err) = copy_preserved_user_records(src, dst) {
        eprintln!(
            "warn: failed to copy preserved user records from live db {}: {}",
            live.display(),
            err
        );
    }
}

pub(super) fn copy_preserved_user_records(src: &Connection, dst: &Connection) -> rusqlite::Result<()> {
    dst.execute_batch("BEGIN IMMEDIATE;")?;
    let copy_res = (|| -> rusqlite::Result<()> {
        copy_corrections(src, dst)?;
        copy_verified_medical_observations(src, dst)?;
        copy_user_correction_records(src, dst)?;
        dst.execute_batch("COMMIT;")?;
        Ok(())
    })();
    if let Err(err) = copy_res {
        let _ = dst.execute_batch("ROLLBACK;");
        return Err(err);
    }
    Ok(())
}

fn copy_corrections(src: &Connection, dst: &Connection) -> rusqlite::Result<()> {
    let Ok(mut stmt) = src.prepare(
        "SELECT id,target_id,field,old_value,new_value,reason,created_at FROM corrections",
    ) else {
        return Ok(());
    };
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
    for row in rows {
        let row = row?;
        dst.execute(
            "INSERT OR REPLACE INTO corrections(id,target_id,field,old_value,new_value,reason,created_at) VALUES(?1,?2,?3,?4,?5,?6,?7)",
            params![row.0, row.1, row.2, row.3, row.4, row.5, row.6],
        )?;
    }
    Ok(())
}

fn copy_verified_medical_observations(src: &Connection, dst: &Connection) -> rusqlite::Result<()> {
    let Ok(mut stmt) = src.prepare(
        "SELECT id,observation_type,value,unit,observed_at,source_document_id,source_anchor,extraction_method,confidence,verified,created_at FROM medical_observations WHERE verified=1",
    ) else {
        return Ok(());
    };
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
    for row in rows {
        let row = row?;
        dst.execute(
            "INSERT OR REPLACE INTO medical_observations(id,observation_type,value,unit,observed_at,source_document_id,source_anchor,extraction_method,confidence,verified,created_at) VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11)",
            params![
                row.0, row.1, row.2, row.3, row.4, row.5, row.6, row.7, row.8, row.9, row.10
            ],
        )?;
    }
    Ok(())
}

fn copy_user_correction_records(src: &Connection, dst: &Connection) -> rusqlite::Result<()> {
    let Ok(mut stmt) = src.prepare(
        "SELECT id,domain,record_type,entity_key,data_json,source_document_id,authority,confidence,observed_at,created_at,updated_at FROM structured_records WHERE authority='user_correction'",
    ) else {
        return Ok(());
    };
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
    for row in rows {
        let row = row?;
        dst.execute(
            "INSERT OR REPLACE INTO structured_records(id,domain,record_type,entity_key,data_json,source_document_id,authority,confidence,observed_at,created_at,updated_at) VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11)",
            params![
                row.0, row.1, row.2, row.3, row.4, row.5, row.6, row.7, row.8, row.9, row.10
            ],
        )?;
    }
    Ok(())
}

pub(super) fn resolve_embedded_index_status(
    request: &EmbeddedDocumentRequest,
) -> rusqlite::Result<String> {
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
    Ok(status)
}

pub(super) fn upsert_embedded_source_and_document(
    tx: &Transaction<'_>,
    request: &EmbeddedDocumentRequest,
    document_id: &str,
    content_hash: Option<&str>,
    status: &str,
    now: &str,
    tags_json: &str,
) -> rusqlite::Result<()> {
    let source_name = request.source_name.as_deref().unwrap_or(&request.source_id);
    let root_uri = request.root_uri.as_deref().unwrap_or(&request.uri);
    let created_at = request.created_at.as_deref().unwrap_or(now);
    let modified_at = request.modified_at.as_deref().unwrap_or(now);
    let document_type = request.document_type.as_deref().unwrap_or("generic");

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
    Ok(())
}

pub(super) fn replace_document_chunks(
    tx: &Transaction<'_>,
    document_id: &str,
    title: &str,
    has_existing: bool,
    prepared: Vec<Chunk>,
) -> rusqlite::Result<()> {
    if has_existing {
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
            params![chunk_id, document_id, title, chunk.text],
        )?;
    }
    Ok(())
}
