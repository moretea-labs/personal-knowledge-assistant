use crate::SearchResult;
use std::time::{Duration, Instant};

pub(crate) const LITERAL_EXTERNAL_REVISION_TTL: Duration = Duration::from_secs(5);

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
        self.key == key
            && (self.revision == revision
                || (self.revision.0 == revision.0
                    && self.cached_at.elapsed() < LITERAL_EXTERNAL_REVISION_TTL))
    }
}
