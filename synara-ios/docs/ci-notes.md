# Synara iOS CI Notes

The iOS app supports two simulator build modes:

- Local signed simulator runs for live smoke testing. This is the correct mode
  for validating Keychain-backed login, session restore, logout, and any other
  entitlement-sensitive behavior.
- Unsigned simulator compilation for CI. This does not require Apple Developer
  Program credentials, provisioning profiles, App Store Connect API keys, APNs
  keys, or signing certificates, but it must not be used as proof that live
  Keychain/session behavior works.

CI should run:

```sh
scripts/ci-build.sh
```

On a space-constrained local runner, use the shared bounded mode for both Core
generators. Each Apple target is compiled in an isolated temporary Cargo target
directory, its final static archive is staged, and the intermediate target is
removed before the next architecture starts:

```sh
SYNARA_APPLE_SPACE_BOUNDED=1 scripts/ci-build.sh
```

Both generators retain their shared, lockfile-pinned host UniFFI generator in
`target/synara-core-bindgen`, including in bounded mode. This avoids rebuilding
the generator for each package and subsequent run. Override its location with
`SYNARA_APPLE_BINDGEN_TARGET_DIR`; the generators never delete this directory.
Apple compiler intermediates still use the existing per-architecture temporary
directories in bounded mode. Hosted Rust caches should include the dedicated
bindgen directory alongside `target/synara-core-apple`.

That script updates the Xcode project with XcodeGen, performs an unsigned
generic iOS Simulator app build, and compiles the test bundles with
`build-for-testing`. It keeps Xcode derived data, SwiftPM package cache, Clang
module cache and compiler cache in a persistent directory scoped to this
checkout and the selected Xcode/Swift/SDK toolchain. Result bundles remain under
`/private/tmp/synara-ios-results` by default. An unchanged generated project
keeps its timestamps; missing or edited generated outputs trigger regeneration.

Full `xcodebuild test` execution requires a concrete installed Simulator
runtime. Local machines can run:

```sh
RUN_IOS_TESTS=1 IOS_TEST_DESTINATION='platform=iOS Simulator,name=iPhone 17' scripts/ci-build.sh
```

Set `IOS_TEST_DESTINATION` to any installed simulator shown by
`xcodebuild -showdestinations -project Synara.xcodeproj -scheme Synara` when a
runner has a different simulator set.

## Cache And Sandbox Controls

Local command-line cache paths default to
`~/Library/Caches/Synara/Xcode/<checkout identity>/<toolchain identity>`.
Simulator, UI, unsigned device and signed archive builds use separate
DerivedData lanes and share compiler/module and package storage. Set a cache
root explicitly when desired:

```sh
SYNARA_IOS_CACHE_ROOT=/path/to/synara-xcode-cache scripts/ci-build.sh
```

The existing individual overrides remain supported:

```sh
DERIVED_DATA_PATH=/private/tmp/synara-ios-derived \
IOS_PACKAGE_CACHE_PATH=/private/tmp/synara-ios-package-cache \
IOS_RESULT_BUNDLE_DIR=/private/tmp/synara-ios-results \
CLANG_MODULE_CACHE_PATH=/private/tmp/synara-ios-module-cache \
SWIFTPM_MODULECACHE_OVERRIDE=/private/tmp/synara-ios-swiftpm-module-cache \
CFFIXED_USER_HOME=/private/tmp/synara-ios-home \
scripts/ci-build.sh
```

For an offline or network-restricted runner, prewarm the Swift package checkout
once in a normal macOS shell, then pass the existing Xcode SourcePackages path:

```sh
IOS_CLONED_SOURCE_PACKAGES_DIR_PATH=/path/to/known/SourcePackages \
scripts/ci-build.sh
```

The current app graph needs no remote package checkout; this override is useful
if remote dependencies are introduced later.

