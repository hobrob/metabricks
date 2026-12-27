# Reconciliation tests

`04_tests.sql` contains executable assertions for the implemented `SUMMARY`, `ROW_DIFF`, `COLUMN_PROFILE`, `KEYED_DIFF`, `VALUE_PROFILE`, `SLICE_PROFILE` and configured `ALL` modes. Run it sequentially in a disposable Unity Catalog schema after deploying the three SQL scripts. It creates and drops fixture tables; if an assertion fails, inspect the run/evidence rows and remove the fixtures manually.

These tests have not been run in Databricks. They do not cover concurrency, failure recovery, permissions, large-volume performance or unsupported complex types.
