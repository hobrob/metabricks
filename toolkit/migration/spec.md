# ADF migration assessment and proposal: agent handover

## Status and objective

**Handover specification; an initial implementation now exists.** Live Databricks and Azure validation remains outstanding; see [usage and implementation status](docs/usage.md). Build a Databricks Python notebook that assesses an Azure Data Factory (ADF) estate and then proposes a migration approach. The two stages must be independently understandable: observed facts belong in the as-is assessment; recommendations, assumptions and unresolved questions belong in the proposal.

Develop initially with synthetic ADF assets. Support both offline JSON and read-only direct discovery from Azure; either source must feed the same assessment logic. Validate real Azure and Databricks behavior separately when an authorized environment and representative assets become available.

## Scope and boundaries

- One notebook is the user entry point for both stages. Organize its Python into small, testable functions; component-local helpers may be extracted if needed, without introducing premature shared infrastructure.
- Stage 1 inventories supplied assets, identifies supported relationships, and flags complexity indicators, missing references and discovery gaps.
- Stage 2 applies explicit, versioned rules to the stage 1 assessment and produces editable migration recommendations and review items. It must not pretend to convert pipelines.
- Run stage 1 alone or run stage 2 from the assessment produced by the same invocation. Stage 1 must not require stage 2, Azure access for offline input, an AI service, or external telemetry.
- Do not deploy, modify or execute ADF or Databricks pipelines, generate executable migration code, retrieve source data or secrets, or promise equivalent behavior. Historical run analysis, cost estimation, automatic remediation and comprehensive conversion are out of scope.

## Inputs and discovery

The notebook accepts an explicit source mode and configuration; validate it before accessing files or Azure.

### Offline

Accept a configured Unity Catalog volume directory containing individual ADF resource JSON documents, including a representative Git-export-style layout (for example `pipeline/`, `dataset/`, `linkedService/`, `trigger/`, `dataflow/` and `integrationRuntime/`). Document the exact supported shapes. Recognize assets from their contents rather than assuming folder names alone; malformed, duplicate or unrecognized files must be reported with sanitized source identifiers.

Synthetic fixtures are required for development. ARM deployment templates, parameter resolution and other export formats are not required initially; detect or document unsupported formats and do not silently treat them as complete. Never require committing actual customer exports.

### Azure

Accept explicit tenant/authentication configuration and subscription, resource group and factory identifiers. Use the Azure Resource Manager ADF read APIs or an established SDK to retrieve the same supported resource families. Honor pagination, timeouts, throttling and bounded retries; report access errors and resource types that could not be collected. Do not silently drop inaccessible assets or invent an empty factory. Restrict retries to transient errors.

Use an authorized Microsoft Entra identity with only the ADF resource read permissions needed at the narrowest practical scope; document the actual operations and role requirements after verification. A service principal with credentials obtained through an approved secret mechanism is one possible approach. Managed identity or workload identity may be used **only where the chosen Databricks compute and configuration actually support it**; do not assume an Access Connector identity is available to arbitrary notebook code. Never hard-code credentials.

Offline and API representations of the same supported assets must normalize to the same assessment, apart from source metadata. The operator must explicitly select the source; do not fall back from a failed Azure discovery to local input or vice versa.

## Stage 1: as-is assessment

For each recognized resource, record a stable identity, resource type, name, sanitized source reference and relevant non-secret structural attributes. At minimum:

- Pipelines: activities, activity types, declared dependencies, nested activity structures, parameters, variables, and referenced pipelines or datasets where identifiable.
- Datasets and linked services: types and references needed to trace relationships; do not include credentials, connection strings or sensitive endpoint values in output.
- Triggers, data flows and integration runtimes: inventory type and identifiable relationships where the supplied shape supports them. Report partially supported shapes and unrecognized activity or resource types.
- Dependency edges: include source, target, relationship type and resolution state. Distinguish unresolved references from assets that are definitely absent: an incomplete collection cannot prove absence. Detect cycles without assuming they are valid or invalid.
- Complexity: expose transparent indicators and a documented heuristic classification, not a measured effort estimate. Record the rule version and reasons; do not score unrecognized or missing data as simple by default.

