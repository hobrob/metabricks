# ADR 0001: Metabricks as a multi-utility repository

**Status:** Chosen

**Decision:** Name the repository **Metabricks** and use a modular `toolkit/` structure. Reconciliation is the first implementation, not the entire product. Shared infrastructure remains minimal until there is demonstrated reuse.

**Reasoning:** The planned toolkit includes six distinct utilities, with different implementation and test needs. A monorepo gives them common governance and documentation while allowing independent iteration.
