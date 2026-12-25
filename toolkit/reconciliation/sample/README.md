# Crypto balance sample data

These files contain fictional daily crypto-asset balances; no real customer data or market prices are used. They have the same columns and are intended for reconciliation demonstrations.

| Column | Suggested type | Description |
| --- | --- | --- |
| `account_id` | STRING | Synthetic account identifier |
| `asset_symbol` | STRING | Asset symbol |
| `snapshot_date` | DATE | Daily snapshot, suitable for slicing |
| `quantity` | DECIMAL(20,8) | Asset balance |
| `price_usd` | DECIMAL(18,2) | Illustrative unit price |
| `network` | STRING | Nullable blockchain network |
| `note` | STRING | Nullable status text |

The intended composite key is `account_id`, `asset_symbol`, `snapshot_date`. The duplicate-key file deliberately violates this key; do not enforce it when loading that file.

## Files and expected differences

- `crypto_balances_t1.csv`: 100 rows with unique keys, across five dates.
- `crypto_balances_t2.csv`: 110 rows: the same 100 keys with 10 changed rows, plus 10 new keys. When T1 is compared with T2, expect 10 T1-only and 20 T2-only occurrences. Each date has two changed rows and two added rows, so each slice has two T1-only and four T2-only occurrences.
- `crypto_balances_duplicate_keys.csv`: the 100 T1 rows plus four additional occurrences for four existing keys. Two added rows are exact duplicates and two differ from their originals. Comparing T1 to this file should yield zero T1-only and four T2-only occurrences; keyed diagnostics should report four duplicate keys on T2 and leave them unpaired.

T1 versus T2 includes quantity and price changes, NULL-to-value and value-to-NULL transitions, casing, a trailing space, zero quantity, and a status change. For example, `A003` / `SOL` / `2026-01-02` changes `network` from NULL to `solana`; `A007` / `SOL` / `2026-01-04` changes `note` from `settled` to `settled ` (with a trailing space).

## Loading

Load each CSV into a separate table using the **same explicit schema** above. The first line is a header; dates use ISO `yyyy-MM-dd`. The literal `\N` denotes SQL NULL in `network` or `note`: configure the CSV reader to interpret it as NULL rather than a string. Preserve leading and trailing whitespace when reading; otherwise the whitespace example will disappear. Do not infer different types or nullability per file.

After loading, use the three key columns for `KEYED_DIFF`, `VALUE_PROFILE` or `ALL`, and `snapshot_date` for `SLICE_PROFILE` or `ALL`. See the [quick start](../README.md#quick-start) for procedure calls. These fixtures and procedures have not been executed in Databricks; validate the imported schemas and counts before relying on the expected results.
