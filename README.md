# Metabricks

Reusable, modular engineering utilities for Databricks. Initial focus: proving equivalence of legacy and replacement pipelines through exact reconciliation. Intended future modules: data quality, ingestion, observability, ADF migration assessment, and recovery/replay.

## Project status
**Design and handover stage, not production-ready.** The reconciliation SQL drafted in the earlier conversation has not been compiled or executed in a Databricks workspace. The four SQL files must be copied from the previous Copilot downloads into the paths shown below; this handover archive contains documentation and scaffolding only.

## Modules
- `toolkit/reconciliation/`: first active utility.
- `toolkit/data_quality/`: planned rule-based quality checks and quarantine.
- `toolkit/ingestion/`: planned metadata-driven pipeline templates.
- `toolkit/observability/`: planned audit and operational metrics.
- `toolkit/migration/`: planned ADF JSON assessment.
- `toolkit/recovery/`: planned safe backfill and replay.

## Getting started
1. Create the GitHub repository `metabricks`.
2. Extract this archive into the repository root.
3. Copy the four previously generated SQL files into `toolkit/reconciliation/sql/` (three deployment files) and `toolkit/reconciliation/tests/` (test file).
4. Read `docs/architecture.md`, `toolkit/reconciliation/docs/v1-requirements.md` and `toolkit/reconciliation/docs/implementation-status.md`.
5. Ask GitHub Copilot for a **read-only audit first**. Do not deploy to production.

## Security
Do not commit real insurance/customer data, production credentials, internal Nationwide materials, or employer-specific identifiers. Review rights to reuse any employer-developed code before publishing.
