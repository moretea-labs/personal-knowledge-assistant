use super::*;
use super::literal_cache::LITERAL_EXTERNAL_REVISION_TTL;

#[test]
fn literal_cache_tolerates_external_data_version_within_ttl() {
    use std::time::{SystemTime, UNIX_EPOCH};

    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let path = std::env::temp_dir().join(format!(
        "pks-literal-ttl-{}-{nonce}.sqlite",
        std::process::id()
    ));
    let _ = std::fs::remove_file(&path);

    let writer = Connection::open(&path).unwrap();
    writer
        .execute_batch(
            "CREATE TABLE documents(id TEXT PRIMARY KEY,title TEXT,uri TEXT,source_id TEXT,source_type TEXT,document_type TEXT,modified_at TEXT,index_status TEXT,tags_json TEXT,deleted_at TEXT);
             CREATE TABLE chunks(id TEXT PRIMARY KEY,document_id TEXT,text TEXT,page INTEGER,heading_path TEXT);
                 CREATE VIRTUAL TABLE chunks_fts USING fts5(chunk_id UNINDEXED,document_id UNINDEXED,text,title);
             INSERT INTO documents VALUES('d1','Han 1','/h1.md','docs','local','note','2026-12-11','indexed','[]',NULL);
             INSERT INTO chunks VALUES('c1','d1','中文缓存稳定性测试',NULL,NULL);",
        )
        .unwrap();
    drop(writer);

    let handle = PksHandle::open(&path).unwrap();
    let req = SearchRequest {
        contract_version: Some(1),
        query: "中文缓存".into(),
        mode: Some("fts".into()),
        source: None,
        document_type: None,
        date_from: None,
        date_to: None,
        limit: Some(5),
        exclude_uri: None,
    };
    assert_eq!(handle.search(&req).unwrap().results.len(), 1);
    let first_ptr = handle.literal_cache.borrow().as_ref().unwrap().candidates.as_ptr();

    // Simulate external daemon write bumping PRAGMA data_version
    let external = Connection::open(&path).unwrap();
    external
        .execute(
            "INSERT INTO documents VALUES('d2','Han 2','/h2.md','docs','local','note','2026-12-12','indexed','[]',NULL)",
            [],
        )
        .unwrap();
    external
        .execute(
            "INSERT INTO chunks VALUES('c2','d2','中文缓存外部写入',NULL,NULL)",
            [],
        )
        .unwrap();
    drop(external);

    // Within TTL, cache is preserved to absorb ~300ms data_version churn
    assert_eq!(handle.search(&req).unwrap().results.len(), 1);
    let warm_ptr = handle.literal_cache.borrow().as_ref().unwrap().candidates.as_ptr();
    assert_eq!(first_ptr, warm_ptr);

    // Once TTL expires, cache rebuilds and picks up the external write
    handle.literal_cache.borrow_mut().as_mut().unwrap().cached_at =
        std::time::Instant::now() - LITERAL_EXTERNAL_REVISION_TTL - std::time::Duration::from_millis(50);
    assert_eq!(handle.search(&req).unwrap().results.len(), 2);

    drop(handle);
    let _ = std::fs::remove_file(&path);
}

#[test]
fn catalog_cache_tolerates_external_data_version_within_ttl() {
    use std::time::{SystemTime, UNIX_EPOCH};

    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let path = std::env::temp_dir().join(format!(
        "pks-catalog-ttl-{}-{nonce}.sqlite",
        std::process::id()
    ));
    let _ = std::fs::remove_file(&path);

    let writer = Connection::open(&path).unwrap();
    writer
        .execute_batch(
            "CREATE TABLE documents(id TEXT PRIMARY KEY,title TEXT,uri TEXT,source_id TEXT,source_type TEXT,document_type TEXT,modified_at TEXT,index_status TEXT,tags_json TEXT,deleted_at TEXT);
             CREATE TABLE chunks(id TEXT PRIMARY KEY,document_id TEXT,text TEXT,page INTEGER,heading_path TEXT);
             CREATE TABLE corrections(target_id TEXT,field TEXT,new_value TEXT);
             INSERT INTO documents VALUES('d1','Catalog Alpha','/alpha.md','docs','local','note','2026-12-11','indexed','[]',NULL);",
        )
        .unwrap();
    drop(writer);

    let handle = PksHandle::open(&path).unwrap();
    let req = SearchRequest {
        contract_version: Some(1),
        query: "Catalog".into(),
        mode: Some("metadata".into()),
        source: None,
        document_type: None,
        date_from: None,
        date_to: None,
        limit: Some(5),
        exclude_uri: None,
    };
    assert_eq!(handle.search(&req).unwrap().results.len(), 1);
    let first_ptr = handle.catalog_cache.borrow().as_ref().unwrap().rows.as_ptr();

    // Simulate external daemon write bumping PRAGMA data_version
    let external = Connection::open(&path).unwrap();
    external
        .execute(
            "INSERT INTO documents VALUES('d2','Catalog Beta','/beta.md','docs','local','note','2026-12-12','indexed','[]',NULL)",
            [],
        )
        .unwrap();
    drop(external);

    // Within TTL, catalog cache stays warm to absorb ~300ms data_version churn
    assert_eq!(handle.search(&req).unwrap().results.len(), 1);
    let warm_ptr = handle.catalog_cache.borrow().as_ref().unwrap().rows.as_ptr();
    assert_eq!(first_ptr, warm_ptr);

    // Once TTL expires, catalog cache rebuilds and picks up external write
    handle.catalog_cache.borrow_mut().as_mut().unwrap().cached_at =
        std::time::Instant::now() - LITERAL_EXTERNAL_REVISION_TTL - std::time::Duration::from_millis(50);
    assert_eq!(handle.search(&req).unwrap().results.len(), 2);

    drop(handle);
    let _ = std::fs::remove_file(&path);
}
