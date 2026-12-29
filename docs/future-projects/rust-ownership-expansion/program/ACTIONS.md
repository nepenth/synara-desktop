# Residual action register

Status: authoritative record of residual findings from the 2026-09-01
ownership census, reconciled and remediated where proven through 2026-09-03. The
original census was docs-only. A human explicitly authorized the subsequent
product remediation on `feature/rust-ownership-residual-census`; that later
authorization does not retroactively turn the research memos into implementation
plans.

## How to use this register

Each action keeps the accepted ownership boundary separate from the work still
needed. `proof-gate` means the architecture may be correct but the behavior is
not considered proven. `product-defect` means current source shows a user-
visible correctness failure. `parity` means an existing Core model is not fully
transported or consumed by a presenter. `product-decision` means source alone
cannot choose the desired behavior.

Priority is risk ordering for investigation, not release authorization.

## Completed by the original research run

- Current-source ownership censuses for ROE-01 through ROE-12.
- Docs-only worker PRs `#1081`–`#1091` with independent verdicts.
- Ownership taxonomy and stay-put alternatives for desktop, iOS, and Core.
- This reconciliation of accepted nits, transient run records, and residual
  actions.

That statement describes the original 33-commit research run. The later
human-authorized remediation is tracked independently in the `Status` column
below. A deterministic implementation is not promoted to live proof when the
required external environment or second client was unavailable.

