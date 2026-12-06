use pks_core::{
    EmbeddedDocumentRequest, FinalizeSourceRequest, PksHandle, SearchRequest,
};
use std::time::Instant;

fn bench_scale(count: usize) {
    let root = std::env::temp_dir().join(format!("pks-bench-{count}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&root);
    let db_path = root.join("knowledge.db");
    let vault_dir = root.join("vault");
    let vault_root = vault_dir.display().to_string();
    let mut core = PksHandle::open_embedded(&db_path).expect("open_embedded");

    let t_cold = Instant::now();
    let mut seen = Vec::with_capacity(count);
    for i in 0..count {
        let uri = vault_dir.join(format!("note_{i}.md")).display().to_string();
        let text = if i % 5 == 0 {
            format!("# 知识笔记 {i}\n关于分布式索引与本地检索基准测试 第{i}篇 {}", "内容片段 ".repeat(20))
        } else {
            format!("# Note {i}\nLocal-first knowledge retrieval benchmark document {i} {}", "body text ".repeat(20))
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
    let cold_ms = t_cold.elapsed().as_secs_f64() * 1000.0;

    let t_unchanged = Instant::now();
    for (i, uri) in seen.iter().enumerate() {
        let text = if i % 5 == 0 {
            format!("# 知识笔记 {i}\n关于分布式索引与本地检索基准测试 第{i}篇 {}", "内容片段 ".repeat(20))
        } else {
            format!("# Note {i}\nLocal-first knowledge retrieval benchmark document {i} {}", "body text ".repeat(20))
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
    let unchanged_ms = t_unchanged.elapsed().as_secs_f64() * 1000.0;

    let queries = [
        "benchmark document",
        "knowledge retrieval",
        "分布式索引",
        "本地检索",
        "Note 42",
    ];
    let mut latencies_ms = Vec::with_capacity(50);
    for round in 0..10 {
        for q in queries {
            let t_q = Instant::now();
            let resp = core
                .search(&SearchRequest {
                    contract_version: Some(1),
                    query: q.to_string(),
                    mode: Some("auto".into()),
                    source: Some("bench".into()),
                    limit: Some(20),
                    exclude_uri: None,
                    date_from: None,
                    date_to: None,
                    document_type: None,
                })
                .expect("search");
            let dt = t_q.elapsed().as_secs_f64() * 1000.0;
            if round > 0 {
                assert!(!resp.results.is_empty(), "expected hits for {q}");
            }
            latencies_ms.push(dt);
        }
    }
    latencies_ms.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let p50 = latencies_ms[latencies_ms.len() >> 1];
    let p95 = latencies_ms[(latencies_ms.len() * 95).div_euclid(100)];
    let db_bytes = std::fs::metadata(&db_path).map(|m| m.len()).unwrap_or(0);
    let maint = fin.maintenance.expect("maintenance");

    println!(
        "SCALE={count} cold_index_ms={cold_ms:.1} unchanged_ms={unchanged_ms:.1} search_p50_ms={p50:.2} search_p95_ms={p95:.2} db_bytes={db_bytes} wal_bytes_after={} page_count={} freelist_count={} checkpoint={}",
        maint.wal_bytes_after, maint.page_count, maint.freelist_count, maint.checkpoint
    );

    drop(core);
    let _ = std::fs::remove_dir_all(root);
}

fn main() {
    bench_scale(1_000);
    bench_scale(10_000);
}
