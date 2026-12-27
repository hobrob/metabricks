# ADF migration assessment: architecture

**Status:** Initial implementation exists; not validated on a target Databricks Runtime or live Azure environment. See [usage and implementation status](usage.md) for current behavior and limitations.

## Processing flow

1. A Databricks Python notebook validates configuration and selects either an offline JSON adapter or a read-only Azure Resource Manager adapter.
2. The adapter collects supported resource definitions and coverage/error metadata. Offline and Azure inputs normalize into the same internal representation.
3. The assessment stage builds the inventory, dependency graph, complexity indicators and explicit unresolved findings.
4. The optional proposal stage applies versioned mapping rules to that assessment, producing recommendations with rationale and review items.
5. The notebook displays a summary and optionally writes sanitized, versioned structured and readable outputs to a configured location.

Keep the notebook as the user entry point; extract component-local Python helpers when needed for testability. Do not create shared infrastructure until multiple modules genuinely need it.

## Adapters and identity

The offline adapter reads individual resource JSON documents from an explicitly configured volume. The Azure adapter reads ADF resource families through current Azure management APIs or an established SDK, handling pagination, bounded retries and partial failure. It must not fall back silently between sources. Normalize resource identity and relationships consistently; preserve source coverage separately so an uncollected asset is not mistaken for an absent one.

Use an authorized Microsoft Entra identity scoped to the minimum required read operations. An approved service-principal credential mechanism is one option; managed/workload identity is conditional on target compute support and configuration. An Azure Databricks Access Connector identity must not be assumed available to arbitrary notebook code. Verify exact API operations, privileges and authentication with current [ADF REST documentation](https://learn.microsoft.com/en-us/rest/api/datafactory/) and the target environment.

## Contracts and trust boundaries

Define a versioned assessment contract containing normalized inventory, dependency edges and their resolution state, coverage, complexity rules, warnings and sanitized errors. The proposal contract references assessment identities and identifies the mapping rule, rationale, assumptions and review status. Neither contract should imply generated code or migration equivalence.

Raw input can contain sensitive data. Use a field allowlist, sanitize errors and avoid persisting raw payloads by default. Display and persist only approved fields in configured locations; do not log credentials or transmit assets to unrelated external services. Separate Azure read grants from Unity Catalog read/write grants.

## Delivery and verification

Deliver assessment first, including both input adapters and synthetic fixtures; then add the proposal rules. Mock API pagination and failure paths for repeatable testing. Record supported resource shapes, rule coverage, output contract, dependencies and actual Databricks/Azure validation status in the module README. Production readiness requires live verification and review; it cannot be inferred from fixtures alone.

See [V1 requirements](v1-requirements.md) and the [agent handover](../spec.md) for scope, acceptance and test matrix.
