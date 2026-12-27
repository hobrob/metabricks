# ADF migration assessment: usage and implementation status

**Status:** Initial implementation; local Python and mocked Azure tests only. Not run in Databricks or against a live Azure Data Factory, and not production-ready. The module README predates this implementation.

The notebook provides an as-is inventory and an optional rule-based migration proposal. It does not execute or modify ADF assets, generate deployable code, estimate effort, or guarantee migration equivalence.

## Try the synthetic example

1. Import `migration_notebook.py` as a Databricks Python notebook, or open it from a Git folder. Use a compute environment with Python 3.9 or later and standard-library network access. No additional Python packages are needed.
2. Upload the contents of `sample/`, including its subdirectories, to a Unity Catalog volume directory such as `/Volumes/<catalog>/<schema>/<volume>/adf_sample`.
3. Run the first two notebook cells to define functions and create widgets. Set `source_mode=offline`, `stage=proposal`, and `input_directory` to the volume directory, then run the final cell. Leave `output_directory` blank to avoid persisting reports.
4. Inspect the displayed assessment and proposal JSON. The sample contains one pipeline, four activities (including two nested activities), two datasets, one linked service and one trigger: **nine inventory entries and ten edges**. It contains a dynamic expression, which requires review. Offline discovery is marked **partial** because a folder cannot prove the export is complete.

Set `stage=assessment` to omit the proposal. Set `output_directory` to an existing volume directory to write `adf_assessment_<run-id>.json` and `.txt`. Writes need appropriate Unity Catalog volume permissions. Each run gets a UUID.

## Direct Azure discovery

Set `source_mode=azure` and provide `subscription_id`, `resource_group`, `factory_name`, `tenant_id`, `client_id`, `secret_scope` and `secret_key` widgets. The secret key must contain the Microsoft Entra service principal's **client secret**, not an access token. The notebook reads it via `dbutils.secrets`, obtains an Azure Resource Manager token and makes read-only list requests to `management.azure.com`. It does not store tokens or raw payloads.

Grant the principal only the list/read operations required for ADF pipelines, datasets, linked services, triggers, data flows and integration runtimes at the narrowest practical scope; verify the exact role/actions for your environment. The notebook user needs permission to read the Databricks secret. Outbound access to `login.microsoftonline.com` and `management.azure.com` is required. This implementation targets **Azure public cloud**; sovereign clouds, managed/workload identity and interactive authentication are not implemented. A Databricks Access Connector identity is not assumed to be available to notebook code.

The client retries transient HTTP 429/500/502/503/504 and network failures with bounded backoff, follows validated same-factory pagination links, and refreshes the token once on a 401. Failed resource families and pages are marked incomplete. If no usable resources are collected the run fails explicitly. Do not treat partial output as a complete factory inventory.

## Input and output contract

Offline mode reads UTF-8 `*.json` files recursively. It recognizes individual ARM-style ADF resource objects with `name`, `properties` and a `type` ending in the supported family name. It also recognizes unambiguous pipeline objects with an `activities` array and dataset objects with `linkedServiceName` and `type` in their properties. Other Git-export shapes, ARM templates and unsupported resources are reported, not silently assumed complete. Raw exports, actual customer files and credentials must not be committed.

The displayed and optional JSON output has `assessment` and, for proposal runs, `proposal` objects:

- Assessment: `schema_version`, `run_id`, `collected_at`, `source_mode`, per-family `coverage`, `status`, `resources`, `edges`, `warnings`, `errors` and `complexity`.
- Resources use stable truncated SHA-256 pseudonyms instead of names; activities include their parent and pipeline IDs. Edges include source, target, relation, resolution and, when applicable, dependency conditions. Pseudonyms help correlate items, but **are not anonymization**: predictable names can be guessed. Restrict access to reports.
- Proposal: `schema_version`, `assessment_run_id`, `rule_version`, `recommendations`, `review_items` and `suggested_order`. Recommendations are candidates for human review, not equivalent implementations. Incomplete discovery, warnings or unresolved relationships downgrade candidates to `needs_investigation`.

The complexity rule is version 1.0: at most five activities is low, six to twenty moderate, and more than twenty high; any incomplete collection, warning, error or unresolved edge yields `needs_investigation`. This is a transparent heuristic, **not an effort estimate**. A complete Azure collection means list requests succeeded, not that every ADF resource shape or semantic is understood.

Resource names, paths, arbitrary types, expressions, connection strings and secret values are not emitted. Only known activity and resource types are displayed. Error messages are reduced to safe codes. Hashes of names and derived structure can still be sensitive: use an approved output location, access controls and retention policy. The notebook only processes static definitions; it does not inspect historical execution, resolve expressions or capture all nested reference types. Unknown inputs and unsupported mappings require manual review.

To correlate a known resource name with an output ID within the notebook session, use `ident("pipelines", "known_pipeline_name")` (or `datasets`, `linkedservices`, `triggers`, `dataflows`, `integrationruntimes`). This requires the operator to know the source name; the report intentionally contains no reverse mapping.

## Tests and limitations

Run locally with `python -m unittest discover -s toolkit/migration/tests -v`. The sample and mocked API tests do not establish Databricks notebook compatibility, actual Azure permissions, completeness across all ADF JSON shapes, runtime behavior, large-estate performance or migration equivalence. Azure tokens, APIs and production assets have not been tested. Validate with a disposable workspace and approved synthetic or sanitized assets before use.
