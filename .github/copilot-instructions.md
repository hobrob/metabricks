# GitHub Copilot instructions: Metabricks

This is a **multi-tool Databricks engineering toolkit**, not a reconciliation-only project. Each component owns its implementation, docs and tests. Shared code is introduced only when multiple components genuinely need it.

## Required working practices
1. Read repository-level docs and the target component's requirements/status before editing.
2. Treat requirements, chosen defaults, and current implementation as three separate sources of truth.
3. Verify Databricks SQL syntax against official documentation and the target SQL Warehouse/Runtime. Do not transplant T-SQL, Snowflake or Teradata syntax without checking.
4. For reconciliation, preserve bidirectional **EXCEPT ALL** as the equality authority. Never substitute hashes or distinct comparisons.
5. Prefer safe, validated dynamic identifiers and bound scalar parameters. Never interpolate unchecked caller text into SQL.
6. Make code catalog-agnostic: fully qualified input tables, configurable deployment location; do not hard-code employer-specific catalogues.
7. Record every known limitation, incomplete mode, semantic caveat and untested assumption. Never claim production-readiness from static inspection alone.
8. Add reproducible tests for exact matches, multiset duplicates, nulls, schema mismatches, invalid inputs, errors and concurrency.
9. Use the minimum required Unity Catalog permissions. Treat row-level evidence as sensitive data.
10. Begin with a **read-only audit** of existing SQL and propose changes before editing.

## First assignment
Inspect all four reconciliation SQL files against `toolkit/reconciliation/docs/v1-requirements.md` and `implementation-status.md`. Produce (a) a Databricks compatibility audit, (b) an honest requirement-to-code gap matrix, (c) a prioritised implementation and test plan. Do not modify files until instructed.
