# ADF migration assessment: V1 requirements

**Status:** Initial implementation exists, with live Databricks and Azure validation outstanding. These requirements are not evidence of runtime compatibility; see [usage and implementation status](usage.md).

## Purpose and principles

Provide a Databricks Python notebook that assesses Azure Data Factory (ADF) assets and proposes a migration approach. Keep observed as-is facts separate from recommendations, assumptions and unresolved questions. Use deterministic, documented rules; no AI service is required.

Start with synthetic assets. Support both offline ADF JSON and read-only direct Azure discovery, feeding a common assessment. Stage 1 must run independently; stage 2 may consume the assessment from the same invocation.

## Inputs

- Offline: accept individual resource JSON files from a configurable Unity Catalog volume directory, including a representative ADF Git-export layout. Document supported shapes and report malformed, duplicate and unrecognized files. ARM templates and parameter resolution are initially out of scope.
- Azure: use explicit subscription, resource group, factory and authentication configuration to read supported ADF resource families. Honor pagination, timeouts, throttling and bounded transient retries; report inaccessible or incomplete collections.
- Require explicit source selection. Equivalent supported assets must yield equivalent assessments regardless of source, apart from source metadata. Never silently fall back to another source.

## Stage 1: as-is assessment

- Inventory pipelines, activities, datasets, linked services, triggers, data flows and integration runtimes where identifiable.
- Capture supported relationships, nested activities, dependencies and conditions; flag unknown types, unresolved references, cycles and dynamic expressions without evaluating expressions or inventing values.
- Distinguish missing assets from references that cannot be resolved due to incomplete collection.
- Report transparent complexity indicators, heuristic classification, reasons and rule version. Unknown or missing information must not be scored as simple by default.
- Record source and coverage, warnings, failures and collection time. Failed parsing or discovery must not appear as a complete successful assessment.

## Stage 2: migration proposal

- Apply versioned rules to stage 1 results. For each recommendation provide source identity, candidate Databricks pattern, rationale, prerequisites, assumptions and review items.
- Classify recommendations as **candidate**, **needs investigation** or **unsupported**. Surface unknown activities, dynamic expressions and incomplete dependencies.
- Identify relevant security, scheduling, retry, dependency, data movement, observability and reconciliation considerations. Suggest an order with reasons, without estimating time or effort.
- Do not claim one-to-one conversion, generate executable migration code, deploy or execute pipelines, or promise equivalent behavior.

## Output, security and operations

- Display a readable notebook summary and optionally write structured JSON and a readable report to an explicitly configured location. Include schema version, run ID, source metadata, coverage, findings and warnings.
- Do not persist raw exports by default or log, display or write tokens, credentials, connection strings or secret values. Treat names, paths, expressions and metadata as potentially sensitive; allowlist fields and sanitize errors. Do not send customer assets or credentials to external services.
- Use least-privilege Azure read permissions and separately scoped Unity Catalog access. Do not assume a catalog, workspace, tenant or subscription. Authentication support depends on the selected compute and must be verified.
- If no usable input is available, fail explicitly. Mark partial results and preserve sanitized collection errors.

## Acceptance and tests

1. **Assessment:** offline synthetic fixtures work without Azure credentials; mocked Azure discovery demonstrates equivalent findings, pagination and explicit failures. Live Azure remains unverified until tested with authorized infrastructure.
2. **Proposal:** deterministic, traceable recommendations include both supported examples and clear review items for unknown or incomplete inputs.

Tests must cover nested activities, conditional dependencies, resource references, malformed and duplicate files, unknown types, cycles, dynamic references, pagination, throttling, permission/token failures, partial collection, redaction and stage independence. Verify exact inventories and edges, not just successful execution. Validate realistic assets and permissions separately in a disposable Databricks/Azure environment.

Historical run analysis, cost estimation, automatic remediation and comprehensive conversion are out of scope. See [architecture](architecture.md) and the [agent handover](../spec.md) for design and delivery details.
