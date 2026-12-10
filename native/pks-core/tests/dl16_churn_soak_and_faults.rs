use pks_core::{
    EmbeddedDocumentRequest, EmbeddedIndexVersion, FinalizeSourceRequest, PksHandle,
    PurgeSourceRequest, SearchRequest,
};
use rusqlite::{Connection, OpenFlags};
use sha2::{Digest, Sha256};
use std::fs::{self, OpenOptions};
use std::io::{Seek, SeekFrom, Write};
use std::path::Path;
use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
};
use std::thread;

fn sha256_file(path: &Path) -> String {
    let bytes = fs::read(path).unwrap();
    let mut hasher = Sha256::new();
    hasher.update(&bytes);
    hex::encode(hasher.finalize())
}

fn make_doc(
    source_id: &str,
    root_uri: &str,
    uri: String,
    title: String,
    token: &str,
) -> EmbeddedDocumentRequest {
    EmbeddedDocumentRequest {
        contract_version: Some(1),
        source_id: source_id.to_string(),
        source_type: "local".to_string(),
        source_name: Some(source_id.to_string()),
        root_uri: Some(root_uri.to_string()),
        uri,
        title,
        text: Some(format!(
            "# Doc\nToken: {token}\n{}",
            "dl16 soak body text ".repeat(32)
        )),
        created_at: None,
        modified_at: None,
        document_type: Some("note".to_string()),
        tags: vec!["dl16".to_string()],
        index_status: Some("indexed".to_string()),
    }
}

