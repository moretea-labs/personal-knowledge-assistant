use pks_core::{
    EmbeddedDocumentRequest, EmbeddedIndexVersion, FinalizeSourceRequest, PksHandle,
    PurgeSourceRequest, SearchRequest,
};
use rusqlite::{Connection, OpenFlags};
use serde::Serialize;
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Instant;

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Timeval {
    tv_sec: i64,
    tv_usec: i64,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Rusage {
    ru_utime: Timeval,
    ru_stime: Timeval,
    ru_maxrss: i64,
    ru_ixrss: i64,
    ru_idrss: i64,
    ru_isrss: i64,
    ru_minflt: i64,
    ru_majflt: i64,
    ru_nswap: i64,
    ru_inblock: i64,
    ru_oublock: i64,
    ru_msgsnd: i64,
    ru_msgrcv: i64,
    ru_nsignals: i64,
    ru_nvcsw: i64,
    ru_nivcsw: i64,
}

unsafe extern "C" {
    fn getrusage(who: i32, usage: *mut Rusage) -> i32;
}

const RUSAGE_SELF: i32 = 0;

fn sample_rusage() -> Rusage {
    let mut usage = Rusage::default();
    let rc = unsafe { getrusage(RUSAGE_SELF, &mut usage as *mut Rusage) };
    if rc == 0 { usage } else { Rusage::default() }
}

fn timeval_ms(tv: Timeval) -> f64 {
    (tv.tv_sec as f64) * 1_000.0 + (tv.tv_usec as f64) / 1_000.0
}

fn peak_rss_bytes(usage: &Rusage) -> u64 {
    #[cfg(target_os = "macos")]
    {
        usage.ru_maxrss.max(0) as u64
    }
    #[cfg(not(target_os = "macos"))]
    {
        (usage.ru_maxrss.max(0) as u64).saturating_mul(1024)
    }
}

fn file_len(path: &Path) -> u64 {
    fs::metadata(path).map(|m| m.len()).unwrap_or(0)
}

fn sidecar_len(db_path: &Path, suffix: &str) -> u64 {
    let mut os = db_path.as_os_str().to_os_string();
    os.push(suffix);
    fs::metadata(PathBuf::from(os)).map(|m| m.len()).unwrap_or(0)
}

fn sha256_file(path: &Path) -> String {
    let bytes = fs::read(path).expect("read file for sha256");
    let mut hasher = Sha256::new();
    hasher.update(&bytes);
    hex::encode(hasher.finalize())
}

#[derive(Serialize)]
struct CheckpointMetrics {
    round: usize,
    restarted: bool,
    rebuilt: bool,
    source_readded: bool,
    elapsed_ms: f64,
    db_bytes: u64,
    fts_bytes: Option<u64>,
    wal_bytes: u64,
    shm_bytes: u64,
    page_count: i64,
    freelist_count: i64,
    active_docs: i64,
    active_chunks: i64,
    active_fts: i64,
    ghost_hits: usize,
    live_hits: usize,
    integrity_ok: bool,
    peak_rss_bytes: u64,
    cpu_user_ms: f64,
    cpu_sys_ms: f64,
}

#[derive(Serialize)]
struct SoakReport {
    corpus: usize,
    rounds: usize,
    source_files_verified: usize,
    annotation_files_verified: usize,
    all_checksums_invariant: bool,
    maintenance_idempotent: bool,
    post_purge_derived_rows: i64,
    db_growth_ratio_post_warmup: f64,
    rss_growth_ratio_post_warmup: f64,
    bounded_pass: bool,
    checkpoints: Vec<CheckpointMetrics>,
}

fn read_storage_stats(db_path: &Path) -> (i64, i64, i64, i64, i64, Option<u64>) {
    let conn = Connection::open_with_flags(db_path, OpenFlags::SQLITE_OPEN_READ_ONLY).unwrap();
    let page_count: i64 = conn.query_row("PRAGMA page_count", [], |r| r.get(0)).unwrap();
    let freelist_count: i64 = conn
        .query_row("PRAGMA freelist_count", [], |r| r.get(0))
        .unwrap();
    let active_docs: i64 = conn
        .query_row(
            "SELECT COUNT(*) FROM documents WHERE deleted_at IS NULL",
            [],
            |r| r.get(0),
        )
        .unwrap();
    let active_chunks: i64 = conn
        .query_row("SELECT COUNT(*) FROM chunks", [], |r| r.get(0))
        .unwrap();
    let active_fts: i64 = conn
        .query_row("SELECT COUNT(*) FROM chunks_fts", [], |r| r.get(0))
        .unwrap();
    let fts_bytes: Option<u64> = conn
        .query_row(
            "SELECT COALESCE(SUM(pgsize), 0) FROM dbstat WHERE name LIKE 'chunks_fts%'",
            [],
            |r| r.get::<_, i64>(0),
        )
        .ok()
        .map(|v| v.max(0) as u64);
    (
        page_count,
        freelist_count,
        active_docs,
        active_chunks,
        active_fts,
        fts_bytes,
    )
}

fn make_doc_req(
    source_id: &str,
    root_uri: &str,
    uri: String,
    title: String,
    token: &str,
    idx: usize,
) -> EmbeddedDocumentRequest {
    let body = format!(
        "# {title}\nToken: {token}\nDocIndex: {idx}\n{}",
        "synthetic knowledge body paragraph for churn soak verification. ".repeat(14)
    );
    EmbeddedDocumentRequest {
        contract_version: Some(1),
        source_id: source_id.to_string(),
        source_type: "local".to_string(),
        source_name: Some(source_id.to_string()),
        root_uri: Some(root_uri.to_string()),
        uri,
        title,
        text: Some(body),
        created_at: None,
        modified_at: None,
        document_type: Some("note".to_string()),
        tags: vec!["soak".to_string(), format!("bucket_{}", idx % 8)],
        index_status: Some("indexed".to_string()),
    }
}

fn search_count(core: &PksHandle, query: &str) -> usize {
    core.search(&SearchRequest {
        contract_version: Some(1),
        query: query.to_string(),
        mode: Some("fts".to_string()),
        limit: Some(20),
        source: None,
        document_type: None,
        date_from: None,
        date_to: None,
        exclude_uri: None,
    })
    .unwrap()
    .results
    .len()
}

fn main() {
    let mut rounds: usize = 15;
    let mut corpus: usize = 500;
    let mut json_output = false;

    let args: Vec<String> = std::env::args().collect();
    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--rounds" if i + 1 < args.len() => {
                rounds = args[i + 1].parse().expect("invalid --rounds");
                i += 2;
            }
            "--corpus" if i + 1 < args.len() => {
                corpus = args[i + 1].parse().expect("invalid --corpus");
                i += 2;
            }
            "--json" => {
                json_output = true;
                i += 1;
            }
            other => {
                eprintln!("Unknown argument: {other}");
                std::process::exit(2);
            }
        }
    }

    assert!(corpus >= 40, "corpus must be >= 40");
    let primary_count = (corpus * 4) / 5;
    let secondary_count = corpus - primary_count;

    let root = std::env::temp_dir().join(format!("pks-dl16-soak-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let vault_primary = root.join("vault_primary");
    let vault_secondary = root.join("vault_secondary");
    fs::create_dir_all(&vault_primary).unwrap();
    fs::create_dir_all(&vault_secondary).unwrap();

    // Create real synthetic source files and annotation sidecars whose SHA-256 must stay invariant.
    let mut expected_checksums: HashMap<PathBuf, String> = HashMap::new();
    let mut source_files_count = 0usize;
    let mut annotation_files_count = 0usize;
    for idx in 0..20 {
        let md_path = vault_primary.join(format!("canonical_note_{idx}.md"));
        fs::write(
            &md_path,
            format!("# Canonical Note {idx}\nImmutable user source content {idx}.\n"),
        )
        .unwrap();
        expected_checksums.insert(md_path.clone(), sha256_file(&md_path));
        source_files_count += 1;

        let ann_path = vault_primary.join(format!("canonical_note_{idx}.leafspan-annotations.json"));
        fs::write(
            &ann_path,
            format!("{{\"note\":{idx},\"highlights\":[{{\"page\":1,\"text\":\"anchor {idx}\"}}]}}\n"),
        )
        .unwrap();
        expected_checksums.insert(ann_path.clone(), sha256_file(&ann_path));
        annotation_files_count += 1;
    }

    let db_path = root.join("knowledge.db");
    let mut core = PksHandle::open_embedded(&db_path).unwrap();

    let primary_root_str = vault_primary.display().to_string();
    let secondary_root_str = vault_secondary.display().to_string();

    // Track current URI & live token for each primary doc.
    let mut primary_uris: Vec<String> = (0..primary_count)
        .map(|idx| format!("{primary_root_str}/p_{idx}.md"))
        .collect();
    let mut primary_tokens: Vec<String> = (0..primary_count)
        .map(|idx| format!("LiveInitP{idx}"))
        .collect();
    let mut retired_tokens: Vec<String> = Vec::new();

    // Initial cold population of both sources.
    for idx in 0..primary_count {
        core.index_embedded_document(&make_doc_req(
            "soak_primary",
            &primary_root_str,
            primary_uris[idx].clone(),
            format!("Primary {idx}"),
            &primary_tokens[idx],
            idx,
        ))
        .unwrap();
    }
    core.finalize_embedded_source(&FinalizeSourceRequest {
        contract_version: Some(1),
        source_id: "soak_primary".to_string(),
        seen_uris: primary_uris.clone(),
    })
    .unwrap();

    let secondary_uris: Vec<String> = (0..secondary_count)
        .map(|idx| format!("{secondary_root_str}/s_{idx}.md"))
        .collect();
    for idx in 0..secondary_count {
        core.index_embedded_document(&make_doc_req(
            "soak_secondary",
            &secondary_root_str,
            secondary_uris[idx].clone(),
            format!("Secondary {idx}"),
            &format!("LiveSec{idx}"),
            idx,
        ))
        .unwrap();
    }
    core.finalize_embedded_source(&FinalizeSourceRequest {
        contract_version: Some(1),
        source_id: "soak_secondary".to_string(),
        seen_uris: secondary_uris.clone(),
    })
    .unwrap();

    let mut checkpoints = Vec::with_capacity(rounds);
    let mut maintenance_idempotent = true;

    let edit_batch = (primary_count / 10).max(2);
    let rename_batch = (primary_count / 20).max(2);
    let delete_batch = (primary_count / 20).max(2);

    for round in 1..=rounds {
        let t0 = Instant::now();
        let cpu0 = sample_rusage();

        // 1. Edit subset of primary docs
        for offset in 0..edit_batch {
            let idx = (round * 7 + offset) % primary_count;
            retired_tokens.push(primary_tokens[idx].clone());
            primary_tokens[idx] = format!("LiveEditR{round}I{idx}");
            core.index_embedded_document(&make_doc_req(
                "soak_primary",
                &primary_root_str,
                primary_uris[idx].clone(),
                format!("Primary {idx} R{round}"),
                &primary_tokens[idx],
                idx,
            ))
            .unwrap();
        }

        // 2. Rename subset of primary docs & finalize old URIs
        for offset in 0..rename_batch {
            let idx = (primary_count / 2 + offset) % primary_count;
            retired_tokens.push(primary_tokens[idx].clone());
            primary_uris[idx] = format!("{primary_root_str}/p_{idx}_ren_r{round}.md");
            primary_tokens[idx] = format!("LiveRenR{round}I{idx}");
            core.index_embedded_document(&make_doc_req(
                "soak_primary",
                &primary_root_str,
                primary_uris[idx].clone(),
                format!("Primary {idx} RenR{round}"),
                &primary_tokens[idx],
                idx,
            ))
            .unwrap();
        }
        let fin_ren = core
            .finalize_embedded_source(&FinalizeSourceRequest {
                contract_version: Some(1),
                source_id: "soak_primary".to_string(),
                seen_uris: primary_uris.clone(),
            })
            .unwrap();
        assert_eq!(fin_ren.deleted, rename_batch);

        // 3. Delete subset via finalize (missing from seen_uris), purge tombstones, then re-add to keep fixed corpus
        let mut partial_seen = Vec::with_capacity(primary_count - delete_batch);
        let del_start = (round * 3) % (primary_count - delete_batch);
        let del_end = del_start + delete_batch;
        for (idx, uri) in primary_uris.iter().enumerate() {
            if idx < del_start || idx >= del_end {
                partial_seen.push(uri.clone());
            }
        }
        let fin_del = core
            .finalize_embedded_source(&FinalizeSourceRequest {
                contract_version: Some(1),
                source_id: "soak_primary".to_string(),
                seen_uris: partial_seen,
            })
            .unwrap();
        assert_eq!(fin_del.deleted, delete_batch);
        let _ = core.purge_expired_index_data(0).unwrap();

        for idx in del_start..del_end {
            retired_tokens.push(primary_tokens[idx].clone());
            primary_uris[idx] = format!("{primary_root_str}/p_{idx}_readd_r{round}.md");
            primary_tokens[idx] = format!("LiveReaddR{round}I{idx}");
            core.index_embedded_document(&make_doc_req(
                "soak_primary",
                &primary_root_str,
                primary_uris[idx].clone(),
                format!("Primary {idx} ReaddR{round}"),
                &primary_tokens[idx],
                idx,
            ))
            .unwrap();
        }
        core.finalize_embedded_source(&FinalizeSourceRequest {
            contract_version: Some(1),
            source_id: "soak_primary".to_string(),
            seen_uris: primary_uris.clone(),
        })
        .unwrap();

        // 4. Every 3 rounds: remove & re-add secondary source, verifying zero derived rows after removal
        let mut source_readded = false;
        if round % 3 == 0 {
            source_readded = true;
            let purged = core
                .purge_embedded_source(&PurgeSourceRequest {
                    contract_version: Some(1),
                    source_id: "soak_secondary".to_string(),
                })
                .unwrap();
            assert_eq!(purged.purged_documents, secondary_count);

            let conn = Connection::open_with_flags(&db_path, OpenFlags::SQLITE_OPEN_READ_ONLY).unwrap();
            let leftover_docs: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM documents WHERE source_id='soak_secondary'",
                    [],
                    |r| r.get(0),
                )
                .unwrap();
            let leftover_fts: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM chunks_fts WHERE chunks_fts MATCH 'LiveSec0'",
                    [],
                    |r| r.get(0),
                )
                .unwrap();
            assert_eq!(leftover_docs, 0);
            assert_eq!(leftover_fts, 0);

            for idx in 0..secondary_count {
                core.index_embedded_document(&make_doc_req(
                    "soak_secondary",
                    &secondary_root_str,
                    secondary_uris[idx].clone(),
                    format!("Secondary {idx}"),
                    &format!("LiveSec{idx}"),
                    idx,
                ))
                .unwrap();
            }
            core.finalize_embedded_source(&FinalizeSourceRequest {
                contract_version: Some(1),
                source_id: "soak_secondary".to_string(),
                seen_uris: secondary_uris.clone(),
            })
            .unwrap();
        }

        // 5. Every 5 rounds: shadow rebuild + promote + cleanup stale generations
        let mut rebuilt = false;
        if round % 5 == 0 {
            rebuilt = true;
            let target_gen = core.index_generation().unwrap() + 1;
            let mut next_ver = EmbeddedIndexVersion::current();
            next_ver.index_generation = target_gen;
            let (mut shadow, shadow_path) =
                PksHandle::open_shadow_embedded(&db_path, &next_ver).unwrap();
            for idx in 0..primary_count {
                shadow
                    .index_embedded_document(&make_doc_req(
                        "soak_primary",
                        &primary_root_str,
                        primary_uris[idx].clone(),
                        format!("Primary {idx}"),
                        &primary_tokens[idx],
                        idx,
                    ))
                    .unwrap();
            }
            shadow
                .finalize_embedded_source(&FinalizeSourceRequest {
                    contract_version: Some(1),
                    source_id: "soak_primary".to_string(),
                    seen_uris: primary_uris.clone(),
                })
                .unwrap();
            for idx in 0..secondary_count {
                shadow
                    .index_embedded_document(&make_doc_req(
                        "soak_secondary",
                        &secondary_root_str,
                        secondary_uris[idx].clone(),
                        format!("Secondary {idx}"),
                        &format!("LiveSec{idx}"),
                        idx,
                    ))
                    .unwrap();
            }
            shadow
                .finalize_embedded_source(&FinalizeSourceRequest {
                    contract_version: Some(1),
                    source_id: "soak_secondary".to_string(),
                    seen_uris: secondary_uris.clone(),
                })
                .unwrap();
            drop(shadow);
            drop(core);
            PksHandle::promote_shadow_database(&db_path, &shadow_path, 0).unwrap();
            core = PksHandle::open_embedded(&db_path).unwrap();
        }

        // 6. Every 2 rounds: simulated restart (close & reopen)
        let mut restarted = false;
        if round % 2 == 0 {
            restarted = true;
            drop(core);
            core = PksHandle::open_embedded(&db_path).unwrap();
        }

        // 7. Maintenance (with idempotency check every 4 rounds)
        let _ = core
            .maintain_embedded_storage_with_options(
                256 * 1024,
                64 * 1024,
                Some(2 * 1024 * 1024 * 1024),
            )
            .unwrap();
        if round % 4 == 0 {
            let m2 = core
                .maintain_embedded_storage_with_options(
                    256 * 1024,
                    64 * 1024,
                    Some(2 * 1024 * 1024 * 1024),
                )
                .unwrap();
            if m2.checkpoint != "below_threshold" || m2.compaction != "below_threshold" {
                maintenance_idempotent = false;
            }
        }

        // Check ghost hits (sample last 10 retired tokens + initial retired token)
        let mut ghost_hits = 0usize;
        for tok in retired_tokens.iter().rev().take(10) {
            ghost_hits += search_count(&core, tok);
        }
        let live_hits = search_count(&core, &primary_tokens[0]);

        let integrity_ok = core.check_embedded_integrity_report().unwrap().healthy;
        let (page_count, freelist_count, active_docs, active_chunks, active_fts, fts_bytes) =
            read_storage_stats(&db_path);
        let cpu1 = sample_rusage();

        checkpoints.push(CheckpointMetrics {
            round,
            restarted,
            rebuilt,
            source_readded,
            elapsed_ms: t0.elapsed().as_secs_f64() * 1_000.0,
            db_bytes: file_len(&db_path),
            fts_bytes,
            wal_bytes: sidecar_len(&db_path, "-wal"),
            shm_bytes: sidecar_len(&db_path, "-shm"),
            page_count,
            freelist_count,
            active_docs,
            active_chunks,
            active_fts,
            ghost_hits,
            live_hits,
            integrity_ok,
            peak_rss_bytes: peak_rss_bytes(&cpu1),
            cpu_user_ms: timeval_ms(cpu1.ru_utime) - timeval_ms(cpu0.ru_utime),
            cpu_sys_ms: timeval_ms(cpu1.ru_stime) - timeval_ms(cpu0.ru_stime),
        });
    }

    // Verify all source & annotation checksums remain untouched.
    let all_checksums_invariant = expected_checksums
        .iter()
        .all(|(p, expected)| sha256_file(p) == *expected);

    // Final purge of both sources to verify 0 derived rows remain.
    core.purge_embedded_source(&PurgeSourceRequest {
        contract_version: Some(1),
        source_id: "soak_primary".to_string(),
    })
    .unwrap();
    core.purge_embedded_source(&PurgeSourceRequest {
        contract_version: Some(1),
        source_id: "soak_secondary".to_string(),
    })
    .unwrap();
    let (_, _, post_docs, post_chunks, post_fts, _) = read_storage_stats(&db_path);
    let post_purge_derived_rows = post_docs + post_chunks + post_fts;

    let warmup_idx = if checkpoints.len() > 2 { 1 } else { 0 };
    let base_db = checkpoints[warmup_idx].db_bytes.max(1) as f64;
    let max_post_db = checkpoints[warmup_idx..]
        .iter()
        .map(|c| c.db_bytes)
        .max()
        .unwrap_or(0) as f64;
    let db_growth_ratio = max_post_db / base_db;

    let base_rss = checkpoints[warmup_idx].peak_rss_bytes.max(1) as f64;
    let max_post_rss = checkpoints[warmup_idx..]
        .iter()
        .map(|c| c.peak_rss_bytes)
        .max()
        .unwrap_or(0) as f64;
    let rss_growth_ratio = max_post_rss / base_rss;

    let all_checkpoints_exact = checkpoints.iter().all(|c| {
        c.active_docs == corpus as i64
            && c.active_chunks == corpus as i64
            && c.active_fts == corpus as i64
            && c.ghost_hits == 0
            && c.live_hits >= 1
            && c.integrity_ok
    });

    let bounded_pass = all_checkpoints_exact
        && all_checksums_invariant
        && maintenance_idempotent
        && post_purge_derived_rows == 0
        && db_growth_ratio <= 1.25
        && rss_growth_ratio <= 1.50;

    let report = SoakReport {
        corpus,
        rounds,
        source_files_verified: source_files_count,
        annotation_files_verified: annotation_files_count,
        all_checksums_invariant,
        maintenance_idempotent,
        post_purge_derived_rows,
        db_growth_ratio_post_warmup: (db_growth_ratio * 1000.0).round() / 1000.0,
        rss_growth_ratio_post_warmup: (rss_growth_ratio * 1000.0).round() / 1000.0,
        bounded_pass,
        checkpoints,
    };

    drop(core);
    let _ = fs::remove_dir_all(&root);

    if json_output {
        println!("{}", serde_json::to_string_pretty(&report).unwrap());
    } else {
        println!(
            "DL-16 Soak: corpus={} rounds={} bounded_pass={} db_growth={:.3}x rss_growth={:.3}x checksums_ok={} idempotent={} post_purge_rows={}",
            report.corpus,
            report.rounds,
            report.bounded_pass,
            report.db_growth_ratio_post_warmup,
            report.rss_growth_ratio_post_warmup,
            report.all_checksums_invariant,
            report.maintenance_idempotent,
            report.post_purge_derived_rows
        );
    }

    if !report.bounded_pass {
        std::process::exit(1);
    }
}
