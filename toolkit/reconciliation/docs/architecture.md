# Reconciliation architecture

## Control and evidence model
A primary procedure creates a UUID run header, validates schema compatibility, counts rows and executes authoritative T1-minus-T2 and T2-minus-T1 `EXCEPT ALL`. It conditionally persists diagnostics in stable Delta tables keyed by `run_id`. A second procedure returns a bounded run summary and evidence.

## Persistent tables in V1 contract
`recon_run`, `recon_schema_difference`, `recon_row_difference`, `recon_column_profile`, `recon_key_difference`, `recon_cell_difference`, `recon_value_profile`, `recon_slice_profile`, `recon_duplicate_key`, `recon_execution_phase`.

## Key distinctions
- Full unmatched **occurrences**, not just distinct rows.
- Optional keys unlock paired diagnostics; ambiguous duplicate keys require explicit policy.
- `VARIANT` preserves arbitrary source row structure.
- SHA-256 fingerprints are diagnostic acceleration, not authoritative equality; canonical serialisation is still a design issue.
- Exact matches short-circuit expensive diagnostics.
- No implicit trimming, casting, timestamp alignment or tolerances.

## Security and operations
Raw row evidence may contain identifiers or sensitive values. Restrict access and retention. Use separate scheduled housekeeping as the chosen default. The initial design uses 30 days for detail and 395 days for summaries, subject to organisational approval.