The script regenerates the project from `project.yml` and verifies the generated
Swift package graph. The current app graph contains only the local `SynaraCore`
and `SynaraNseCore` packages, so it intentionally has no `Package.resolved`.
If a remote package is introduced later, the script requires and preserves a
committed lock, pins resolution to it, and skips package updates. This check
covers both top-level Xcode package references and remote dependencies declared
by any reachable local package. It asks SwiftPM to parse each manifest and
walks only path dependencies in the generated app graph, so comments,
multiline declarations, and unrelated package experiments cannot change the
result. It uses the system SCM provider and writes timestamped `.xcresult`
bundles under `IOS_RESULT_BUNDLE_DIR`.

Xcode 26 and newer use Apple's native compilation cache. CLI builds use their
scoped `CompilationCache.noindex`; the checked-in project also enables caching
for normal IDE builds at Xcode's default location. CLI native cache storage is
local-only, with a default 1G limit per database. Set
`SYNARA_IOS_COMPILATION_CACHE_LIMIT` to tune that native limit, and
`SYNARA_IOS_CACHE_REMARKS=YES` to inspect compiler cache hits/misses. Native
limits do not bound all DerivedData/module/package storage. Build commands emit
`-showBuildTimingSummary`; compare complete runs using the same toolchain and
configuration before claiming an application speedup.

Hosted CI sets a workspace-owned `.xcode-cache` root. Only native compiler
objects persist between jobs, with exact toolchain restore keys, a 256M native
limit per database and a 512 MiB aggregate save gate. Successful main unit
builds publish a weekly immutable snapshot; other jobs only read. No archives,
products, signing state or full DerivedData are uploaded as caches. Job summaries
report snapshot identity, size and publication decisions. The read-only
`npm run audit:build-cache` inventory also identifies missing main Swift seeds.
Apple jobs explicitly select Xcode 27.2 / 27B52 on `xcode-27`; cache setup verifies that
selection and Apple Rust cache keys also include `DEVELOPER_DIR`. Upgrade the
job paths, version assertions and workflow policy together when moving CI to
another Xcode release. Local builds use the developer's selected toolchain.

## Local Automation Requirements

Codex completed the exact build/test path successfully on 2026-08-17 after
Xcode, CoreSimulator, and simulator automation permissions were available. The
runner still needs access to CoreSimulator and SwiftPM state under `~/Library`;
restricted execution environments may fail when SwiftPM invokes Apple's
`sandbox-exec` during package resolution.

The known failure signature is:

```text
sandbox-exec: sandbox_apply: Operation not permitted
```

If that appears while parsing the Swift package manifest, run the same script
from a normal macOS Terminal or macOS CI runner with CoreSimulator access.

Hosted CI uses two lanes:

- **PR default (`ios-tests`):** `SYNARA_CORE_APPLE_SLICES=simulator-arm64` and
  `IOS_TEST_SUITE=unit`. This is the merge-bar simulator proof.
- **UI lane (`ios-ui-tests`):** same arm64 generate with `IOS_TEST_SUITE=ui`.
  It runs on `main` / `release/**` pushes that already selected iOS, nightly
  schedule, `workflow_dispatch`, or a PR labeled `needs-ios-ui`.

Device Release / notification-service archive proof is the TestFlight job
(`CHECK_IOS_DEVICE_RELEASE=1` remains available for a local or tagged rerun).

The release gate is therefore:

1. Run `scripts/ci-build.sh` from a normal macOS Terminal or a macOS CI runner.
2. Run the same command with `RUN_IOS_TESTS=1` on a machine that has the named
   simulator runtime installed.
3. Preserve the console log and the `.xcresult` bundles from
   `/private/tmp/synara-ios-results` for handoff if either command fails.

Signed simulator builds do not require App Store distribution credentials on a
local Mac, but they do need normal simulator code signing. Signed device builds,
TestFlight archives, and App Store uploads use the configured Apple Developer
team, registered bundle identifiers, signing assets, and App Store Connect API
credentials stored outside the repository or as CI secrets.