#[test]
fn dl16_churn_soak_fixed_corpus_bounded_and_no_ghosts() {
    let root = std::env::temp_dir().join(format!("pks-dl16-soak-test-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let vault = root.join("vault");
    fs::create_dir_all(&vault).unwrap();

    // Synthetic source & annotation sidecar files whose checksums must remain invariant
    let src_file = vault.join("canonical.md");
    let ann_file = vault.join("canonical.leafspan-annotations.json");
    fs::write(&src_file, "# Canonical\nUser note content.\n").unwrap();
    fs::write(&ann_file, "{\"highlights\":[{\"page\":1}]}\n").unwrap();
    let src_sha = sha256_file(&src_file);
    let ann_sha = sha256_file(&ann_file);

    let db_path = root.join("knowledge.db");
    let mut core = PksHandle::open_embedded(&db_path).unwrap();
    let vault_str = vault.display().to_string();

    let primary_n = 80usize;
    let secondary_n = 20usize;
    let total_n = primary_n + secondary_n;

    let mut primary_uris: Vec<String> = (0..primary_n)
        .map(|i| format!("{vault_str}/p_{i}.md"))
        .collect();
    let mut primary_tokens: Vec<String> = (0..primary_n).map(|i| format!("InitTokP{i}")).collect();
    let mut retired = Vec::new();

    for i in 0..primary_n {
        core.index_embedded_document(&make_doc(
            "src_primary",
            &vault_str,
            primary_uris[i].clone(),
            format!("Primary {i}"),
            &primary_tokens[i],
        ))
        .unwrap();
    }
    core.finalize_embedded_source(&FinalizeSourceRequest {
        contract_version: Some(1),
        source_id: "src_primary".to_string(),
        seen_uris: primary_uris.clone(),
    })
    .unwrap();

    let sec_uris: Vec<String> = (0..secondary_n)
        .map(|i| format!("{vault_str}/s_{i}.md"))
        .collect();
    for i in 0..secondary_n {
        core.index_embedded_document(&make_doc(
            "src_secondary",
            &vault_str,
            sec_uris[i].clone(),
            format!("Secondary {i}"),
            &format!("SecTok{i}"),
        ))
        .unwrap();
    }
    core.finalize_embedded_source(&FinalizeSourceRequest {
        contract_version: Some(1),
        source_id: "src_secondary".to_string(),
        seen_uris: sec_uris.clone(),
    })
    .unwrap();

    let mut db_sizes = Vec::new();

    for round in 1..=10 {
        // Edit 8 docs
        for off in 0..8 {
            let idx = (round * 5 + off) % primary_n;
            retired.push(primary_tokens[idx].clone());
            primary_tokens[idx] = format!("EditTokR{round}I{idx}");
            core.index_embedded_document(&make_doc(
                "src_primary",
                &vault_str,
                primary_uris[idx].clone(),
                format!("Primary {idx} R{round}"),
                &primary_tokens[idx],
            ))
            .unwrap();
        }
        // Rename 4 docs & finalize old URIs
        for off in 0..4 {
            let idx = (40 + off) % primary_n;
            retired.push(primary_tokens[idx].clone());
            primary_uris[idx] = format!("{vault_str}/p_{idx}_ren_{round}.md");
            primary_tokens[idx] = format!("RenTokR{round}I{idx}");
            core.index_embedded_document(&make_doc(
                "src_primary",
                &vault_str,
                primary_uris[idx].clone(),
                format!("Primary {idx} Ren {round}"),
                &primary_tokens[idx],
            ))
            .unwrap();
        }
        let fin_ren = core
            .finalize_embedded_source(&FinalizeSourceRequest {
                contract_version: Some(1),
                source_id: "src_primary".to_string(),
                seen_uris: primary_uris.clone(),
            })
            .unwrap();
        assert_eq!(fin_ren.deleted, 4);
        // Delete 4 docs & purge & re-add
        let keep_seen: Vec<String> = primary_uris[4..].to_vec();
        let fin = core
            .finalize_embedded_source(&FinalizeSourceRequest {
                contract_version: Some(1),
                source_id: "src_primary".to_string(),
                seen_uris: keep_seen,
            })
            .unwrap();
        assert_eq!(fin.deleted, 4);
        let _ = core.purge_expired_index_data(0).unwrap();

        for idx in 0..4 {
            retired.push(primary_tokens[idx].clone());
            primary_uris[idx] = format!("{vault_str}/p_{idx}_readd_{round}.md");
            primary_tokens[idx] = format!("ReaddTokR{round}I{idx}");
            core.index_embedded_document(&make_doc(
                "src_primary",
                &vault_str,
                primary_uris[idx].clone(),
                format!("Primary {idx} Readd {round}"),
                &primary_tokens[idx],
            ))
            .unwrap();
        }
        core.finalize_embedded_source(&FinalizeSourceRequest {
            contract_version: Some(1),
            source_id: "src_primary".to_string(),
            seen_uris: primary_uris.clone(),
        })
        .unwrap();

        // Remove & re-add secondary source every 3 rounds
        if round % 3 == 0 {
            let purged = core
                .purge_embedded_source(&PurgeSourceRequest {
                    contract_version: Some(1),
                    source_id: "src_secondary".to_string(),
                })
                .unwrap();
            assert_eq!(purged.purged_documents, secondary_n);
            for i in 0..secondary_n {
                core.index_embedded_document(&make_doc(
                    "src_secondary",
                    &vault_str,
                    sec_uris[i].clone(),
                    format!("Secondary {i}"),
                    &format!("SecTok{i}"),
                ))
                .unwrap();
            }
            core.finalize_embedded_source(&FinalizeSourceRequest {
                contract_version: Some(1),
                source_id: "src_secondary".to_string(),
                seen_uris: sec_uris.clone(),
            })
            .unwrap();
        }

        // Restart every 2 rounds
        if round % 2 == 0 {
            drop(core);
            core = PksHandle::open_embedded(&db_path).unwrap();
        }

        let m1 = core
            .maintain_embedded_storage_with_options(64 * 1024, 16 * 1024, Some(1024 * 1024 * 1024))
            .unwrap();
        let m2 = core
            .maintain_embedded_storage_with_options(64 * 1024, 16 * 1024, Some(1024 * 1024 * 1024))
            .unwrap();
        assert_eq!(m2.checkpoint, "below_threshold");
        assert_eq!(m2.compaction, "below_threshold");
        assert!(m2.freelist_count <= m1.freelist_count);

        let conn = Connection::open_with_flags(&db_path, OpenFlags::SQLITE_OPEN_READ_ONLY).unwrap();
        let docs: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM documents WHERE deleted_at IS NULL",
                [],
                |r| r.get(0),
            )
            .unwrap();
        let chunks: i64 = conn
            .query_row("SELECT COUNT(*) FROM chunks", [], |r| r.get(0))
            .unwrap();
        let fts: i64 = conn
            .query_row("SELECT COUNT(*) FROM chunks_fts", [], |r| r.get(0))
            .unwrap();
        assert_eq!(docs, total_n as i64);
        assert_eq!(chunks, total_n as i64);
        assert_eq!(fts, total_n as i64);

        db_sizes.push(fs::metadata(&db_path).unwrap().len());
    }

    // No ghost search results for any retired token
    for tok in retired.iter().rev().take(15) {
        let res = core
            .search(&SearchRequest {
                contract_version: Some(1),
                query: tok.clone(),
                mode: Some("fts".to_string()),
                limit: Some(5),
                source: None,
                document_type: None,
                date_from: None,
                date_to: None,
                exclude_uri: None,
            })
            .unwrap();
        assert!(res.results.is_empty(), "ghost hit found for {tok}");
    }

    // Check DB size stability after round 2 warmup
    let base_db = db_sizes[1] as f64;
    let max_db = *db_sizes[1..].iter().max().unwrap() as f64;
    assert!(
        max_db <= base_db * 1.25 + 65536.0,
        "unbounded DB growth: base={base_db}, max={max_db}"
    );

    // Check source & annotation checksums untouched
    assert_eq!(sha256_file(&src_file), src_sha);
    assert_eq!(sha256_file(&ann_file), ann_sha);
    assert!(core.check_embedded_integrity_report().unwrap().healthy);

    // Remove all sources and verify 0 derived rows remain
    core.purge_embedded_source(&PurgeSourceRequest {
        contract_version: Some(1),
        source_id: "src_primary".to_string(),
    })
    .unwrap();
    core.purge_embedded_source(&PurgeSourceRequest {
        contract_version: Some(1),
        source_id: "src_secondary".to_string(),
    })
    .unwrap();
    let conn = Connection::open_with_flags(&db_path, OpenFlags::SQLITE_OPEN_READ_ONLY).unwrap();
    let rem_chunks: i64 = conn
        .query_row("SELECT COUNT(*) FROM chunks", [], |r| r.get(0))
        .unwrap();
    let rem_fts: i64 = conn
        .query_row("SELECT COUNT(*) FROM chunks_fts", [], |r| r.get(0))
        .unwrap();
    assert_eq!(rem_chunks, 0);
    assert_eq!(rem_fts, 0);

    drop(conn);
    drop(core);
    let _ = fs::remove_dir_all(root);
}

#[test]
fn dl16_long_running_reader_defers_wal_then_reclaims() {
    let root = std::env::temp_dir().join(format!("pks-dl16-reader-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let db_path = root.join("knowledge.db");
    let core = PksHandle::open_embedded(&db_path).unwrap();

    let writer = Connection::open(&db_path).unwrap();
    writer
        .execute_batch(
            "PRAGMA wal_autocheckpoint=0;
             CREATE TABLE soak_blob (id INTEGER PRIMARY KEY, payload BLOB);
             INSERT INTO soak_blob VALUES (1, zeroblob(16));",
        )
        .unwrap();

    let reader = Connection::open(&db_path).unwrap();
    reader.execute_batch("BEGIN").unwrap();
    let initial_len: i64 = reader
        .query_row("SELECT length(payload) FROM soak_blob WHERE id=1", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(initial_len, 16);

    writer
        .execute("UPDATE soak_blob SET payload = zeroblob(18874368) WHERE id=1", [])
        .unwrap();

    let deferred = core.maintain_embedded_storage().unwrap();
    assert_eq!(deferred.checkpoint, "deferred");
    assert!(deferred.wal_bytes_before >= 16 * 1024 * 1024);

    // Long-running reader still observes consistent snapshot
    let snap_len: i64 = reader
        .query_row("SELECT length(payload) FROM soak_blob WHERE id=1", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(snap_len, 16);

    reader.execute_batch("COMMIT").unwrap();
    let reclaimed = core.maintain_embedded_storage().unwrap();
    assert_eq!(reclaimed.checkpoint, "truncated");
    assert_eq!(reclaimed.wal_bytes_after, 0);

    drop(reader);
    drop(writer);
    drop(core);
    let _ = fs::remove_dir_all(root);
}

#[test]
fn dl16_low_disk_skips_compaction_safely() {
    let root = std::env::temp_dir().join(format!("pks-dl16-lowdisk-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let db_path = root.join("knowledge.db");
    let mut core = PksHandle::open_embedded(&db_path).unwrap();

    for i in 0..40 {
        core.index_embedded_document(&make_doc(
            "src_ld",
            "/tmp/ld",
            format!("/tmp/ld/d_{i}.md"),
            format!("LD {i}"),
            &format!("LowDiskTok{i}"),
        ))
        .unwrap();
    }
    core.finalize_embedded_source(&FinalizeSourceRequest {
        contract_version: Some(1),
        source_id: "src_ld".to_string(),
        seen_uris: vec!["/tmp/ld/d_0.md".to_string()],
    })
    .unwrap();
    let _ = core.purge_expired_index_data(0).unwrap();

    let low = core
        .maintain_embedded_storage_with_options(1024 * 1024, 1, Some(4096))
        .unwrap();
    assert_eq!(low.compaction, "skipped_low_disk");
    assert!(core.check_embedded_integrity_report().unwrap().healthy);

    let hits = core
        .search(&SearchRequest {
            contract_version: Some(1),
            query: "LowDiskTok0".to_string(),
            mode: Some("fts".to_string()),
            limit: Some(5),
            source: None,
            document_type: None,
            date_from: None,
            date_to: None,
            exclude_uri: None,
        })
        .unwrap();
    assert_eq!(hits.results.len(), 1);

    drop(core);
    let _ = fs::remove_dir_all(root);
}

#[test]
fn dl16_corrupt_database_quarantine_and_idempotent_recovery() {
    let root = std::env::temp_dir().join(format!("pks-dl16-corrupt-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let db_path = root.join("knowledge.db");
    {
        let mut core = PksHandle::open_embedded(&db_path).unwrap();
        core.index_embedded_document(&make_doc(
            "src_c",
            "/tmp/c",
            "/tmp/c/a.md".to_string(),
            "Corrupt Test".to_string(),
            "CorruptTok",
        ))
        .unwrap();
    }

    // Corrupt SQLite header bytes
    let mut file = OpenOptions::new().write(true).open(&db_path).unwrap();
    file.seek(SeekFrom::Start(0)).unwrap();
    file.write_all(b"CORRUPTED_HEADER_BYTES_FOR_DL16").unwrap();
    file.sync_all().unwrap();
    drop(file);

    let rec1 = PksHandle::recover_corrupt_embedded_database(&db_path).unwrap();
    assert!(rec1.recovered);
    assert!(rec1.quarantined_path.is_some());

    let reopened = PksHandle::open_embedded(&db_path).unwrap();
    assert!(reopened.check_embedded_integrity_report().unwrap().healthy);
    drop(reopened);

    // Second recovery on healthy DB is idempotent
    let rec2 = PksHandle::recover_corrupt_embedded_database(&db_path).unwrap();
    assert!(!rec2.recovered);
    assert!(rec2.quarantined_path.is_none());

    let _ = fs::remove_dir_all(root);
}

#[test]
fn dl16_external_concurrent_readers_and_writer_integrity() {
    let root = std::env::temp_dir().join(format!("pks-dl16-conc-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let db_path = root.join("knowledge.db");
    {
        let mut core = PksHandle::open_embedded(&db_path).unwrap();
        for i in 0..30 {
            core.index_embedded_document(&make_doc(
                "src_conc",
                "/tmp/conc",
                format!("/tmp/conc/doc_{i}.md"),
                format!("Conc {i}"),
                &format!("ConcBaseTok{i}"),
            ))
            .unwrap();
        }
    }

    let stop = Arc::new(AtomicBool::new(false));
    let mut handles = Vec::new();

    for t in 0..3 {
        let p = db_path.clone();
        let stop_flag = Arc::clone(&stop);
        handles.push(thread::spawn(move || {
            let reader = PksHandle::open_embedded(&p).unwrap();
            let mut reads = 0usize;
            while !stop_flag.load(Ordering::Relaxed) && reads < 25 {
                let res = reader.search(&SearchRequest {
                    contract_version: Some(1),
                    query: format!("ConcBaseTok{}", (reads + t) % 30),
                    mode: Some("fts".to_string()),
                    limit: Some(5),
                    source: None,
                    document_type: None,
                    date_from: None,
                    date_to: None,
                    exclude_uri: None,
                });
                assert!(res.is_ok(), "concurrent reader failed: {:?}", res.err());
                reads += 1;
            }
        }));
    }

    let writer_path = db_path.clone();
    let writer_thread = thread::spawn(move || {
        let mut writer = PksHandle::open_embedded(&writer_path).unwrap();
        for round in 0..5 {
            for i in 0..10 {
                writer
                    .index_embedded_document(&make_doc(
                        "src_conc",
                        "/tmp/conc",
                        format!("/tmp/conc/doc_{i}.md"),
                        format!("Conc {i} R{round}"),
                        &format!("ConcBaseTok{i} ConcWriteR{round}"),
                    ))
                    .unwrap();
            }
            let _ = writer.maintain_embedded_storage().unwrap();
        }
    });

    writer_thread.join().unwrap();
    stop.store(true, Ordering::Relaxed);
    for h in handles {
        h.join().unwrap();
    }

    let core = PksHandle::open_embedded(&db_path).unwrap();
    assert!(core.check_embedded_integrity_report().unwrap().healthy);
    drop(core);
    let _ = fs::remove_dir_all(root);
}

#[test]
fn dl16_upgrade_and_rollback_preserves_data_and_cleans_shadow() {
    let root = std::env::temp_dir().join(format!("pks-dl16-upg-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let db_path = root.join("knowledge.db");
    let mut core = PksHandle::open_embedded(&db_path).unwrap();
    core.index_embedded_document(&make_doc(
        "src_u",
        "/tmp/u",
        "/tmp/u/doc.md".to_string(),
        "Upgrade Doc".to_string(),
        "GenOneToken",
    ))
    .unwrap();
    let gen1 = core.index_generation().unwrap();

    // Upgrade to gen2 via shadow DB
    let gen2 = gen1 + 1;
    let mut v2 = EmbeddedIndexVersion::current();
    v2.index_generation = gen2;
    let (mut shadow, shadow_path) = PksHandle::open_shadow_embedded(&db_path, &v2).unwrap();
    shadow
        .index_embedded_document(&make_doc(
            "src_u",
            "/tmp/u",
            "/tmp/u/doc.md".to_string(),
            "Upgrade Doc".to_string(),
            "GenTwoToken",
        ))
        .unwrap();
    drop(shadow);
    drop(core);

    let promoted = PksHandle::promote_shadow_database(&db_path, &shadow_path, 1).unwrap();
    let rollback_path = promoted.rollback_path.expect("rollback path");
    {
        let conn = Connection::open(&db_path).unwrap();
        let promoted_gen: i64 = conn.pragma_query_value(None, "user_version", |r| r.get(0)).unwrap();
        assert_eq!(promoted_gen, gen2);
        let gen2_count: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM chunks_fts WHERE chunks_fts MATCH 'GenTwoToken'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(gen2_count, 1);
    }

    // Rollback to gen1
    assert!(PksHandle::rollback_shadow_database(&db_path, &rollback_path).unwrap());
    let rolled_back = PksHandle::open_embedded(&db_path).unwrap();
    assert_eq!(rolled_back.index_generation().unwrap(), gen1);
    assert_eq!(
        rolled_back
            .search(&SearchRequest {
                contract_version: Some(1),
                query: "GenOneToken".to_string(),
                mode: Some("fts".to_string()),
                limit: Some(5),
                source: None,
                document_type: None,
                date_from: None,
                date_to: None,
                exclude_uri: None,
            })
            .unwrap()
            .results
            .len(),
        1
    );
    assert!(rolled_back.check_embedded_integrity_report().unwrap().healthy);
    assert!(!shadow_path.exists());

    drop(rolled_back);
    let _ = fs::remove_dir_all(root);
}
