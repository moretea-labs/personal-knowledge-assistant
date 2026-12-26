use super::*;
use rusqlite::Connection;
use std::collections::{HashMap, HashSet};

pub(super) fn load_search_aliases(db: &Connection) -> rusqlite::Result<HashMap<String, Vec<String>>> {
    let mut aliases = HashMap::<String, Vec<String>>::new();
    let mut alias_stmt = db.prepare(
        "SELECT target_id,new_value FROM corrections WHERE field='search_aliases' ORDER BY rowid DESC",
    )?;
    for row in alias_stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))? {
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
    Ok(aliases)
}

pub(super) fn load_catalog_rows(db: &Connection) -> rusqlite::Result<Vec<CatalogRow>> {
    let mut aliases = load_search_aliases(db)?;
    let mut stmt = db.prepare(
        "SELECT id,title,uri,source_id,source_type,document_type,modified_at,index_status,tags_json FROM documents WHERE deleted_at IS NULL ORDER BY title COLLATE NOCASE",
    )?;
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
        let is_pdf =
            uri.len() >= 4 && uri.as_bytes()[uri.len() - 4..].eq_ignore_ascii_case(b".pdf");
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
    Ok(catalog_rows)
}

pub(super) fn score_catalog_row(row: &CatalogRow, needle: &str) -> Option<(f64, &'static str)> {
    if row.aliases.iter().any(|value| value == needle) {
        return Some((1.0, "verified_alias"));
    }
    if row.title_key == needle || row.title_key.strip_suffix("pdf") == Some(needle) {
        return Some((0.99, "metadata"));
    }
    if row.title_key.starts_with(needle) {
        return Some((0.975, "metadata"));
    }
    if row.title_key.contains(needle) {
        return Some((0.96, "metadata"));
    }
    if row.aliases.iter().any(|value| value.contains(needle)) {
        return Some((0.95, "verified_alias"));
    }
    if row.path_key.contains(needle) {
        return Some((0.88, "metadata"));
    }
    if row.tags.iter().any(|value| value.contains(needle)) {
        return Some((0.72, "metadata"));
    }
    None
}

pub(super) fn insert_metadata_hit(
    out: &mut Vec<SearchResult>,
    limit: usize,
    row: &CatalogRow,
    score: f64,
    reason: &str,
) {
    if limit == 0 {
        return;
    }
    if out.len() >= limit {
        let worst = out.last().unwrap();
        match score.total_cmp(&worst.score) {
            std::cmp::Ordering::Less => return,
            std::cmp::Ordering::Equal if row.title.as_str() >= worst.title.as_str() => return,
            _ => {}
        }
    }

    let idx = out.partition_point(|existing| match existing.score.total_cmp(&score) {
        std::cmp::Ordering::Greater => true,
        std::cmp::Ordering::Equal => existing.title.as_str() < row.title.as_str(),
        std::cmp::Ordering::Less => false,
    });
    if idx >= limit {
        return;
    }

    let snippet = match row.index_status.as_deref() {
        Some("deferred") => {
            "Cloud placeholder: filename/path known; PDF text not locally accessible.".to_string()
        }
        Some("metadata_only") if row.is_pdf => {
            "PDF metadata only: no extractable native text.".to_string()
        }
        Some("metadata_only") => "File name only: content is not indexed.".to_string(),
        _ => row.uri.clone(),
    };
    let final_reason = if reason == "metadata" && row.index_status.as_deref() == Some("deferred") {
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
            reasons: vec![final_reason.into()],
            page: None,
            heading_path: None,
            index_status: row.index_status.clone(),
        },
    );
    if out.len() > limit {
        out.pop();
    }
}

pub(super) fn build_fts_filters(req: &SearchRequest) -> (String, Vec<rusqlite::types::Value>) {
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
    (filter_clauses.join(" AND "), filter_args)
}

