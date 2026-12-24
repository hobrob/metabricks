# Metabricks architecture

## Purpose
Reusable Databricks engineering tools supporting pipeline migration, validation, operation and recovery. The toolkit should be portable between environments and organisations, with no hard-coded catalogue or employer dependencies.

## Module boundaries
Each `toolkit/<module>/` contains a README, implementation (`sql/`, `src/`, or `templates/`) and component tests. `tests/integration/` contains cross-module and live-Databricks tests. `shared/` is reserved for genuinely cross-cutting configuration, logging, errors and helpers. `deployment/` is reserved for Declarative Automation Bundle definitions and environment-specific configuration when introduced.

## Initial module: reconciliation
- Databricks SQL stored procedures and stable Delta evidence tables.
- Inputs may be from separate catalogues/schemas; persistent outputs deploy to a chosen Unity Catalog schema.
- Exact bidirectional multiset comparison using `EXCEPT ALL`; hashes are optional diagnostics only.
- UUID `run_id`, durable run headers, selective mismatch evidence, configurable modes and retention.
- Full source row stored in VARIANT to avoid schema-specific evidence tables.
- Caller-created aligned views are responsible for trimming, casting, timestamp precision and other normalisation.
- Least-privilege access: summary consumers should not automatically access raw evidence.

## Non-goals for first milestone
No automatic normalisation, tolerance-based equality, automatic production remediation or full ADF replacement. Do not over-engineer shared services before modules require them.

## Deployment strategy
Design for configurable catalog/schema; keep deploy/test/prod resources separate. Add CI checks and Databricks integration validation before production use. SQL stored procedure capability and exact runtime support must be verified in the target environment.
