# Provenance

Synara is a native-first Matrix client for macOS, Linux, and iOS. The desktop
clients use Tauri and React; iOS uses SwiftUI; all supported clients consume the
shared Rust application core.

Portions of the embedded desktop React runtime (`synara/`) are derived from
[Cinny](https://github.com/cinnyapp/cinny) (AGPL-3.0-only), and the desktop
shell historically began from
[cinny-desktop](https://github.com/cinnyapp/cinny-desktop) (AGPL-3.0-only)
before being rewritten in 2026 alongside the original Rust core (`crates/`) and
SwiftUI iOS client (`synara-ios/`).

Synara remains licensed under AGPL-3.0-only. See [`LICENSE`](LICENSE) and
[`NOTICE`](NOTICE) for the full license text, modification notices, and
required third-party attribution.
