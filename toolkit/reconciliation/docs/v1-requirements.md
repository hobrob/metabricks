# Lakehouse Data Reconciliation Utility: V1 requirements

**Source:** User-supplied ten photographs of the original design document, titled *Lakehouse Data Reconciliation Utility: V1 Requirements, Result Contract and Bootstrap DDL*, dated 4 December 2026. This is a **structured reconstruction of requirements**, not a character-for-character OCR transcription. The photos included original bootstrap DDL and illustrative procedure calls; refer back to them if exact field types or syntax are disputed.

## Purpose and principles
A configurable two-dataset reconciliation tool for Databricks Lakehouse. Exact bidirectional/multiset `EXCEPT ALL` is authoritative. No implicit tolerances or source-specific normalisation. Inputs can be arbitrary catalog.schema.relation names; caller-created aligned views handle source-specific transformations. Keys optional. Store selective durable evidence in stable Delta tables keyed by UUID `run_id`. Short-circuit expensive diagnostics on exact match. Record failures and phase timings.

## Primary procedure: `sp_reconcile_datasets`
- Fully qualified input identifiers for cross-schema/catalog comparison.
- Explicit options: key columns, slice expressions, order-by specification, diagnostic mode, display row limit, top-N value transitions, hashing and retention.
- Validate identifiers, metadata and ordinal schema: column count, position, name, data type and nullability. Persist `SCHEMA_MISMATCH` details before data comparison.
- Record `RUNNING` then one terminal status: `MATCH`, `DATA_MISMATCH`, `SCHEMA_MISMATCH`, `ERROR`.
- Counts: T1, T2, signed difference, T1-minus-T2 and T2-minus-T1 occurrence counts, directional percentages.
- On exact match, skip optional expensive diagnostic phases.
- Persist per-phase elapsed times, status, rows read/written and bounded error/SQLSTATE where possible.

## Diagnostic modes
`SUMMARY`, `ROW_DIFF`, `COLUMN_PROFILE`, `KEYED_DIFF`, `VALUE_PROFILE`, `SLICE_PROFILE`, `ALL`; enforce prerequisites.

## Row-level evidence
- Persist every unmatched occurrence, not just distinct rows; label `T1_ONLY` / `T2_ONLY`.
- Capture original row as `VARIANT` with schema-independent metadata, ordinal and optional row hash.
- Configurable bounded interactive display, independent of complete persisted evidence.
- Ordering may use column names, ordinal positions or all columns.

## Column-level evidence
- Per aligned column: directional difference occurrence counts, null counts, exact or documented approximate distinct counts, difference percentages.
- Numeric min/max/sum/average where suitable; rank columns by mismatch volume.

## Keyed, cell and value diagnostics
- Classify keyed mismatches as `T1_ONLY`, `T2_ONLY`, `VALUE_MISMATCH` (no persisted MATCH rows).
- Canonical row hashes help identify changed keyed records, but do not replace `EXCEPT ALL`.
- Optional FULL-detail mismatching cells with column name, both values and difference type `VALUE`, `T1_NULL`, `T2_NULL`.
- Top-N T1-to-T2 value transition profiles, including whitespace, casing, rounding, timestamp-precision issues.
- Persist duplicate keys with occurrence counts; decide deterministic pairing vs stop-at-duplicates before implementation.

## Slice diagnostics
- Caller-selected expressions, e.g. `SourceSystemId`, `EventType`, `BranchPrefix`, `DATE(StartTimestamp)`.
- Per slice: T1/T2 counts, signed difference, directional evidence counts, status.
- Guard against excessive high-cardinality or combinatorial slice output.

## Persistence and housekeeping
Stable tables: `recon_run`, `recon_schema_difference`, `recon_row_difference`, `recon_column_profile`, `recon_key_difference`, `recon_cell_difference`, `recon_value_profile`, `recon_slice_profile`, `recon_duplicate_key`, `recon_execution_phase`. Delta, clustered by `run_id`. Keep mismatch evidence selectively; ephemeral working sets should be cleaned up. Default detail retention **30 days**, summary/compact profile retention **395 days**. Separate scheduled housekeeping chosen. Access to sensitive raw payloads restricted.

## Summary procedure: `sp_get_reconciliation_run`
Given one `run_id`, return a coherent summary plus bounded row/key/cell samples, phase telemetry, schema issues, profiles and duplicate keys. Allow `VARIANT` payload and optional JSON. Distinguish no evidence generated from evidence expired. Handle sparse MATCH results gracefully.

## Decisions originally left open; defaults chosen for Metabricks
- SHA-256 with explicit deterministic canonicalisation (not yet implemented).
- Duplicate keys: record duplicates; do not pair ambiguously.
- Distinct counts: exact by default.
- Retention: 30/395 days, subject to employer approval.
- Housekeeping: separate scheduled job.
- Security: least-privilege Unity Catalog grants.
- Errors: bounded/sanitised messages.
- Deployment catalog/schema: configurable.

## Recommended incremental implementation order
Schema validation and run lifecycle -> exact `EXCEPT ALL` and persistence -> column profiles -> keyed/duplicate/cell diagnostics -> value/slice profiles -> summary contract -> housekeeping, error and performance hardening. Test matched, mismatched, duplicate-key and failure fixtures at each stage.