| ID  | ROE       | Kind                   | Ownership verdict                                                                                              | Residual action                                                                                                                                    | Priority | Status                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| --- | --------- | ---------------------- | -------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| A1  | ROE-10    | product-defect         | Core owns reply/thread target validation and metadata; composer UI stays platform-side                         | Repair desktop send-time consumption so a visible reply banner always produces the intended Matrix relation for text, attachments, polls, and GIFs | P0       | closed: every send and manual cancellation compares the exact Core-issued draft revision, including repeated or classic/threaded selections of the same event; the standalone upload route snapshots that revision in its own scope; iOS text/media/retry routes preserve child plus thread-root identity; focused executable tests and full desktop type validation passed                                                                                                                                                                                                                                        |
| A2  | ROE-08    | security/authority     | Core owns approval eligibility and decision policy; cards and OS delivery stay platform-side                   | Route in-app and OS decisions through exact-event Core validation; retain deliberate confirmation for permanent approval                           | P0       | pure-client alignment complete: one serialized Core write authority is implemented; upstream `NousResearch/hermes-agent` Matrix audit confirmed Hermes uses standard Matrix events, bot-seeded/redacted reactions, and `m.replace` timeout edits with no custom signed bot identity or custom Hermes-side config/metadata (speculative custom-protocol items closed as N/A). Synara now supports `🌀` session approval, scheduled-job + Smart DENY headings, `Why it was flagged:` reason extraction, deadline-line TTL parsing, offered-choice/Deny-only enforcement, and multi-select clarify fallback across Core, desktop, and iOS. Live Hermes round-trip readback remains not yet executed. |
| A3  | ROE-02    | proof-gate             | Core remains the sole verification/SAS/trust state machine                                                     | Prove current-device own-identity verification end to end and durable verified readback after relaunch                                             | P0       | open proof gate: encrypted, fail-closed local diagnostics are ready; live credentials/authority proof still required                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| A4  | ROE-05    | product-defect/privacy | Core owns unread counts and receipt writes; platforms own genuine visibility observations                      | Prevent stale or inactive observations from marking messages read and reconcile explicit/automatic privacy semantics across clients                | P1       | implementation complete; the retired iOS HTTP/public-receipt writer is removed; two-client live receipt proof remains open                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| A5  | ROE-09    | data-integrity         | Core is the sole notes/account-data codec and writer; editors and gestures stay platform-side                  | Define and enforce version, size, sequential-write, local-projection, and cross-device conflict behavior                                           | P1       | deterministic integrity remediation complete, including all mutation-target bounds and delayed pre-PUT projection expiry; concurrent two-device live proof remains open                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| A6  | ROE-04/12 | security/proof-gate    | Output-context sanitization and rendering remain platform-side; Core owns shared protocol semantics and bounds | Run a shared Matrix/Hermes golden and adversarial fixture corpus through both presenter harnesses                                                  | P1       | deterministic presentation/security slice complete: the 22-case shared corpus and required-coverage register run through Core, desktop, and iOS harnesses and cover formatted reply fallback, mentions, spoilers, links, nested lists, inline/preformatted code, tables, malformed/executable HTML, remote-resource rejection, and UTF-8 size boundaries; it exposed and repaired iOS's historical `<strike>` normalization gap at the platform sanitizer; Core timeline sequencing is covered separately under A7                                                                                                 |
| A7  | ROE-03    | parity                 | `TimelineViewRow` is the semantic row and action-capability owner; presenters own native rendering             | Close DTO/adapter omissions and add capability-driven vote, report, forward, and decline-call surfaces without duplicating policy                  | P1       | [deterministic action implementation complete](A7-TIMELINE-PRODUCT-ACTIONS.md) across Core, desktop, and iOS, including required tri-state room encryption and a Core write-time forward downgrade backstop; the pinned-SDK/Core suite proves redaction replacement, late decryption, pagination overlap, relation-before-parent ordering, and power-level capability reprojection; live vote/report/forward/decline and two-client interoperability remain **Not confirmed**                                                                                                                                      |
| A8  | ROE-06    | product-decision       | Core owns room facts; navigation topology, locale sort, and filter chrome stay platform-side                   | Decide whether iOS “Mentions” excludes manually marked-unread rooms and lock the choice with presenter tests                                       | P2       | closed: Mentions requires an actual highlight; manually marked-unread rooms remain in Unread only                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| A9  | ROE-07    | evidence/product       | Push-rule and pusher operations use Core; APNs/NSE/tray delivery and local privacy remain platform-side        | Treat notification-preview reliability as a separate delivery investigation with live evidence; do not infer reliability from ownership            | P2       | partial: the [operating-path record](A9-NOTIFICATION-DELIVERY.md) repairs the proven iOS duplicate/stale pusher reconciler, binds writes to a dedicated account-owned Core/client capability, performs token-independent exact app+device enumeration on logout, holds a two-phase teardown gate through durable Keychain deletion, preserves retry/reconciliation authority on either failure boundary, and adds correlated privacy-safe diagnostics; physical APNs/NSE delivery remains **Not confirmed**; desktop observation, Core decision, macOS OS presentation, and delivered receipts were **Confirmed** by the 2026-09-08 clean rerun at `466e41e25c593d554c22fd019bbedd543b316c49` in the linked record (superseding the earlier **Failed** run at `3ace2188`); Linux, approval notifications, the silent ≥3-member case, and signed-bundle refused-delivery behavior remain **Not confirmed** |
| A10 | ROE-11    | evidence/future        | ADR 0005’s opaque handle and dedicated byte-channel split remains correct                                      | Measure original-byte fetch cost, caps, retry behavior, and cache need before projecting metadata or activating the unused cache harness           | P2       | partial: the [bounded transport record](A10-MEDIA-MEASUREMENT.md) proves authenticated routing, exact caps, documented endpoint fallback, refetch behavior, and caller-task cancellation in a loopback SDK harness and adds content-free iOS signposts; real-device memory/network/cancellation evidence remains **Not confirmed**, so no cache or cap change is authorized                                                                                                                                                                                                                                        |
| A11 | ROE-01    | hygiene                | Matrix lifecycle, sync, and crypto ownership is correctly centralized                                          | Remove stale direct Matrix Swift package linkage and keep the generated project/lock policy fail-closed                                            | P3       | closed: all Apple Core slices regenerated transactionally; the all-local Xcode graph passed, and the final iOS unit target executed 658 tests (655 passed, 3 intentionally skipped)                                                                                                                                                                                                                                                                                                                                                                                                                                |

## Required acceptance evidence

### A1 — reply relation integrity

- One authoritative reply target is consumed by every desktop send path.
- Cancelling and sending compare the displayed Core-issued draft revision, so a
  delayed completion cannot clear a later selection even when its event and
  relation fields are identical.
- Tests assert the emitted Matrix relation for text, attachment, poll, and GIF
  sends, plus reply-in-thread behavior.
- A visible reply banner can never silently degrade to an ordinary message.

### A2 — Hermes approval contract and authority