Preserve activity nesting and dependencies, including failure, success and completion conditions where present. Do not evaluate ADF expressions or resolve dynamic parameter values speculatively. Include source mode, collection time, collected resource families, partial/complete status, warnings and errors. A failed parse or collection must never be reported as a successful complete assessment. Clearly label static definitions versus any inferred behavior.

## Stage 2: migration proposal

Generate recommendations deterministically from the assessment using documented rules. Each recommendation must identify the source asset or dependency, suggested Databricks component or pattern, rationale, rule/version, prerequisites, assumptions and review items. Examples may include Jobs for orchestration, appropriate ingestion patterns for copy activities, and SQL or notebooks for transformations; these are candidates, not one-to-one guarantees.

Classify recommendations as **candidate**, **needs investigation** or **unsupported**. Unknown activities, dynamic expressions, incomplete dependencies and missing assets must create visible review items rather than disappear or receive confident mappings. Highlight security, scheduling, retries, dependency semantics, data movement, observability and reconciliation considerations when evidence warrants them. Include a suggested assessment/migration order with reasons, without time or effort estimates.

## Outputs and security

- Display a human-readable summary in the notebook and optionally write structured JSON plus a readable report to an explicitly configured output location. Include a schema/version, run identifier, source metadata, coverage status, findings and warnings. Define and document the exact output schema during implementation.
- Default to no persistent raw ADF export. Do not log, display or write tokens, credentials, connection strings, secret values or raw resource payloads. Treat resource names, paths, expressions and metadata as potentially sensitive; apply an allowlist of safe fields and sanitize error messages before output. Do not send customer assets or credentials to external services.
- Scope local/volume access and Azure access separately; document required Unity Catalog permissions, Azure permissions and where reports are written. Do not assume a particular catalog, tenant, subscription or workspace.
- Make partial results unmistakable and keep the original collection errors. If a requested family cannot be inspected, report it as unavailable; if no usable input is available, fail explicitly rather than producing a success-shaped report.

## Delivery stages and acceptance

1. **As-is assessment:** deliver notebook entry point, offline and Azure source adapters, common normalization, inventory/relationship analysis, output contract, documentation and synthetic fixtures. An offline run against fixtures must work without Azure credentials. A mocked API run must demonstrate equivalent findings, pagination and explicit partial/failure reporting. Live Azure discovery remains unverified until tested with authorized infrastructure.
2. **Migration proposal:** consume the stage 1 assessment, implement a small documented ruleset, produce traceable recommendations and review items, and document unsupported mappings. Demonstrate a complete supported example and an incomplete/unknown example without implying conversion or parity.

For each stage, update `toolkit/migration/README.md` with prerequisites, usage, output locations, examples, tested runtime and known limitations. Include an honest implementation status. Do not claim production readiness from static inspection or mocked tests.

## Minimum test matrix

- Synthetic offline fixtures: several pipelines and activity types; nested activities and conditional dependencies; linked datasets/services; triggers; data flow and integration runtime references; parameters and dynamic expressions.
- Verify exact inventory counts, edge identities and resolution states, complexity indicators, and expected rule-derived recommendations. Verify offline/API normalization equivalence using mocked API responses.
- Missing files, malformed JSON, unknown resource/activity types, duplicate identities, unresolved/dynamic references, cycles and incomplete exports must yield explicit results or errors, never silent success.
- Mock pagination, throttling and bounded retry, access denied, token failure, partial resource-family failure and a failed page. Ensure incomplete discovery remains incomplete downstream.
- Test secret-like content, connection strings and sensitive metadata in both input and errors; assert they do not appear in reports or logs.
- Verify stage 1 without stage 2, proposal from its assessment, output schema/version, and deterministic findings for identical normalized input. Exercise permissions and realistic assets separately in a disposable Databricks/Azure environment when available.

## Implementation notes and open decisions

- Confirm supported Databricks Runtime/compute, Python dependencies, notebook execution and authentication approach against the target environment. Do not add a dependency without checking the project's dependency and security requirements.
- Confirm resource coverage, supported input JSON shapes, sanitized report destination and report access policy with the operator before production use.
- Complexity thresholds and mapping rules are provisional engineering heuristics; version them and revise with real examples. Document what was and was not validated.
- ADF APIs and resource models can change. Consult the current [ADF REST API documentation](https://learn.microsoft.com/en-us/rest/api/datafactory/) and verify actual list/get operations, pagination and permissions rather than assuming uniform behavior across resource families.
