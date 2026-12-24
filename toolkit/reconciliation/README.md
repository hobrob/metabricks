# Reconciliation utility

**Status:** Incomplete, untested initial SQL implementation.

The goal is a catalog-agnostic, evidence-focused two-dataset reconciliation utility for Databricks SQL/Unity Catalog. It is intended to validate equivalence between legacy and replacement data pipelines, including insurance policy/claims/premium processing.

## Expected files
- `sql/01_bootstrap.sql`: stable Delta result tables and optional views.
- `sql/02_reconcile.sql`: primary reconciliation stored procedure.
- `sql/03_get_reconciliation_run.sql`: retrieval/summary procedure.
- `tests/04_tests.sql`: disposable-schema fixtures.

**These SQL files were generated in the previous Copilot conversation and are not bundled here.** Copy the latest corrected versions, not the initial drafts.

## Read before coding
- `docs/v1-requirements.md`: functional specification.
- `docs/architecture.md`: component design.
- `docs/implementation-status.md`: honest implementation gaps and risks.