- Audited against upstream `NousResearch/hermes-agent` Matrix integration (`plugins/platforms/matrix/adapter.py`, `gateway/platforms/base_exec_approval.py`, `locales/en.yaml`, `approval/clarify_gateway.py`). Upstream Hermes uses strictly standard Matrix (`m.room.message`, bot-seeded/redacted `m.reaction`, and `m.replace` timeout edits) and remains the server-side authority for requester/allowlist/expiry checks. There is no Synara-specific signed bot-identity marker, custom Hermes-side config, or `org.hermes.clarify` wire field upstream; those speculative custom-protocol items are closed as N/A.
- Fixtures cover exact command, scheduled-job (`schedule a job`, `schedule these jobs`, `change a scheduled job`), and Smart DENY headings, `Reason:` and `Why it was flagged:` labels, sender/room/event binding, deadline-line timeout parsing, already-decided reactions (including `🌀`), Deny-only / offered-choice enforcement, and spoofed or quoted prompt text.
- Core owns prompt eligibility, offered-choice validation, and decision validation for both OS and in-app actions. Generic reaction writes are not an approval-policy bypass.
- Once (`✅`), session (`🌀`), always (`♾️`/`♾`), and deny (`❌`/`❎`) form an explicit action matrix aligned with upstream Hermes Matrix reaction mappings; Core rejects actions not offered on the card (e.g., Approve on Deny-only, Session/Always on Smart DENY).
- Synara parses upstream Hermes's advertised deadline line (`within <N> <second|minute|hour>`) with safe clamping (5s–24h) and a 5-minute default fallback rather than requiring custom Hermes metadata.
- OS notifications remain restricted to `approve-once`, `deny`, and `review`; `approve-always` retains deliberate in-app confirmation, and both `approve-always` and `approve-session` route to in-app handling if invoked from notification surfaces.
- Plain-text clarify fallback (`❓`) recognizes upstream multi-select guidance (`Multiple selections allowed`) and comma- or space-separated numeric replies.
- Live Hermes round-trip readback against a running upstream Hermes bot remains unexecuted and is tracked separately from custom protocol work.

### A3 — current-device verification

- Start the own-identity route with `device_id = nil` from an unverified
  current device against an already cross-signed authority device.
- Reach `KeysExchanged`, prove `can_be_presented()`, and display identical emoji
  or decimal SAS on both devices.
- Confirm on both sides, complete the flow, and read
  `Encryption::verification_state() == Verified`.
- Relaunch the app and prove the verified state remains durable. Capture
  privacy-safe diagnostics for any earliest divergence.

### A4 — read/privacy contract

- Auto-read requires active application/scene, selected room, live bottom,
  stable tail, and no incompatible interaction.
- Cancellation clears both pending and last-candidate state; leaving a room or
  scrolling away cannot later flush a stale read.
- Explicit Mark Read versus automatic receipts have one documented
  `hideActivity` policy on desktop and iOS.
- Transition-race tests and a two-client Synapse proof verify the actual
  receipt and unread outcomes.

### A5 — notes integrity

- A future unknown version is never normalized and written back as v1 with
  unknown data silently removed.
- Two-device concurrent add/edit/delete and reorder cases have a documented
  merge, conflict, or explicit last-write-wins contract.
- Deletion/tombstone, idempotency, retry/offline behavior, item and room bounds,
  and maximum global payload are covered by contract and live tests.

### A6/A7 — presentation fixtures and adapter parity

- Shared legitimate and adversarial Matrix/Hermes fixtures run through both
  desktop and iOS presenter test harnesses.
- Expected equivalence is semantic/security behavior, not pixel-identical UI.
- The corpus covers nested edits/replies/threads, reactions, polls, redactions,
  malformed relations, late decryption, pagination, mentions, spoilers, links,
  lists, inline/preformatted code, tables, and formatted reply fallback.
- `formatted_body` is never documented as universally pre-sanitized unless
  source actually establishes that guarantee.
- Vote, report, forward, and decline-call appear only from their independent
  Core capabilities and accept only exact typed readback. Forwarding also
  requires a Core transport and authoritative tri-state source/target
  encryption facts. SDK Unknown/read error fails closed in each presenter and
  again at the Core write owner; encrypted-to-cleartext requires an explicit
  confirmed-downgrade authorization, never platform-supplied encryption facts.
- Live action interoperability and the four ordered timeline permutations are
  tracked separately; neither is proven by presenter fixtures.