#[allow(clippy::too_many_arguments)]
pub(super) fn run_fts_query(
    db: &Connection,
    req: &SearchRequest,
    terms: &[String],
    minimum: usize,
    candidate_limit: usize,
    filter_sql: &str,
    filter_args: &[rusqlite::types::Value],
    seen: &mut HashSet<String>,
    found: &mut Vec<(usize, usize, SearchResult)>,
) -> rusqlite::Result<()> {
    let match_expr = terms
        .iter()
        .map(|t| format!("\"{}\"", t.replace('"', "")))
        .collect::<Vec<_>>()
        .join(" OR ");
    let fts_sql = format!(
        "SELECT d.id,c.id,d.title,d.uri,d.source_type,d.source_id,d.document_type,d.modified_at,c.text,c.page,c.heading_path,d.index_status,bm25(chunks_fts) AS rank FROM chunks_fts JOIN chunks c ON c.id=chunks_fts.chunk_id JOIN documents d ON d.id=c.document_id WHERE chunks_fts MATCH ? AND {filter_sql} ORDER BY rank LIMIT ?"
    );
    let mut fts_args = Vec::with_capacity(filter_args.len() + 2);
    fts_args.push(rusqlite::types::Value::Text(match_expr));
    fts_args.extend(filter_args.iter().cloned());
    fts_args.push(rusqlite::types::Value::Integer(candidate_limit as i64));
    let mut stmt = db.prepare(&fts_sql)?;
    let rows = stmt.query_map(rusqlite::params_from_iter(fts_args), fts_sql_row)?;
    for row in rows {
        let (hit, text, source_id) = row?;
        add_fts_evidence(
            req,
            &source_id,
            terms,
            minimum,
            hit,
            &text,
            "full_text",
            seen,
            found,
        );
    }
    Ok(())
}

pub(super) fn literal_cache_key(
    req: &SearchRequest,
    phrases: &[&str],
    candidate_limit: usize,
) -> String {
    format!(
        "{}\u{1f}{}\u{1f}{}\u{1f}{}\u{1f}{}\u{1f}{}\u{1f}{}",
        phrases.join("\u{1e}"),
        candidate_limit,
        req.source.as_deref().unwrap_or(""),
        req.document_type.as_deref().unwrap_or(""),
        req.date_from.as_deref().unwrap_or(""),
        req.date_to.as_deref().unwrap_or(""),
        req.exclude_uri.as_deref().unwrap_or(""),
    )
}

pub(super) fn load_literal_candidates(
    db: &Connection,
    phrases: &[&str],
    filter_sql: &str,
    filter_args: Vec<rusqlite::types::Value>,
    candidate_limit: usize,
) -> rusqlite::Result<Vec<LiteralCandidate>> {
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
    let mut fallback = db.prepare(&sql)?;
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
    Ok(candidates)
}

pub(super) fn decode_semantic_row(
    r: &rusqlite::Row<'_>,
) -> rusqlite::Result<(i64, Option<(SemanticCandidate, usize)>)> {
    let rowid = r.get::<_, i64>(0)?;
    let encoded = r.get::<_, String>(13)?;
    let Ok(vector) = serde_json::from_str::<Vec<f32>>(&encoded) else {
        return Ok((rowid, None));
    };
    let vector_len_bytes = vector.len() * std::mem::size_of::<f32>();
    let norm = vector_norm_f32(&vector);
    let candidate = SemanticCandidate {
        document_id: r.get(1)?,
        chunk_id: r.get(2)?,
        title: r.get(3)?,
        uri: r.get(4)?,
        source_type: r.get(5)?,
        source_id: r.get(6)?,
        document_type: r.get(7)?,
        modified_at: r.get(8)?,
        text: r.get(9)?,
        page: r.get(10)?,
        heading_path: r.get(11)?,
        index_status: r.get(12)?,
        vector,
        norm,
    };
    Ok((rowid, Some((candidate, vector_len_bytes))))
}

pub(super) fn consider_semantic_candidate(
    req: &SearchRequest,
    limit: usize,
    query_vector: &[f64],
    q_norm: f64,
    candidate: &SemanticCandidate,
    top_k: &mut Vec<SearchResult>,
) {
    if limit == 0
        || req.exclude_uri.as_deref() == Some(candidate.uri.as_str())
        || !matches_filters(
            req,
            &candidate.source_id,
            candidate.document_type.as_deref(),
            candidate.modified_at.as_deref(),
        )
    {
        return;
    }
    let similarity = cosine_with_norms(query_vector, q_norm, &candidate.vector, candidate.norm);
    if similarity <= 0.12 {
        return;
    }
    let weighted = similarity * 0.82;
    if top_k.len() >= limit && weighted <= top_k.last().unwrap().score {
        return;
    }
    let idx = top_k.partition_point(|existing| existing.score >= weighted);
    if idx >= limit {
        return;
    }
    top_k.insert(
        idx,
        SearchResult {
            document_id: candidate.document_id.clone(),
            chunk_id: Some(candidate.chunk_id.clone()),
            title: candidate.title.clone(),
            uri: candidate.uri.clone(),
            source_type: candidate.source_type.clone(),
            document_type: candidate.document_type.clone(),
            modified_at: candidate.modified_at.clone(),
            index_status: candidate.index_status.clone(),
            snippet: make_snippet(&candidate.text, &req.query),
            score: weighted,
            reasons: vec!["semantic_hash".into()],
            page: candidate.page,
            heading_path: candidate.heading_path.clone(),
        },
    );
    if top_k.len() > limit {
        top_k.pop();
    }
}

