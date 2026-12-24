# Reconciliation implementation status and handover warnings

## Baseline
A previous Copilot session generated four SQL files, then revised them after a user caught unsupported `SELECT ... INTO` syntax. The corrected files received a documentation-based review and static checks, **not a successful Databricks compilation or execution**. Do not treat them as production-ready or V1-complete.

## Claimed/attempted in the SQL baseline (verify at runtime)
- Bootstrap tables for ten evidence/control entities, plus summary/latest-run views.
- Primary stored procedure with UUID, schema gate, row counts, bidirectional `EXCEPT ALL`, optional SHA-256 row hash and `VARIANT` row evidence.
- Run statuses `RUNNING`, `MATCH`, `DATA_MISMATCH`, `SCHEMA_MISMATCH`, `ERROR`.
- Summary retrieval procedure with bounded row evidence.
- Basic test fixtures for mismatch, duplicate occurrence, match and schema mismatch.

## Major gaps against V1
- Full schema-difference rows (not just mismatch flag/count).
- Column profiles: directional differences, null/distinct/numeric stats and ranking.
- Keyed classification, duplicate-key evidence, safe pairing and cell differences.
- Value transition top-N profiles and slice diagnostics/cardinality limits.
- Detailed phase timings, row counts and per-phase error records.
- Fully implemented retention job, privacy policy, and summary of expired vs never-generated evidence.
- Comprehensive tests, concurrency, failure recovery and large-volume performance checks.
- Arbitrary quoted identifiers are not supported by the draft's restricted name validation.

## Known issues requiring special attention
1. Stored-procedure syntax/semantics and named/OUT arguments must be validated on the target SQL Warehouse or Runtime.
2. Dynamic SQL, information_schema metadata, parameter binding and `STRUCT(*)`/`VARIANT` expressions need live tests.
3. Current draft may repeatedly scan both sources and evidence. Profile before optimising.
4. JSON hashing is **not** guaranteed canonical across all types; do not use it to decide equality.
5. Run records and detail inserts are not guaranteed atomic across tables. Test partial failures.
6. Verify input schema ordering, complex-type comparability, zero-row cases, and NULL semantics.
7. Check whether result sets, limits, procedure defaults and table constraints work as expected.
8. Review SQL references to deployment schema: invoker security plus unqualified table names can depend on call-time session context.
9. Never silently claim `ALL` or advanced modes work until implemented and tested.
10. Verify no employer-owned code or sensitive internal naming is committed publicly.

## First GitHub Copilot task
Perform a **read-only audit** of all four SQL files against the original V1 contract and current Databricks documentation. Report confirmed errors, potential errors and unimplemented requirements separately. Then propose a minimal executable milestone and a test matrix. Do not change SQL before review.
