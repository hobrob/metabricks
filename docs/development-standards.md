# Development standards

- English (UK) documentation; clear, copy-ready examples.
- Prefer composable modules and version-controlled SQL/Python over notebook-only business logic.
- Unit tests for pure logic; disposable-schema integration tests for Databricks SQL.
- Explicit status reporting: **specified**, **implemented**, **statically reviewed**, **runtime tested**, **production approved** are distinct.
- Never use production datasets as fixtures or commit secrets/customer records.
- Parameterise deployment configuration; do not rely on session state for cross-catalog input selection.
- Capture run identifiers, phase failures and bounded, sanitised error messages.
- Document trade-offs for expensive scans, cardinality explosion, duplicate-key pairing and retention.
- Use CI/CD only after tests and deployment permissions are agreed.
