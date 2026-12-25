# Reconciliation utility

**Status:** Incomplete, statically reviewed SQL implementation; not compiled or run in Databricks.

The goal is a catalog-agnostic, evidence-focused two-dataset reconciliation utility for Databricks SQL/Unity Catalog. It is intended to validate equivalence between legacy and replacement data pipelines, including insurance policy/claims/premium processing.

## Files
- `sql/01_bootstrap.sql`: stable Delta result tables, housekeeping audit and summary views.
- `sql/02_reconcile.sql`: `SUMMARY`, `ROW_DIFF`, `COLUMN_PROFILE`, `KEYED_DIFF`, `VALUE_PROFILE`, `SLICE_PROFILE` and `ALL` modes, schema validation, run/phase lifecycle, sequential session-scoped input snapshots, and complete directional mismatch persistence.
- `sql/03_get_reconciliation_run.sql`: bounded evidence retrieval and a separately scheduled retention procedure.
- `tests/04_tests.sql`: disposable-schema assertions for duplicate multiplicity, NULLs, exact and empty matches, schema details, diagnostic modes, invalid modes and malformed identifiers.

`ALL` runs row and column diagnostics, and also runs keyed/value and slice diagnostics when corresponding keys or slice expressions are supplied. Keyed diagnostics accept simple scalar key columns, report duplicates, avoid pairing ambiguous keys, and can optionally persist cell differences. Value transitions are profiled only for uniquely paired keys. Column and value profiles support scalar boolean, numeric, string, date and timestamp types; other types are marked unsupported. Slice expressions are restricted to column names or `DATE(column_name)` and each expression's cardinality is limited by `max_display_rows`. Input identifiers are restricted to simple unquoted three-part names; custom ordering also fails closed. Hashes are diagnostic and do not replace `EXCEPT ALL`; deterministic canonical hashing is not implemented. Temporary-table support is required, and compatibility must be verified on the target SQL Warehouse/Runtime before use.

## Read before coding
- `docs/v1-requirements.md`: functional specification.
- `docs/architecture.md`: component design.
- `docs/implementation-status.md`: honest implementation gaps and risks.
