# Reconciliation implementation status

## Current status

The SQL has received static changes and documentation review only. It has **not** been compiled or executed in a Databricks workspace and is not production-ready or V1-complete.

Implemented in the current SQL:
- Bootstrap tables for control, evidence, phase and housekeeping records, plus summary/latest-run views.
- A UUID run lifecycle with error propagation, ordinal schema-difference rows, and phase status/timing records.
- Sequential session-scoped source snapshots, bidirectional multiset `EXCEPT ALL`, counts, and complete directional `VARIANT` row evidence for `ROW_DIFF`.
- `SUMMARY`, `ROW_DIFF`, `COLUMN_PROFILE`, `KEYED_DIFF`, `VALUE_PROFILE`, `SLICE_PROFILE` and `ALL` modes; `ALL` always runs row/column diagnostics and conditionally runs keyed/value and slice diagnostics when keys or slice expressions are supplied. Unsupported diagnostic modes and custom ordering fail closed.
- Bounded evidence retrieval with row/key/cell samples and structured schema/profile/phase evidence result fields.
- A separately invoked, idempotent retention procedure that skips active runs and logs statement-level progress.
- Assertion-based SQL fixtures for duplicates, NULLs, exact matches, empty inputs, schema details, invalid modes and malformed identifiers.

## Known gaps and limitations

- Keyed diagnostics currently handle simple scalar key columns, persist duplicate counts, leave ambiguous keys unpaired, and optionally emit cell strings. `VALUE_PROFILE` considers only uniquely paired keys and profiles scalar column transitions; columns of unsupported types are listed in phase metadata. Column profiles cover scalar boolean, numeric, string, date and timestamp values; other types are marked unsupported. Numeric aggregates are cast to `DECIMAL(38,10)`, so scale/overflow semantics still require validation on representative types. Slice expressions accept only a simple column name or `DATE(column_name)` and use `max_display_rows` as a cardinality guard; no combinatorial slices are generated.
- Inputs must be simple unquoted three-part identifiers. Valid quoted identifiers, embedded dots and arbitrary names are unsupported. Metadata invisibility is reported as a missing/inaccessible input, not distinguished between those causes.
- Custom row ordering is rejected. Row, key and slice hashes serialise with `to_json` and are not canonical for arbitrary types; hashes are diagnostic only and never determine equality. The requirements' chosen deterministic canonical SHA-256 implementation remains incomplete.
- The two input snapshots are captured sequentially, not as one atomic cross-input point-in-time image. Nondeterministic views and source mutations during capture can still make the comparison misleading.
- Temporary-table availability differs by compute target. The implementation requires a SQL Warehouse that supports temporary tables; DBR 17.0 compatibility is unverified.
- Failure handling records and resignal errors when the control tables are available, but the run header and cross-table evidence writes are not atomic. Failed cleanup is surfaced in the run error message; temporary data remains until the session ends if cleanup fails.
- Retention statements are not a schedule. Deployments must separately schedule the procedure, review grants, validate concurrent invocations, and monitor partial cleanup runs.
- Retrieval exposes bounded samples from every implemented evidence family and retains VARIANT payloads independently of optional JSON. Evidence-state and result-shape behavior still require runtime validation, especially for expired or partially written evidence.
- No automated validation currently covers concurrency, runtime failures, privileges, large-volume performance, schema migrations, or a complete retry/recovery workflow. Bootstrap `IF NOT EXISTS` does not upgrade previously created tables.
- SQL Warehouse/Runtime support for the stored procedures, temporary tables, dynamic metadata, set-operation source types, `STRUCT(*)`, VARIANT conversion, clustering and result shapes remains unverified. Exclude unsupported complex types explicitly after target testing; do not infer arbitrary-type support from static code.

## Minimum verification before use

Deploy in a disposable catalog/schema on the intended SQL Warehouse/Runtime, compile all procedures, and run `tests/04_tests.sql` sequentially. Then test inaccessible/missing inputs, malformed names, failure between directional evidence writes, cleanup retries, concurrent runs and source mutation during capture. Record actual versions, grants, and unsupported types. Do not claim production approval from static checks.