pub(super) fn rank_semantic_candidates(
    req: &SearchRequest,
    limit: usize,
    query_vector: &[f64],
    candidates: &[SemanticCandidate],
) -> Vec<SearchResult> {
    let q_norm = vector_norm_f64(query_vector);
    let mut ranked: Vec<SearchResult> = Vec::with_capacity(limit.min(32));
    for candidate in candidates {
        consider_semantic_candidate(req, limit, query_vector, q_norm, candidate, &mut ranked);
    }
    ranked
}


#[cfg(test)]
mod tests {
    use super::*;

    fn sample_row(id: &str, title: &str) -> CatalogRow {
        let uri = format!("file:///{id}.md");
        CatalogRow {
            id: id.to_string(),
            title: title.to_string(),
            title_key: normalize(title),
            path_key: normalize(&uri),
            uri,
            source_type: "local".to_string(),
            source_id: "src-1".to_string(),
            document_type: Some("note".to_string()),
            modified_at: None,
            aliases: Vec::new(),
            tags: Vec::new(),
            is_pdf: false,
            index_status: Some("indexed".to_string()),
        }
    }

    #[test]
    fn insert_metadata_hit_limit_zero_is_noop() {
        let mut out = Vec::new();
        let row = sample_row("doc-1", "Alpha");
        insert_metadata_hit(&mut out, 0, &row, 0.9, "metadata");
        assert!(out.is_empty());
    }

    #[test]
    fn insert_metadata_hit_respects_limit_and_ordering() {
        let mut out = Vec::new();
        insert_metadata_hit(&mut out, 2, &sample_row("doc-1", "Low"), 0.5, "metadata");
        insert_metadata_hit(&mut out, 2, &sample_row("doc-2", "High"), 0.9, "metadata");
        insert_metadata_hit(&mut out, 2, &sample_row("doc-3", "Mid"), 0.7, "metadata");
        assert_eq!(out.len(), 2);
        assert_eq!(out[0].document_id, "doc-2");
        assert_eq!(out[1].document_id, "doc-3");
    }

    fn sample_semantic_candidate(id: &str, vector: Vec<f32>) -> SemanticCandidate {
        let norm = vector_norm_f32(&vector);
        SemanticCandidate {
            document_id: id.to_string(),
            chunk_id: format!("chunk-{id}"),
            title: format!("Title {id}"),
            uri: format!("file:///{id}.md"),
            source_type: "local".to_string(),
            source_id: "src-1".to_string(),
            document_type: Some("note".to_string()),
            modified_at: None,
            text: "alpha beta gamma".to_string(),
            page: None,
            heading_path: None,
            index_status: Some("indexed".to_string()),
            vector,
            norm,
        }
    }

    #[test]
    fn consider_semantic_candidate_limit_zero_is_noop() {
        let req = SearchRequest {
            contract_version: Some(1),
            query: "alpha".into(),
            mode: Some("semantic".into()),
            source: None,
            document_type: None,
            date_from: None,
            date_to: None,
            limit: Some(0),
            exclude_uri: None,
        };
        let query = vec![1.0, 0.0];
        let candidate = sample_semantic_candidate("d1", vec![1.0, 0.0]);
        let mut top_k = Vec::new();
        consider_semantic_candidate(&req, 0, &query, 1.0, &candidate, &mut top_k);
        assert!(top_k.is_empty());
    }

    #[test]
    fn rank_semantic_candidates_orders_filters_and_truncates() {
        let req = SearchRequest {
            contract_version: Some(1),
            query: "alpha".into(),
            mode: Some("semantic".into()),
            source: None,
            document_type: None,
            date_from: None,
            date_to: None,
            limit: Some(2),
            exclude_uri: Some("file:///excluded.md".into()),
        };
        let query = vec![1.0, 0.0];
        let candidates = vec![
            sample_semantic_candidate("excluded", vec![1.0, 0.0]),
            sample_semantic_candidate("low", vec![0.4, 0.9]),
            sample_semantic_candidate("high", vec![1.0, 0.0]),
            sample_semantic_candidate("mid", vec![0.8, 0.6]),
        ];
        let ranked = rank_semantic_candidates(&req, 2, &query, &candidates);
        assert_eq!(ranked.len(), 2);
        assert_eq!(ranked[0].document_id, "high");
        assert_eq!(ranked[1].document_id, "mid");
    }
}
