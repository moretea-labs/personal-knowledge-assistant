use pks_core::{
    EmbeddedDocumentRequest, FinalizeSourceRequest, PksHandle, SearchRequest,
};
use rusqlite::{Connection, OpenFlags};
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
    if rc == 0 {
        usage
    } else {
        Rusage::default()
    }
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

fn percentile(sorted: &[f64], p: usize) -> f64 {
    if sorted.is_empty() {
        return 0.0;
    }
    let rank = (sorted.len() * p).div_ceil(100).max(1).min(sorted.len());
    sorted[rank - 1]
}

fn file_len(path: &std::path::Path) -> u64 {
    std::fs::metadata(path).map(|m| m.len()).unwrap_or(0)
}

fn sidecar_len(db_path: &std::path::Path, suffix: &str) -> u64 {
    let mut os = db_path.as_os_str().to_os_string();
    os.push(suffix);
    std::fs::metadata(std::path::PathBuf::from(os))
        .map(|m| m.len())
        .unwrap_or(0)
}

struct DbCounts {
    documents: i64,
    chunks: i64,
    fts_rows: i64,
    pending_docs: i64,
}

fn query_db_counts(db_path: &std::path::Path) -> DbCounts {
    let conn = Connection::open_with_flags(db_path, OpenFlags::SQLITE_OPEN_READ_ONLY)
        .expect("open readonly for counts");
    let documents: i64 = conn
        .query_row("SELECT COUNT(*) FROM documents WHERE deleted_at IS NULL", [], |r| r.get(0))
        .unwrap_or(0);
    let chunks: i64 = conn
        .query_row("SELECT COUNT(*) FROM chunks", [], |r| r.get(0))
        .unwrap_or(0);
    let fts_rows: i64 = conn
        .query_row("SELECT COUNT(*) FROM chunks_fts", [], |r| r.get(0))
        .unwrap_or(0);
    let pending_docs: i64 = conn
        .query_row(
            "SELECT COUNT(*) FROM documents WHERE deleted_at IS NULL AND index_status != 'indexed'",
            [],
            |r| r.get(0),
        )
        .unwrap_or(0);
    DbCounts {
        documents,
        chunks,
        fts_rows,
        pending_docs,
    }
}

fn measure_search_mode(
    core: &PksHandle,
    mode: &str,
    source: &str,
    queries: &[&str],
    rounds: usize,
    assert_non_empty: bool,
) -> (f64, f64) {
    let mut latencies_ms = Vec::with_capacity(rounds * queries.len());
    for _ in 0..rounds {
        for q in queries {
            let t_q = Instant::now();
            let resp = core
                .search(&SearchRequest {
                    contract_version: Some(1),
                    query: (*q).to_string(),
                    mode: Some(mode.into()),
                    source: Some(source.into()),
                    limit: Some(20),
                    exclude_uri: None,
                    date_from: None,
                    date_to: None,
                    document_type: None,
                })
                .expect("search");
            let dt = t_q.elapsed().as_secs_f64() * 1_000.0;
            if assert_non_empty {
                assert!(!resp.results.is_empty(), "expected hits for {q} in mode {mode}");
            }
            latencies_ms.push(dt);
        }
    }
    latencies_ms.sort_by(f64::total_cmp);
    (percentile(&latencies_ms, 50), percentile(&latencies_ms, 95))
}

