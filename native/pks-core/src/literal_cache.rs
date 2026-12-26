use crate::SearchResult;
use std::time::{Duration, Instant};

pub(crate) const LITERAL_EXTERNAL_REVISION_TTL: Duration = Duration::from_secs(5);

pub(crate) fn revision_is_fresh(
    cached_revision: (i64, i64),
    current_revision: (i64, i64),
    cached_at: Instant,
) -> bool {
    cached_revision == current_revision
        || (cached_revision.0 == current_revision.0
            && cached_at.elapsed() < LITERAL_EXTERNAL_REVISION_TTL)
}

#[derive(Debug, Clone)]
pub(crate) struct LiteralCandidate {
    pub(crate) hit: SearchResult,
    pub(crate) text: String,
    pub(crate) source_id: String,
}

#[derive(Debug)]
pub(crate) struct LiteralCache {
    pub(crate) revision: (i64, i64),
    pub(crate) cached_at: Instant,
    pub(crate) key: String,
    pub(crate) candidates: Vec<LiteralCandidate>,
}

impl LiteralCache {
    pub(crate) fn is_fresh(&self, key: &str, revision: (i64, i64)) -> bool {
        self.key == key && revision_is_fresh(self.revision, revision, self.cached_at)
    }
}

#[derive(Debug, Clone)]
pub(crate) struct CatalogRow {
    pub(crate) id: String,
    pub(crate) title: String,
    pub(crate) uri: String,
    pub(crate) source_id: String,
    pub(crate) source_type: String,
    pub(crate) document_type: Option<String>,
    pub(crate) modified_at: Option<String>,
    pub(crate) index_status: Option<String>,
    pub(crate) title_key: String,
    pub(crate) path_key: String,
    pub(crate) is_pdf: bool,
    pub(crate) aliases: Vec<String>,
    pub(crate) tags: Vec<String>,
}

#[derive(Debug)]
pub(crate) struct CatalogCache {
    pub(crate) revision: (i64, i64),
    pub(crate) cached_at: Instant,
    pub(crate) rows: Vec<CatalogRow>,
}

impl CatalogCache {
    pub(crate) fn is_fresh(&self, revision: (i64, i64)) -> bool {
        revision_is_fresh(self.revision, revision, self.cached_at)
    }
}
