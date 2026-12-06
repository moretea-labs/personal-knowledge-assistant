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
