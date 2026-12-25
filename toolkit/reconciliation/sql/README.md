# Reconciliation SQL

The deployment scripts are maintained here:
- `01_bootstrap.sql` creates the stable evidence/control tables and summary views.
- `02_reconcile.sql` deploys the primary procedure. The implemented modes are `SUMMARY`, `ROW_DIFF`, `COLUMN_PROFILE`, `KEYED_DIFF`, `VALUE_PROFILE`, `SLICE_PROFILE` and `ALL`. `ALL` runs row/column diagnostics and optionally keyed/value and slice diagnostics when inputs are supplied.
- `03_get_reconciliation_run.sql` deploys retrieval and retention procedures.

Select a deployment catalog/schema before applying the scripts, in order. Run only in a disposable schema until these procedures compile and pass `../tests/04_tests.sql` on the target SQL Warehouse/Runtime. Bootstrap uses `IF NOT EXISTS`; it does not migrate incompatible pre-existing table schemas.