## Promotion rule

### Post-PR review remediation

PR `#1094` received an additional third-party operating-path review after the
initial local review record below. The accepted findings were remediated on the
same feature branch:

- desktop and iOS reaction commands now accept a matching committed mutation
  even when the immediate aggregation ownership is stale, while the existing
  projection coordinator continues to own visible completion;
- the shared presentation corpus now forbids resource-owning MXC image output,
  both platform harnesses assert the outbound/clipboard boundary, and desktop
  converts image alt text to inert plaintext;
- iOS preserves Core forward security diagnostics and handles write-time
  downgrade or unavailable-encryption races inside the active forwarding sheet;
- logout retries a missing account-bound pusher owner once and may use the exact
  last-known push key as a same-app secondary cleanup match without deleting
  arbitrary devices;
- the encrypted attachment decrypt/plaintext-cap branch and the production
  media/authority sequencing twins now have deterministic coverage; and
- a misleading decline-call `unavailable` result and an unused reaction
  component that bypassed the flight coordinator were removed.

These changes do not close the live homeserver pusher-field, physical APNs/NSE,
two-client action, or real-device media gates. Exact-head validation and final
review evidence supersede, rather than inherit, the earlier candidate results.

The research record and the later remediation may be promoted only after the
state documents distinguish deterministic implementation from live evidence,
tests proportionate to the actions pass, independent review is recorded, and
any changed boundary has the required ADR amendment. No boundary in this pass
required an ADR change: the work removed duplicate authority or completed an
already accepted Core/platform transport.

The prior A1-A5/A8/A11 remediation baseline validation record was: Core's
836-test unit target passed 833 with 3 environment-gated tests ignored, every Core integration
binary and doc test passed, desktop modernization passed 910/910 after a
production renderer build and typecheck, the Tauri application compiled with
the revised Core boundary, and the exact promoted head's iOS targets passed
655 with 3 skips out of 658 unit tests and 59 with 14 skips out of 73 UI tests
against the regenerated four-slice Apple package. The offline
cold-restart proof now closes the first SDK client through `Client::pause()`
before rebuilding from the same store; it no longer relies on a guessed sleep
to release persistent-store ownership.

The prior remediation's final Grok 4.6 High review found one attachment-send
revision-scope defect. After that route was corrected and validated by its
focused executable suite and the full desktop typecheck, targeted Grok
re-review returned no P0-P2 findings. Those historical results are not
validation of the current A6/A7/A9/A10 follow-on branch and do not close any
live Matrix proof gate.

## Follow-on validation status

The A6/A7/A9/A10 follow-on candidate on
`feature/rust-ownership-follow-ons` has completed its post-review local
deterministic validation. The complete Rust workspace passed formatting,
all-target Clippy with warnings denied, and every unit, integration, and doc
test. The Tauri workspace passed the same formatting/lint/check gates and 441
tests. Desktop passed formatting, lint, both typechecks, a production build,
927 modernization tests, and the production dependency audit with zero
vulnerabilities. Both Rust lockfiles passed the repository's reviewed
cargo-audit policy with no unallowed advisory. The exact Apple candidate
regenerated both four-slice local packages, passed build-for-testing, and
executed 779 tests: 762 passed, 17 intentionally skipped, and 0 failed.

That run also found and repaired four stale migration assertions/formatting
sites: the stream fixture now carries authoritative `encryptionStatus`, the
owner-attach contract includes `http_pusher`, Tauri tests consume the tri-state
encryption projection, and a desktop fixture no longer violates the
no-unused-binding rule. The direct `sanitize-html` dependency was advanced from
2.17.6 to the fixed 2.17.7 release and the entire affected desktop suite was
rerun.

The third-party PR findings were dispositioned against the operating paths and
all accepted P1-P3 items were corrected. Grok 4.6 High accepted every area
except an iOS 16 stacked-alert risk it found in the first forwarding-sheet
repair. That alert path was consolidated into one mutually exclusive
item-driven state, recompiled through the full iOS targets, and accepted by a
targeted Grok 4.6 High re-review with no P0-P3 finding. Remote PR CI remains
required before promotion. None of these deterministic results closes the
physical APNs/NSE, live Matrix interoperability, or real-device media gates
recorded above.
