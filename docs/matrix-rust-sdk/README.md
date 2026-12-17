# Matrix Rust SDK replacement (program docs)

<!-- matrix-rust-program-status-link -->

> **Completed migration archive.** This directory records the program that
> replaced desktop Matrix ownership with the shared Rust core. Branch names,
> runtime labels, task states, and counts are historical snapshots. Current
> architecture is documented in
> [ADR 0003](../adr/0003-shared-native-rust-core.md).

This directory holds product and program evidence from the replacement work.

> ⚠️ **PUBLIC repository.** Everything in this tree is public. Never commit
> secrets, tokens, keys, credentials, session/recovery material, private
> endpoints, or personal data. See
> [operating-instructions.md](operating-instructions.md) §1 before adding any
> document.

## Start here

| Doc                                                                                        | Role                                                                   |
| ------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------- |
| [0.21.0-capability-adoption.md](0.21.0-capability-adoption.md)                             | Current: matrix-sdk 0.21.0 capabilities and where Synara uses them     |
| [0.19.1-capability-adoption.md](0.19.1-capability-adoption.md)                             | Historical: matrix-sdk 0.19.1 capability adoption snapshot             |
| [program-status.md](program-status.md)                                                     | Generated machine ledger (do not hand-edit)                            |
| [full-vertical-policy.md](full-vertical-policy.md)                                         | Complete replacement acceptance (no dual-backend, no plateau)          |
| [d0-residual-completion.md](d0-residual-completion.md)                                     | Residual capability queue                                              |
| [PROGRESS.md](PROGRESS.md)                                                                 | Human-readable progress log                                            |
| [operating-instructions.md](operating-instructions.md)                                     | Historical harness notes. Not the product operating model.            |
| [cutover-operating-model.md](cutover-operating-model.md)                                   | Historical cutover notes                                               |
| [v-burn-importer-taxonomy.md](v-burn-importer-taxonomy.md)                                 | Historical importer taxonomy (docs only)                               |
| [../matrix-rust-sdk-full-replacement-plan.md](../matrix-rust-sdk-full-replacement-plan.md) | Historical plan. The replacement has landed on matrix-sdk 0.19.1.     |

## Not published here

Session-resume packets, orchestrator loops, and agent-skill content stay local
and gitignored. Execution now runs through **this agent harness with its
locally hosted model** (no external model APIs). Keep orchestrator-only
artifacts out of this public tree. See
[operating-instructions.md](operating-instructions.md).
