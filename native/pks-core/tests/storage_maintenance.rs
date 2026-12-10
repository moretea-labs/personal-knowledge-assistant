use pks_core::PksHandle;
use rusqlite::Connection;
use std::fs;

#[test]
fn oversized_wal_defers_for_reader_then_reclaims_without_data_loss() {
    let root = std::env::temp_dir().join(format!("pks-maintenance-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let path = root.join("knowledge.db");
    let core = PksHandle::open_embedded(&path).unwrap();
    let writer = Connection::open(&path).unwrap();
    writer.execute_batch("PRAGMA wal_autocheckpoint=0; CREATE TABLE fixture_payload (data BLOB); INSERT INTO fixture_payload VALUES (zeroblob(1));").unwrap();
    let reader = Connection::open(&path).unwrap();
    reader.execute_batch("BEGIN").unwrap();
    assert_eq!(
        reader
            .query_row("SELECT length(data) FROM fixture_payload", [], |r| r
                .get::<_, i64>(0))
            .unwrap(),
        1
    );
    writer
        .execute("UPDATE fixture_payload SET data=zeroblob(20971520)", [])
        .unwrap();
    let held = core.maintain_embedded_storage().unwrap();
    assert!(held.wal_bytes_before >= 16 * 1024 * 1024);
    assert_eq!(held.checkpoint, "deferred");
    assert_eq!(
        reader
            .query_row("SELECT length(data) FROM fixture_payload", [], |r| r
                .get::<_, i64>(0))
            .unwrap(),
        1
    );
    reader.execute_batch("COMMIT").unwrap();
    let reclaimed = core.maintain_embedded_storage().unwrap();
    assert_eq!(reclaimed.checkpoint, "truncated");
    assert_eq!(reclaimed.wal_bytes_after, 0);
    assert_eq!(
        writer
            .query_row("SELECT length(data) FROM fixture_payload", [], |r| r
                .get::<_, i64>(0))
            .unwrap(),
        20971520
    );
    assert_eq!(
        core.maintain_embedded_storage().unwrap().checkpoint,
        "below_threshold"
    );
    drop(reader);
    drop(writer);
    drop(core);
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn purge_expired_index_data_only_removes_tombstones_past_retention() {
    let root = std::env::temp_dir().join(format!("pks-purge-{}-2", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let path = root.join("knowledge.db");
    let mut core = PksHandle::open_embedded(&path).unwrap();

    let writer = Connection::open(&path).unwrap();
    writer
        .execute_batch(
            "PRAGMA foreign_keys = OFF;
             INSERT INTO sources (id, type, name, root_uri, created_at, updated_at)
             VALUES ('src_old', 'local', 'Old', '/tmp/old', datetime('now', '-60 days'), datetime('now', '-60 days'));
             INSERT INTO documents (id, source_id, source_type, uri, canonical_uri, title, index_status, deleted_at, created_at, modified_at)
             VALUES
               ('doc_expired', 'src_old', 'local', '/tmp/old/a.md', '/tmp/old/a.md', 'Expired', 'deleted', datetime('now', '-45 days'), datetime('now', '-60 days'), datetime('now', '-45 days')),
               ('doc_recent_del', 'src_old', 'local', '/tmp/old/b.md', '/tmp/old/b.md', 'RecentDel', 'deleted', datetime('now', '-2 days'), datetime('now', '-10 days'), datetime('now', '-2 days')),
               ('doc_active', 'src_old', 'local', '/tmp/old/c.md', '/tmp/old/c.md', 'Active', 'indexed', NULL, datetime('now', '-10 days'), datetime('now', '-1 day'));
             INSERT INTO chunks (id, document_id, ordinal, text, start_offset, end_offset, content_hash)
             VALUES
               ('chk_expired', 'doc_expired', 0, 'orphan expired chunk', 0, 20, 'h_exp'),
               ('chk_active', 'doc_active', 0, 'live active chunk', 0, 17, 'h_act');
             INSERT INTO chunks_fts (chunk_id, document_id, title, text)
             VALUES
               ('chk_expired', 'doc_expired', 'Expired', 'orphan expired chunk'),
               ('chk_active', 'doc_active', 'Active', 'live active chunk');
             INSERT INTO sync_state (source_id, last_scan_at, stats_json)
             VALUES ('src_old', datetime('now', '-45 days'), '{}');"
        )
        .unwrap();

    let res = core.purge_expired_index_data(30).unwrap();
    assert_eq!(res.purged_documents, 1);
    assert_eq!(res.purged_chunks, 1);
    assert_eq!(res.purged_sync_states, 0); // doc_recent_del & doc_active still belong to src_old

    let remaining_docs: i64 = writer
        .query_row("SELECT COUNT(*) FROM documents", [], |r| r.get(0))
        .unwrap();
    assert_eq!(remaining_docs, 2);

    let remaining_fts: i64 = writer
        .query_row("SELECT COUNT(*) FROM chunks_fts WHERE document_id='doc_expired'", [], |r| r.get(0))
        .unwrap();
    assert_eq!(remaining_fts, 0);

    drop(writer);
    drop(core);
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn purge_expired_index_data_cleans_historical_soft_deleted_and_dangling_orphan_chunks() {
    let root = std::env::temp_dir().join(format!("pks-purge-orphan-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let path = root.join("knowledge.db");
    let mut core = PksHandle::open_embedded(&path).unwrap();

    let writer = Connection::open(&path).unwrap();
    writer
        .execute_batch(
            "PRAGMA foreign_keys = OFF;
             INSERT INTO sources (id, type, name, root_uri, created_at, updated_at)
             VALUES ('src_hist', 'local', 'Hist', '/tmp/hist', datetime('now', '-10 days'), datetime('now', '-10 days'));
             INSERT INTO documents (id, source_id, source_type, uri, canonical_uri, title, index_status, deleted_at, created_at, modified_at)
             VALUES
               ('doc_recent_del', 'src_hist', 'local', '/tmp/hist/del.md', '/tmp/hist/del.md', 'RecentDel', 'deleted', datetime('now', '-2 days'), datetime('now', '-10 days'), datetime('now', '-2 days')),
               ('doc_active', 'src_hist', 'local', '/tmp/hist/live.md', '/tmp/hist/live.md', 'Active', 'indexed', NULL, datetime('now', '-10 days'), datetime('now', '-1 day'));
             INSERT INTO chunks (id, document_id, ordinal, text, start_offset, end_offset, content_hash)
             VALUES
               ('chk_hist_del', 'doc_recent_del', 0, 'legacy soft-deleted body', 0, 24, 'h_del'),
               ('chk_dangling', 'doc_ghost_missing', 0, 'dangling ghost body', 0, 19, 'h_ghost'),
               ('chk_active', 'doc_active', 0, 'live active body', 0, 16, 'h_live');
             INSERT INTO chunks_fts (chunk_id, document_id, title, text)
             VALUES
               ('chk_hist_del', 'doc_recent_del', 'RecentDel', 'legacy soft-deleted body'),
               ('chk_dangling', 'doc_ghost_missing', 'Ghost', 'dangling ghost body'),
               ('chk_active', 'doc_active', 'Active', 'live active body');"
        )
        .unwrap();

    let first = core.purge_expired_index_data(30).unwrap();
    assert_eq!(first.purged_documents, 0);
    assert_eq!(first.purged_chunks, 2);

    let remaining_chunks: i64 = writer
        .query_row("SELECT COUNT(*) FROM chunks", [], |r| r.get(0))
        .unwrap();
    let remaining_fts: i64 = writer
        .query_row("SELECT COUNT(*) FROM chunks_fts", [], |r| r.get(0))
        .unwrap();
    assert_eq!(remaining_chunks, 1);
    assert_eq!(remaining_fts, 1);

    // Idempotent second call
    let second = core.purge_expired_index_data(30).unwrap();
    assert_eq!(second.purged_documents, 0);
    assert_eq!(second.purged_chunks, 0);

    drop(writer);
    drop(core);
    fs::remove_dir_all(root).unwrap();
}


#[test]
fn purge_expired_index_data_with_contract_validates_version() {
    let root = std::env::temp_dir().join(format!("pks-purge-contract-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let path = root.join("knowledge.db");
    let mut core = PksHandle::open_embedded(&path).unwrap();

    let bad = pks_core::PurgeExpiredIndexDataRequest {
        contract_version: Some(99),
        retention_days: 30,
    };
    assert!(core.purge_expired_index_data_with_contract(&bad).is_err());

    let ok = pks_core::PurgeExpiredIndexDataRequest {
        contract_version: Some(1),
        retention_days: 30,
    };
    let resp = core.purge_expired_index_data_with_contract(&ok).unwrap();
    assert_eq!(resp.contract_version, 1);
    assert_eq!(resp.purged_documents, 0);
    assert_eq!(resp.purged_chunks, 0);
    assert_eq!(resp.purged_sync_states, 0);

    drop(core);
    fs::remove_dir_all(root).unwrap();
}


#[test]
fn purge_embedded_source_physically_removes_entire_source_scope() {
    let root = std::env::temp_dir().join(format!("pks-purge-src-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let path = root.join("knowledge.db");
    let mut core = PksHandle::open_embedded(&path).unwrap();
    let root_a = root.join("a").display().to_string();
    let root_b = root.join("b").display().to_string();

    core.index_embedded_document(&pks_core::EmbeddedDocumentRequest {
        contract_version: Some(1),
        source_id: "src_a".into(),
        source_type: "local".into(),
        source_name: Some("A".into()),
        root_uri: Some(root_a.clone()),
        uri: format!("{root_a}/1.md"),
        title: "One".into(),
        text: Some("# One\nAlpha content".into()),
        created_at: None,
        modified_at: None,
        document_type: Some("note".into()),
        tags: vec![],
        index_status: Some("indexed".into()),
    })
    .unwrap();

    core.index_embedded_document(&pks_core::EmbeddedDocumentRequest {
        contract_version: Some(1),
        source_id: "src_b".into(),
        source_type: "local".into(),
        source_name: Some("B".into()),
        root_uri: Some(root_b.clone()),
        uri: format!("{root_b}/2.md"),
        title: "Two".into(),
        text: Some("# Two\nBeta content".into()),
        created_at: None,
        modified_at: None,
        document_type: Some("note".into()),
        tags: vec![],
        index_status: Some("indexed".into()),
    })
    .unwrap();

    let res = core
        .purge_embedded_source(&pks_core::PurgeSourceRequest {
            contract_version: Some(1),
            source_id: "src_a".into(),
        })
        .unwrap();
    assert_eq!(res.purged_documents, 1);
    assert_eq!(res.purged_chunks, 1);

    let retry = core
        .purge_embedded_source(&pks_core::PurgeSourceRequest {
            contract_version: Some(1),
            source_id: "src_a".into(),
        })
        .unwrap();
    assert_eq!(retry.purged_documents, 0);
    assert_eq!(retry.purged_chunks, 0);

    let conn = Connection::open(&path).unwrap();
    let count = |sql: &str| -> i64 { conn.query_row(sql, [], |r| r.get(0)).unwrap() };
    assert_eq!(count("SELECT COUNT(*) FROM sources WHERE id='src_a'"), 0);
    assert_eq!(count("SELECT COUNT(*) FROM documents WHERE source_id='src_a'"), 0);
    assert_eq!(count("SELECT COUNT(*) FROM documents WHERE source_id='src_b'"), 1);
    assert_eq!(count("SELECT COUNT(*) FROM chunks"), 1);
    assert_eq!(count("SELECT COUNT(*) FROM chunks_fts"), 1);

    drop(conn);
    drop(core);
    fs::remove_dir_all(root).unwrap();
}


#[test]
fn maintain_embedded_storage_compacts_freelist_and_respects_low_disk_and_readers() {
    let root = std::env::temp_dir().join(format!("pks-compact-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let path = root.join("knowledge.db");
    let core = PksHandle::open_embedded(&path).unwrap();

    let writer = Connection::open(&path).unwrap();
    writer
        .execute_batch(
            "CREATE TABLE scratch(payload TEXT);
             WITH RECURSIVE cnt(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM cnt WHERE x<400)
             INSERT INTO scratch(payload) SELECT hex(randomblob(500)) FROM cnt;
             DROP TABLE scratch;",
        )
        .unwrap();
    drop(writer);

    let low_disk = core
        .maintain_embedded_storage_with_options(16 * 1024 * 1024, 1024, Some(1024))
        .unwrap();
    assert_eq!(low_disk.compaction, "skipped_low_disk");
    assert!(low_disk.freelist_count > 0);

    let reader = Connection::open(&path).unwrap();
    reader.execute_batch("BEGIN IMMEDIATE; SELECT COUNT(*) FROM documents;").unwrap();
    let deferred = core
        .maintain_embedded_storage_with_options(16 * 1024 * 1024, 1024, Some(1024 * 1024 * 1024))
        .unwrap();
    assert_eq!(deferred.compaction, "deferred");
    reader.execute_batch("COMMIT;").unwrap();
    drop(reader);

    let vacuumed = core
        .maintain_embedded_storage_with_options(16 * 1024 * 1024, 1024, Some(1024 * 1024 * 1024))
        .unwrap();
    assert_eq!(vacuumed.compaction, "vacuumed");
    assert_eq!(vacuumed.freelist_count, 0);
    assert_eq!(vacuumed.reclaimable_bytes, 0);

    drop(core);
    fs::remove_dir_all(root).unwrap();
}


#[test]
fn recover_corrupt_embedded_database_quarantines_corrupt_file_and_is_idempotent() {
    let root = std::env::temp_dir().join(format!("pks-recover-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    fs::create_dir_all(&root).unwrap();
    let path = root.join("knowledge.db");
    fs::write(&path, b"not a sqlite database at all").unwrap();

    let res = PksHandle::recover_corrupt_embedded_database(&path).unwrap();
    assert!(res.recovered);
    let q_path = res.quarantined_path.expect("quarantined path");
    assert!(std::path::Path::new(&q_path).exists());
    assert_eq!(fs::read(&q_path).unwrap(), b"not a sqlite database at all");

    let core = PksHandle::open_embedded(&path).unwrap();
    core.check_embedded_integrity().unwrap();
    drop(core);

    let second = PksHandle::recover_corrupt_embedded_database(&path).unwrap();
    assert!(!second.recovered);
    assert!(second.quarantined_path.is_none());

    fs::remove_dir_all(root).unwrap();
}


#[test]
fn embedded_churn_soak_keeps_index_and_storage_bounded() {
    let root = std::env::temp_dir().join(format!("pks-churn-soak-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let db_path = root.join("knowledge.db");
    let docs_root = root.join("vault").display().to_string();
    let mut core = PksHandle::open_embedded(&db_path).unwrap();

    for round in 0..10 {
        let mut seen = Vec::with_capacity(15);
        for i in 0..15 {
            let uri = format!("{docs_root}/round_{}_doc_{i}.md", if i < 2 { round } else { 0 });
            let body = format!(
                "# Doc {i} Round {round}\nUniqueTokenR{round}I{i} {}",
                "payload ".repeat(120)
            );
            core.index_embedded_document(&pks_core::EmbeddedDocumentRequest {
                contract_version: Some(1),
                source_id: "soak_src".into(),
                source_type: "local".into(),
                source_name: Some("Soak".into()),
                root_uri: Some(docs_root.clone()),
                uri: uri.clone(),
                title: format!("Doc {i}"),
                text: Some(body),
                created_at: None,
                modified_at: None,
                document_type: Some("note".into()),
                tags: vec![],
                index_status: Some("indexed".into()),
            })
            .unwrap();
            seen.push(uri);
        }
        let fin = core
            .finalize_embedded_source(&pks_core::FinalizeSourceRequest {
                contract_version: Some(1),
                source_id: "soak_src".into(),
                seen_uris: seen,
            })
            .unwrap();
        if round > 0 {
            assert_eq!(fin.deleted, 2);
        }
        let _ = core
            .maintain_embedded_storage_with_options(64 * 1024, 16 * 1024, Some(1024 * 1024 * 1024))
            .unwrap();
    }

    let conn = Connection::open(&db_path).unwrap();
    let active_docs: i64 = conn
        .query_row(
            "SELECT COUNT(*) FROM documents WHERE source_id='soak_src' AND deleted_at IS NULL",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(active_docs, 15);

    let active_chunks: i64 = conn
        .query_row("SELECT COUNT(*) FROM chunks", [], |r| r.get(0))
        .unwrap();
    let active_fts: i64 = conn
        .query_row("SELECT COUNT(*) FROM chunks_fts", [], |r| r.get(0))
        .unwrap();
    assert_eq!(active_chunks, 15);
    assert_eq!(active_fts, 15);

    let ghost_fts: i64 = conn
        .query_row(
            "SELECT COUNT(*) FROM chunks_fts WHERE chunks_fts MATCH 'UniqueTokenR0I0'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(ghost_fts, 0);

    let m1 = core
        .maintain_embedded_storage_with_options(64 * 1024, 16 * 1024, Some(1024 * 1024 * 1024))
        .unwrap();
    let m2 = core
        .maintain_embedded_storage_with_options(64 * 1024, 16 * 1024, Some(1024 * 1024 * 1024))
        .unwrap();
    assert_eq!(m2.compaction, "below_threshold");
    assert!(m2.freelist_count <= m1.freelist_count);

    let purged = core
        .purge_embedded_source(&pks_core::PurgeSourceRequest {
            contract_version: Some(1),
            source_id: "soak_src".into(),
        })
        .unwrap();
    assert!(purged.purged_documents >= 15);

    let remaining_chunks: i64 = conn
        .query_row("SELECT COUNT(*) FROM chunks", [], |r| r.get(0))
        .unwrap();
    let remaining_fts: i64 = conn
        .query_row("SELECT COUNT(*) FROM chunks_fts", [], |r| r.get(0))
        .unwrap();
    assert_eq!(remaining_chunks, 0);
    assert_eq!(remaining_fts, 0);

    drop(conn);
    drop(core);
    fs::remove_dir_all(root).unwrap();
}


#[test]
fn index_generation_upgrade_invalidates_active_hashes_and_preserves_tombstones() {
    let root = std::env::temp_dir().join(format!("pks-gen-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let path = root.join("knowledge.db");
    let mut core = PksHandle::open_embedded(&path).unwrap();
    assert_eq!(core.index_generation().unwrap(), 1);

    let root_uri = root.join("vault").display().to_string();
    core.index_embedded_document(&pks_core::EmbeddedDocumentRequest {
        contract_version: Some(1),
        source_id: "gen_src".into(),
        source_type: "local".into(),
        source_name: Some("Gen".into()),
        root_uri: Some(root_uri.clone()),
        uri: format!("{root_uri}/a.md"),
        title: "A".into(),
        text: Some("# A\nBody".into()),
        created_at: None,
        modified_at: None,
        document_type: Some("note".into()),
        tags: vec![],
        index_status: Some("indexed".into()),
    })
    .unwrap();
    drop(core);

    let conn = Connection::open(&path).unwrap();
    let upgraded = PksHandle::reconcile_index_generation(&conn, 2).unwrap();
    assert!(upgraded);
    let hash: Option<String> = conn
        .query_row("SELECT content_hash FROM documents WHERE title='A'", [], |r| r.get(0))
        .unwrap();
    assert!(hash.is_none());
    let status: String = conn
        .query_row("SELECT index_status FROM documents WHERE title='A'", [], |r| r.get(0))
        .unwrap();
    assert_eq!(status, "pending");

    let second = PksHandle::reconcile_index_generation(&conn, 2).unwrap();
    assert!(!second);

    drop(conn);
    fs::remove_dir_all(root).unwrap();
}


#[test]
fn index_version_config_fingerprint_and_targeted_invalidation() {
    let root = std::env::temp_dir().join(format!("pks-dl08-fp-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let path = root.join("knowledge.db");
    let mut core = PksHandle::open_embedded(&path).unwrap();

    let status0 = core.index_version_status().unwrap();
    assert_eq!(status0.version, pks_core::EmbeddedIndexVersion::current());
    assert_eq!(status0.config_fingerprint.len(), 64);
    assert_eq!(status0.invalidation_scope, "none");
    assert_eq!(status0.pending_reindex_count, 0);

    let root_uri = root.join("vault").display().to_string();
    core.index_embedded_document(&pks_core::EmbeddedDocumentRequest {
        contract_version: Some(1),
        source_id: "dl08_src".into(),
        source_type: "local".into(),
        source_name: Some("DL08".into()),
        root_uri: Some(root_uri.clone()),
        uri: format!("{root_uri}/note.md"),
        title: "Quantum Note".into(),
        text: Some("# Quantum\nStable searchable chunk body".into()),
        created_at: None,
        modified_at: None,
        document_type: Some("note".into()),
        tags: vec![],
        index_status: Some("indexed".into()),
    })
    .unwrap();
    core.index_embedded_document(&pks_core::EmbeddedDocumentRequest {
        contract_version: Some(1),
        source_id: "dl08_src".into(),
        source_type: "local".into(),
        source_name: Some("DL08".into()),
        root_uri: Some(root_uri.clone()),
        uri: format!("{root_uri}/paper.pdf"),
        title: "Paper.pdf".into(),
        text: None,
        created_at: None,
        modified_at: None,
        document_type: Some("pdf".into()),
        tags: vec![],
        index_status: Some("metadata_only".into()),
    })
    .unwrap();
    core.index_embedded_document(&pks_core::EmbeddedDocumentRequest {
        contract_version: Some(1),
        source_id: "dl08_src".into(),
        source_type: "local".into(),
        source_name: Some("DL08".into()),
        root_uri: Some(root_uri.clone()),
        uri: format!("{root_uri}/gone.md"),
        title: "Gone".into(),
        text: Some("Removed body".into()),
        created_at: None,
        modified_at: None,
        document_type: Some("note".into()),
        tags: vec![],
        index_status: Some("indexed".into()),
    })
    .unwrap();
    core.finalize_embedded_source(&pks_core::FinalizeSourceRequest {
        contract_version: Some(1),
        source_id: "dl08_src".into(),
        seen_uris: vec![format!("{root_uri}/note.md"), format!("{root_uri}/paper.pdf")],
    })
    .unwrap();
    drop(core);

    // 1) Chunking config change triggers targeted `content_chunks` invalidation:
    // active content note becomes pending, metadata_only PDF stays metadata_only,
    // tombstone stays deleted, and existing chunks remain searchable until reindex.
    let conn = Connection::open(&path).unwrap();
    let mut chunk_v2 = pks_core::EmbeddedIndexVersion::current();
    chunk_v2.chunk_max_chars = 2_048;
    let scope1 = PksHandle::reconcile_index_version(&conn, &chunk_v2).unwrap();
    assert_eq!(scope1, "content_chunks");

    let note_status: String = conn
        .query_row("SELECT index_status FROM documents WHERE title='Quantum Note'", [], |r| r.get(0))
        .unwrap();
    let pdf_status: String = conn
        .query_row("SELECT index_status FROM documents WHERE title='Paper.pdf'", [], |r| r.get(0))
        .unwrap();
    let gone_status: String = conn
        .query_row("SELECT index_status FROM documents WHERE title='Gone'", [], |r| r.get(0))
        .unwrap();
    let live_chunks: i64 = conn
        .query_row("SELECT COUNT(*) FROM chunks", [], |r| r.get(0))
        .unwrap();
    assert_eq!(note_status, "pending");
    assert_eq!(pdf_status, "metadata_only");
    assert_eq!(gone_status, "deleted");
    assert!(live_chunks >= 1, "existing chunks must remain searchable during incremental migration");

    // Idempotent second call with same config.
    let scope1_repeat = PksHandle::reconcile_index_version(&conn, &chunk_v2).unwrap();
    assert_eq!(scope1_repeat, "none");

    // 2) Generation upgrade triggers `schema_generation` invalidation across all active docs
    // while still preserving tombstones.
    let mut gen_v2 = chunk_v2.clone();
    gen_v2.index_generation = 2;
    let scope2 = PksHandle::reconcile_index_version(&conn, &gen_v2).unwrap();
    assert_eq!(scope2, "schema_generation");
    let pdf_status_after_gen: String = conn
        .query_row("SELECT index_status FROM documents WHERE title='Paper.pdf'", [], |r| r.get(0))
        .unwrap();
    let gone_status_after_gen: String = conn
        .query_row("SELECT index_status FROM documents WHERE title='Gone'", [], |r| r.get(0))
        .unwrap();
    assert_eq!(pdf_status_after_gen, "pending");
    assert_eq!(gone_status_after_gen, "deleted");

    drop(conn);
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn shadow_rebuild_atomic_promote_cleanup_and_rollback() {
    let root = std::env::temp_dir().join(format!("pks-dl08-shadow-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let live_path = root.join("knowledge.db");
    let root_uri = root.join("vault").display().to_string();

    // Populate live DB (generation 1) + a Class B user correction row.
    {
        let mut live = PksHandle::open_embedded(&live_path).unwrap();
        live.index_embedded_document(&pks_core::EmbeddedDocumentRequest {
            contract_version: Some(1),
            source_id: "shadow_src".into(),
            source_type: "local".into(),
            source_name: Some("Shadow".into()),
            root_uri: Some(root_uri.clone()),
            uri: format!("{root_uri}/v1.md"),
            title: "V1 Doc".into(),
            text: Some("Original generation one content".into()),
            created_at: None,
            modified_at: None,
            document_type: Some("note".into()),
            tags: vec![],
            index_status: Some("indexed".into()),
        })
        .unwrap();
    }
    {
        let conn = Connection::open(&live_path).unwrap();
        conn.execute(
            "INSERT INTO corrections(id,target_id,field,old_value,new_value,reason,created_at)
             VALUES('corr-1','doc-1','title','old','new','user fix','2026-12-10T00:00:00Z')",
            [],
        )
        .unwrap();
    }

    // Plant stale shadow and old rollback artifacts to verify cleanup.
    let stale_shadow = root.join("knowledge.db.gen-1.shadow-000001-999");
    let old_prev = root.join("knowledge.db.gen-0.prev-000001");
    fs::write(&stale_shadow, b"stale").unwrap();
    fs::write(&old_prev, b"old-prev").unwrap();

    // Build shadow DB for generation 2.
    let mut v2 = pks_core::EmbeddedIndexVersion::current();
    v2.index_generation = 2;
    let shadow_path = {
        let (mut shadow, spath) = PksHandle::open_shadow_embedded(&live_path, &v2).unwrap();
        shadow
            .index_embedded_document(&pks_core::EmbeddedDocumentRequest {
                contract_version: Some(1),
                source_id: "shadow_src".into(),
                source_type: "local".into(),
                source_name: Some("Shadow".into()),
                root_uri: Some(root_uri.clone()),
                uri: format!("{root_uri}/v2.md"),
                title: "V2 Doc".into(),
                text: Some("Rebuilt generation two content".into()),
                created_at: None,
                modified_at: None,
                document_type: Some("note".into()),
                tags: vec![],
                index_status: Some("indexed".into()),
            })
            .unwrap();
        spath
    };

    // Promote shadow DB atomically, keeping 1 rollback snapshot.
    let promoted = PksHandle::promote_shadow_database(&live_path, &shadow_path, 1).unwrap();
    assert!(promoted.promoted);
    let rollback_path = promoted.rollback_path.expect("rollback snapshot should be retained");
    assert!(promoted.cleaned_stale_files >= 2);
    assert!(!stale_shadow.exists());
    assert!(!old_prev.exists());

    // Verify promoted live DB has generation 2, V2 Doc, and preserved Class B correction.
    {
        let conn = Connection::open(&live_path).unwrap();
        let generation: i64 = conn.pragma_query_value(None, "user_version", |r| r.get(0)).unwrap();
        assert_eq!(generation, 2);
        let v2_count: i64 = conn
            .query_row("SELECT COUNT(*) FROM documents WHERE title='V2 Doc'", [], |r| r.get(0))
            .unwrap();
        let corr_count: i64 = conn
            .query_row("SELECT COUNT(*) FROM corrections WHERE id='corr-1'", [], |r| r.get(0))
            .unwrap();
        assert_eq!(v2_count, 1);
        assert_eq!(corr_count, 1);
    }

    // Roll back to generation 1 snapshot and verify V1 Doc is restored.
    let rolled_back = PksHandle::rollback_shadow_database(&live_path, &rollback_path).unwrap();
    assert!(rolled_back);
    {
        let conn = Connection::open(&live_path).unwrap();
        let generation: i64 = conn.pragma_query_value(None, "user_version", |r| r.get(0)).unwrap();
        assert_eq!(generation, 1);
        let v1_count: i64 = conn
            .query_row("SELECT COUNT(*) FROM documents WHERE title='V1 Doc'", [], |r| r.get(0))
            .unwrap();
        assert_eq!(v1_count, 1);
    }

    fs::remove_dir_all(root).unwrap();
}
