# Metabricks

Reusable, modular engineering utilities for Databricks. Initial focus: proving equivalence of legacy and replacement pipelines through exact reconciliation. Intended future modules: data quality, ingestion, observability, ADF migration assessment, and recovery/replay.

## Project status
**Early implementation, not production-ready.** The reconciliation procedures and test script are included in the repository, but have not been compiled or executed in a Databricks workspace. The current SQL supports `SUMMARY`, `ROW_DIFF`, `COLUMN_PROFILE`, `KEYED_DIFF`, `VALUE_PROFILE`, `SLICE_PROFILE` and configured `ALL` diagnostics; see the implementation status for remaining gaps.

## Modules
- `toolkit/reconciliation/`: first active utility.
- `toolkit/data_quality/`: planned rule-based quality checks and quarantine.
- `toolkit/ingestion/`: planned metadata-driven pipeline templates.
- `toolkit/observability/`: planned audit and operational metrics.
- `toolkit/migration/`: planned ADF JSON assessment.
- `toolkit/recovery/`: planned safe backfill and replay.

## Getting started
1. Read `docs/architecture.md`, `toolkit/reconciliation/docs/v1-requirements.md` and `toolkit/reconciliation/docs/implementation-status.md`.
2. Review the SQL files and deploy only to a disposable Unity Catalog schema on a SQL Warehouse with stored-procedure and temporary-table support.
3. Run `toolkit/reconciliation/tests/04_tests.sql` sequentially in that disposable schema.
4. Do not deploy to production; record the actual warehouse/runtime and untested limitations.

## Security
Do not commit real insurance/customer data, production credentials, internal Nationwide materials, or employer-specific identifiers. Review rights to reuse any employer-developed code before publishing.
