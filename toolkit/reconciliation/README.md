# Reconciliation utility

**Status:** Incomplete, statically reviewed SQL implementation; not compiled or run in Databricks.

The goal is a catalog-agnostic, evidence-focused two-dataset reconciliation utility for Databricks SQL/Unity Catalog, intended to validate equivalence between two tables or views.

## Files
- `sql/01_bootstrap.sql`: stable Delta result tables, housekeeping audit and summary views.
- `sql/02_reconcile.sql`: `SUMMARY`, `ROW_DIFF`, `COLUMN_PROFILE`, `KEYED_DIFF`, `VALUE_PROFILE`, `SLICE_PROFILE` and `ALL` modes, schema validation, run/phase lifecycle, sequential session-scoped input snapshots, and complete directional mismatch persistence.
- `sql/03_get_reconciliation_run.sql`: bounded evidence retrieval and a separately scheduled retention procedure.
- `tests/04_tests.sql`: disposable-schema assertions for duplicate multiplicity, NULLs, exact and empty matches, schema details, diagnostic modes, invalid modes and malformed identifiers.
- `sample/`: synthetic crypto balance CSVs and loading guidance for mismatch, slice and duplicate-key demonstrations.

`ALL` runs row and column diagnostics, and also runs keyed/value and slice diagnostics when corresponding keys or slice expressions are supplied. Keyed diagnostics accept simple scalar key columns, report duplicates, avoid pairing ambiguous keys, and can optionally persist cell differences. Value transitions are profiled only for uniquely paired keys. Column and value profiles support scalar boolean, numeric, string, date and timestamp types; other types are marked unsupported. Slice expressions are restricted to column names or `DATE(column_name)` and each expression's cardinality is limited by `max_display_rows`. Input identifiers are restricted to simple unquoted three-part names; custom ordering also fails closed. Hashes are diagnostic and do not replace `EXCEPT ALL`; deterministic canonical hashing is not implemented. Temporary-table support is required, and compatibility must be verified on the target SQL Warehouse/Runtime before use.

## Quick start

All modes use bidirectional `EXCEPT ALL` for equality and skip optional diagnostics on an exact match.

**These examples are untested on Databricks.** Deploy the SQL scripts in order to a disposable schema and select that catalog and schema before calling the procedures. Replace the example table names and columns; input names must currently be simple, unquoted `catalog.schema.table` identifiers.

Declare the output variable once in the same SQL session:

```sql
DECLARE OR REPLACE VARIABLE run_id STRING;
```

### `SUMMARY`

Counts rows and directional differences without detailed mismatch evidence.

```sql
CALL sp_reconcile_datasets(
  t1_relation => 'my_catalog.my_schema.source_table',
  t2_relation => 'my_catalog.my_schema.target_table',
  result_run_id => run_id,
  diagnostic_mode => 'SUMMARY'
);
```

### `ROW_DIFF`

Persists every unmatched row occurrence in both directions. This is the default mode.

```sql
CALL sp_reconcile_datasets(
  t1_relation => 'my_catalog.my_schema.source_table',
  t2_relation => 'my_catalog.my_schema.target_table',
  result_run_id => run_id,
  diagnostic_mode => 'ROW_DIFF'
);
```

### `COLUMN_PROFILE`

Profiles differences, nulls, distinct values and applicable aggregates per column.

```sql
CALL sp_reconcile_datasets(
  t1_relation => 'my_catalog.my_schema.source_table',
  t2_relation => 'my_catalog.my_schema.target_table',
  result_run_id => run_id,
  diagnostic_mode => 'COLUMN_PROFILE'
);
```

### `KEYED_DIFF`

Classifies differences by key. Duplicate keys are reported but not paired. Optional cell detail shows changed values.

```sql
CALL sp_reconcile_datasets(
  t1_relation => 'my_catalog.my_schema.source_table',
  t2_relation => 'my_catalog.my_schema.target_table',
  result_run_id => run_id,
  diagnostic_mode => 'KEYED_DIFF',
  key_columns => array('id'),
  include_cell_differences => true
);
```

### `VALUE_PROFILE`

Reports the most frequent value transitions for uniquely paired keys.

```sql
CALL sp_reconcile_datasets(
  t1_relation => 'my_catalog.my_schema.source_table',
  t2_relation => 'my_catalog.my_schema.target_table',
  result_run_id => run_id,
  diagnostic_mode => 'VALUE_PROFILE',
  key_columns => array('id'),
  top_n_values => 20
);
```

### `SLICE_PROFILE`

Reports counts and differences by selected slice. Expressions currently support a column name or `DATE(column_name)`.

```sql
CALL sp_reconcile_datasets(
  t1_relation => 'my_catalog.my_schema.source_table',
  t2_relation => 'my_catalog.my_schema.target_table',
  result_run_id => run_id,
  diagnostic_mode => 'SLICE_PROFILE',
  slice_expressions => array('DATE(event_ts)')
);
```

### `ALL`

Runs row and column diagnostics; also runs keyed/value and slice diagnostics when their inputs are supplied.

```sql
CALL sp_reconcile_datasets(
  t1_relation => 'my_catalog.my_schema.source_table',
  t2_relation => 'my_catalog.my_schema.target_table',
  result_run_id => run_id,
  diagnostic_mode => 'ALL',
  key_columns => array('id'),
  slice_expressions => array('DATE(event_ts)'),
  include_cell_differences => true
);
```

After any call, retrieve that run's results with:

```sql
CALL sp_get_reconciliation_run(requested_run_id => run_id);
```

Each subsequent call overwrites `run_id`, so retrieve or save it before starting another run.

## Read before coding
- `docs/v1-requirements.md`: functional specification.
- `docs/architecture.md`: component design.
- `docs/implementation-status.md`: honest implementation gaps and risks.