fn bench_scale(count: usize, json_mode: bool) {
    let root = std::env::temp_dir().join(format!("pks-bench-{count}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&root);
    let db_path = root.join("knowledge.db");
    let vault_dir = root.join("vault");
    let vault_root = vault_dir.display().to_string();
    let ru_start = sample_rusage();
    let mut core = PksHandle::open_embedded(&db_path).expect("open_embedded");

    let t_cold = Instant::now();
    let mut seen = Vec::with_capacity(count);
    for i in 0..count {
        let uri = vault_dir.join(format!("note_{i}.md")).display().to_string();
        let text = if i % 5 == 0 {
            format!(
                "# 知识笔记 {i}\n关于分布式索引与本地检索基准测试 第{i}篇 {}",
                "内容片段 ".repeat(20)
            )
        } else {
            format!(
                "# Note {i}\nLocal-first knowledge retrieval benchmark document {i} {}",
                "body text ".repeat(20)
            )
        };
        core.index_embedded_document(&EmbeddedDocumentRequest {
            contract_version: Some(1),
            source_id: "bench".into(),
            source_type: "local".into(),
            source_name: Some("Bench".into()),
            root_uri: Some(vault_root.clone()),
            uri: uri.clone(),
            title: format!("Note {i}"),
            text: Some(text),
            created_at: None,
            modified_at: None,
            document_type: Some("note".into()),
            tags: vec![],
            index_status: Some("indexed".into()),
        })
        .expect("index");
        seen.push(uri);
    }
    let fin = core
        .finalize_embedded_source(&FinalizeSourceRequest {
            contract_version: Some(1),
            source_id: "bench".into(),
            seen_uris: seen.clone(),
        })
        .expect("finalize");
    let cold_ms = t_cold.elapsed().as_secs_f64() * 1_000.0;

    let t_unchanged = Instant::now();
    for (i, uri) in seen.iter().enumerate() {
        let text = if i % 5 == 0 {
            format!(
                "# 知识笔记 {i}\n关于分布式索引与本地检索基准测试 第{i}篇 {}",
                "内容片段 ".repeat(20)
            )
        } else {
            format!(
                "# Note {i}\nLocal-first knowledge retrieval benchmark document {i} {}",
                "body text ".repeat(20)
            )
        };
        core.index_embedded_document(&EmbeddedDocumentRequest {
            contract_version: Some(1),
            source_id: "bench".into(),
            source_type: "local".into(),
            source_name: Some("Bench".into()),
            root_uri: Some(vault_root.clone()),
            uri: uri.clone(),
            title: format!("Note {i}"),
            text: Some(text),
            created_at: None,
            modified_at: None,
            document_type: Some("note".into()),
            tags: vec![],
            index_status: Some("indexed".into()),
        })
        .expect("re-index");
    }
    let unchanged_ms = t_unchanged.elapsed().as_secs_f64() * 1_000.0;
    drop(core);

    let queries = [
        "benchmark document",
        "knowledge retrieval",
        "分布式索引",
        "本地检索",
        "Local-first",
    ];

    let cold_core = PksHandle::open_embedded(&db_path).expect("reopen cold");
    let (cold_auto_p50, cold_auto_p95) =
        measure_search_mode(&cold_core, "auto", "bench", &queries, 1, true);
    let (cold_fts_p50, cold_fts_p95) =
        measure_search_mode(&cold_core, "fts", "bench", &queries, 1, true);
    let (cold_sem_p50, cold_sem_p95) =
        measure_search_mode(&cold_core, "semantic", "bench", &queries, 1, false);

    let _ = measure_search_mode(&cold_core, "auto", "bench", &queries, 2, false);
    let (warm_auto_p50, warm_auto_p95) =
        measure_search_mode(&cold_core, "auto", "bench", &queries, 8, true);
    let (warm_fts_p50, warm_fts_p95) =
        measure_search_mode(&cold_core, "fts", "bench", &queries, 8, true);
    let (warm_sem_p50, warm_sem_p95) =
        measure_search_mode(&cold_core, "semantic", "bench", &queries, 8, false);

    let counts = query_db_counts(&db_path);
    let db_bytes = file_len(&db_path);
    let wal_bytes = sidecar_len(&db_path, "-wal");
    let shm_bytes = sidecar_len(&db_path, "-shm");
    let maint = fin.maintenance.expect("maintenance");
    let ru_end = sample_rusage();
    let cpu_user_ms = timeval_ms(ru_end.ru_utime) - timeval_ms(ru_start.ru_utime);
    let cpu_sys_ms = timeval_ms(ru_end.ru_stime) - timeval_ms(ru_start.ru_stime);
    let in_blocks = (ru_end.ru_inblock - ru_start.ru_inblock).max(0);
    let out_blocks = (ru_end.ru_oublock - ru_start.ru_oublock).max(0);
    let rss_bytes = peak_rss_bytes(&ru_end);

    if json_mode {
        println!(
            "{{\"kind\":\"scale\",\"documents\":{},\"chunks\":{},\"fts_rows\":{},\"cold_index_ms\":{cold_ms:.2},\"unchanged_reindex_ms\":{unchanged_ms:.2},\"cold_auto_p50_ms\":{cold_auto_p50:.2},\"cold_auto_p95_ms\":{cold_auto_p95:.2},\"cold_fts_p50_ms\":{cold_fts_p50:.2},\"cold_fts_p95_ms\":{cold_fts_p95:.2},\"cold_semantic_p50_ms\":{cold_sem_p50:.2},\"cold_semantic_p95_ms\":{cold_sem_p95:.2},\"warm_auto_p50_ms\":{warm_auto_p50:.2},\"warm_auto_p95_ms\":{warm_auto_p95:.2},\"warm_fts_p50_ms\":{warm_fts_p50:.2},\"warm_fts_p95_ms\":{warm_fts_p95:.2},\"warm_semantic_p50_ms\":{warm_sem_p50:.2},\"warm_semantic_p95_ms\":{warm_sem_p95:.2},\"db_bytes\":{db_bytes},\"wal_bytes\":{wal_bytes},\"shm_bytes\":{shm_bytes},\"wal_bytes_before_maint\":{},\"wal_bytes_after_maint\":{},\"page_count\":{},\"freelist_count\":{},\"checkpoint\":\"{}\",\"peak_rss_bytes\":{rss_bytes},\"cpu_user_ms\":{cpu_user_ms:.2},\"cpu_sys_ms\":{cpu_sys_ms:.2},\"io_in_blocks\":{in_blocks},\"io_out_blocks\":{out_blocks},\"pending_tasks\":{}}}",
            counts.documents,
            counts.chunks,
            counts.fts_rows,
            maint.wal_bytes_before,
            maint.wal_bytes_after,
            maint.page_count,
            maint.freelist_count,
            maint.checkpoint,
            counts.pending_docs
        );
    } else {
        println!(
            "SCALE={} chunks={} fts={} cold_index_ms={cold_ms:.1} unchanged_ms={unchanged_ms:.1}              cold_auto_p50={cold_auto_p50:.2} cold_auto_p95={cold_auto_p95:.2}              warm_auto_p50={warm_auto_p50:.2} warm_auto_p95={warm_auto_p95:.2}              warm_fts_p50={warm_fts_p50:.2} warm_sem_p50={warm_sem_p50:.2}              db_bytes={db_bytes} wal_bytes={wal_bytes} page_count={} freelist_count={} checkpoint={}              peak_rss_bytes={rss_bytes} cpu_user_ms={cpu_user_ms:.1} cpu_sys_ms={cpu_sys_ms:.1}              io_in={in_blocks} io_out={out_blocks}",
            counts.documents,
            counts.chunks,
            counts.fts_rows,
            maint.page_count,
            maint.freelist_count,
            maint.checkpoint
        );
    }

    drop(cold_core);
    let _ = std::fs::remove_dir_all(root);
}

fn bench_specialized(json_mode: bool) {
    let root = std::env::temp_dir().join(format!("pks-bench-spec-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&root);
    let db_path = root.join("knowledge.db");
    let vault_dir = root.join("vault");
    let vault_root = vault_dir.display().to_string();
    let ru_start = sample_rusage();
    let mut core = PksHandle::open_embedded(&db_path).expect("open_embedded");

    let long_uri = vault_dir.join("long_spec.md").display().to_string();
    let mut long_text = String::with_capacity(520_000);
    for section in 0..400 {
        long_text.push_str(&format!(
            "## Section {section}\n长文档检索与分段测试：分布式知识索引引擎第 {section} 节性能基准与延迟分析。\n{}\n",
            "Detailed technical specification paragraph for long document chunking and retrieval. ".repeat(12)
        ));
    }
    let t_long = Instant::now();
    core.index_embedded_document(&EmbeddedDocumentRequest {
        contract_version: Some(1),
        source_id: "spec".into(),
        source_type: "local".into(),
        source_name: Some("Spec".into()),
        root_uri: Some(vault_root.clone()),
        uri: long_uri.clone(),
        title: "Long Technical Spec".into(),
        text: Some(long_text),
        created_at: None,
        modified_at: None,
        document_type: Some("note".into()),
        tags: vec!["long-doc".into()],
        index_status: Some("indexed".into()),
    })
    .expect("index long_doc");
    let long_index_ms = t_long.elapsed().as_secs_f64() * 1_000.0;

    let pdf_uri = vault_dir.join("large_manual.pdf").display().to_string();
    let mut pdf_text = String::with_capacity(340_000);
    for page in 1..=200 {
        pdf_text.push_str(&format!(
            "[Page {page}]\nLarge PDF handbook section {page}: 局部缓存治理与跨页检索索引规范。\n{}\n",
            "PDF extracted body text covering storage layout, WAL checkpoints, and FTS5 ranking. ".repeat(14)
        ));
    }
    let t_pdf = Instant::now();
    core.index_embedded_document(&EmbeddedDocumentRequest {
        contract_version: Some(1),
        source_id: "spec".into(),
        source_type: "local".into(),
        source_name: Some("Spec".into()),
        root_uri: Some(vault_root.clone()),
        uri: pdf_uri.clone(),
        title: "Large Architecture Manual PDF".into(),
        text: Some(pdf_text),
        created_at: None,
        modified_at: None,
        document_type: Some("pdf".into()),
        tags: vec!["pdf".into()],
        index_status: Some("indexed".into()),
    })
    .expect("index large_pdf");
    let pdf_index_ms = t_pdf.elapsed().as_secs_f64() * 1_000.0;

    let map_uri = vault_dir.join("architecture_map.leafmap").display().to_string();
    let mut map_text = String::with_capacity(180_000);
    for node in 0..2_000 {
        map_text.push_str(&format!(
            "- Node {node}: 导图节点 {node} -> 知识图谱与双链索引子系统模块 {}\n",
            "branch detail ".repeat(4)
        ));
    }
    let t_map = Instant::now();
    core.index_embedded_document(&EmbeddedDocumentRequest {
        contract_version: Some(1),
        source_id: "spec".into(),
        source_type: "local".into(),
        source_name: Some("Spec".into()),
        root_uri: Some(vault_root.clone()),
        uri: map_uri.clone(),
        title: "Large Mind Map 2000 Nodes".into(),
        text: Some(map_text),
        created_at: None,
        modified_at: None,
        document_type: Some("mindmap".into()),
        tags: vec!["mindmap".into()],
        index_status: Some("indexed".into()),
    })
    .expect("index large_mindmap");
    let map_index_ms = t_map.elapsed().as_secs_f64() * 1_000.0;

    let fin = core
        .finalize_embedded_source(&FinalizeSourceRequest {
            contract_version: Some(1),
            source_id: "spec".into(),
            seen_uris: vec![long_uri, pdf_uri, map_uri],
        })
        .expect("finalize spec");
    drop(core);

    let spec_queries = [
        "长文档检索",
        "Large PDF handbook",
        "导图节点 1500",
        "WAL checkpoints",
    ];
    let cold_core = PksHandle::open_embedded(&db_path).expect("reopen spec");
    let (cold_p50, cold_p95) =
        measure_search_mode(&cold_core, "auto", "spec", &spec_queries, 1, true);
    let _ = measure_search_mode(&cold_core, "auto", "spec", &spec_queries, 2, false);
    let (warm_p50, warm_p95) =
        measure_search_mode(&cold_core, "auto", "spec", &spec_queries, 8, true);

    let counts = query_db_counts(&db_path);
    let db_bytes = file_len(&db_path);
    let wal_bytes = sidecar_len(&db_path, "-wal");
    let maint = fin.maintenance.expect("maintenance");
    let ru_end = sample_rusage();
    let cpu_user_ms = timeval_ms(ru_end.ru_utime) - timeval_ms(ru_start.ru_utime);
    let cpu_sys_ms = timeval_ms(ru_end.ru_stime) - timeval_ms(ru_start.ru_stime);
    let rss_bytes = peak_rss_bytes(&ru_end);

    if json_mode {
        println!(
            "{{\"kind\":\"specialized\",\"documents\":{},\"chunks\":{},\"long_doc_index_ms\":{long_index_ms:.2},\"large_pdf_index_ms\":{pdf_index_ms:.2},\"large_mindmap_index_ms\":{map_index_ms:.2},\"cold_auto_p50_ms\":{cold_p50:.2},\"cold_auto_p95_ms\":{cold_p95:.2},\"warm_auto_p50_ms\":{warm_p50:.2},\"warm_auto_p95_ms\":{warm_p95:.2},\"db_bytes\":{db_bytes},\"wal_bytes\":{wal_bytes},\"wal_bytes_after_maint\":{},\"peak_rss_bytes\":{rss_bytes},\"cpu_user_ms\":{cpu_user_ms:.2},\"cpu_sys_ms\":{cpu_sys_ms:.2}}}",
            counts.documents,
            counts.chunks,
            maint.wal_bytes_after
        );
    } else {
        println!(
            "SPECIALIZED docs={} chunks={} long_doc_index_ms={long_index_ms:.1}              large_pdf_index_ms={pdf_index_ms:.1} large_mindmap_index_ms={map_index_ms:.1}              cold_p50={cold_p50:.2} cold_p95={cold_p95:.2} warm_p50={warm_p50:.2} warm_p95={warm_p95:.2}              db_bytes={db_bytes} wal_bytes={wal_bytes} peak_rss_bytes={rss_bytes}              cpu_user_ms={cpu_user_ms:.1} cpu_sys_ms={cpu_sys_ms:.1}",
            counts.documents,
            counts.chunks
        );
    }

    drop(cold_core);
    let _ = std::fs::remove_dir_all(root);
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let json_mode = args.iter().any(|a| a == "--json");
    let run_all = args.iter().any(|a| a == "--all");
    let run_specialized = run_all || args.iter().any(|a| a == "--specialized");

    let mut scales: Vec<usize> = Vec::new();
    let mut i = 0;
    while i < args.len() {
        if args[i] == "--scales" && i + 1 < args.len() {
            for part in args[i + 1].split(',') {
                if let Ok(n) = part.trim().parse::<usize>() {
                    scales.push(n);
                }
            }
            i += 2;
            continue;
        }
        i += 1;
    }

    if scales.is_empty() {
        if run_all {
            scales = vec![1_000, 10_000, 50_000, 100_000];
        } else {
            scales = vec![1_000, 10_000];
        }
    }

    for count in scales {
        bench_scale(count, json_mode);
    }
    if run_specialized {
        bench_specialized(json_mode);
    }
}
