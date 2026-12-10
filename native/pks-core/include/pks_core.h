#ifndef PKS_CORE_H
#define PKS_CORE_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PksHandle PksHandle;

/* Opens an existing PKS SQLite database read-only. Returns NULL on failure. */
PksHandle *pks_open(const char *database_path);

/* Opens or creates an embedded PKS SQLite database with schema migration enabled.
 * Leafspan owns filesystem permission/security scope; the core owns derived index state.
 */
PksHandle *pks_open_embedded(const char *database_path);

/* Quarantines a corrupt derived embedded DB and recreates a clean schema; idempotent. */
char *pks_recover_embedded_json(const char *database_path);

/* SearchRequest JSON in; versioned SearchResponse JSON out. Returned memory is
 * owned by PKS and must be released with pks_string_free. NULL means error.
 */
char *pks_search_json(PksHandle *handle, const char *request_json);

/* Upserts one explicitly authorized document into an embedded index. */
char *pks_index_document_json(PksHandle *handle, const char *request_json);

/* Marks documents not present in seenUris deleted after a successful source scan. */
char *pks_finalize_source_json(PksHandle *handle, const char *request_json);

/* Physically purges expired soft-deleted tombstones and orphaned sync_state rows. */
char *pks_purge_expired_index_data_json(PksHandle *handle, const char *request_json);

/* Physically removes an entire source scope (documents, chunks, FTS, sync_state, source). */
char *pks_purge_source_json(PksHandle *handle, const char *request_json);

/* Runs bounded WAL checkpoint and freelist/FTS compaction when thresholds are met. */
char *pks_maintain_storage_json(PksHandle *handle, const char *request_json);

/* Returns current index version descriptor, config fingerprint, and pending reindex count. */
char *pks_index_version_status_json(PksHandle *handle);

/* Runs non-destructive SQLite quick_check + FTS5 integrity-check and returns JSON status. */
char *pks_check_integrity_json(PksHandle *handle);

void pks_string_free(char *value);
void pks_close(PksHandle *handle);

#ifdef __cplusplus
}
#endif
#endif
