#!/usr/bin/env node

import { spawnSync } from "node:child_process";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const manifest = process.argv[2] ?? resolve(root, "Cargo.toml");
// Cover every slice supported by generate-synara-nse-core-swift.sh. A host-only
// graph can hide target_os="ios" features. Cargo tree needs no installed stdlib.
// Cargo's per-target tree can omit a cfg(target_os="ios") build dependency
// because build dependencies run on the host. The all-target tree exposes that
// edge while `-e normal,build,features` still excludes dev-only fixtures.
const productionTargets = [
  "aarch64-apple-ios",
  "aarch64-apple-ios-sim",
  "x86_64-apple-ios",
  "all",
];
for (const target of productionTargets) {
  // Resolver 2 excludes dev-only features from cargo build. Include both normal
  // and build edges so a production feature leak still fails this boundary.
  const result = spawnSync(
    "cargo",
    [
      "tree",
      "--locked",
      "--manifest-path",
      manifest,
      "-p",
      "synara-nse-core",
      "-e",
      "normal,build,features",
      "-i",
      "synara-core",
      "--target",
      target,
    ],
    {
      encoding: "utf8",
      maxBuffer: 16 * 1024 * 1024,
      env: { ...process.env, CARGO_TERM_COLOR: "never" },
    },
  );
  if (result.error || result.status !== 0) {
    console.error(
      `SynaraNseCore production feature query failed for ${target}.`,
    );
    if (result.stderr) console.error(result.stderr.trim());
    process.exit(1);
  }
  // Inspect completed output instead of a cargo | grep -q pipeline: a producer
  // failure (including SIGPIPE) must never be interpreted as a clean graph.
  if (result.stdout.includes('synara-core feature "full-uniffi"')) {
    console.error(
      `SynaraNseCore must not enable the full Core UniFFI feature in its production graph (${target})`,
    );
    process.exit(1);
  }
  if (result.stdout.includes('synara-core feature "room-key-forwarding"')) {
    console.error(
      `SynaraNseCore must not compile automatic-room-key-forwarding (${target})`,
    );
    process.exit(1);
  }
  if (result.stdout.includes('synara-core feature "full-app"')) {
    console.error(
      `SynaraNseCore must not enable full application owners (${target})`,
    );
    process.exit(1);
  }
  if (result.stdout.includes('synara-core feature "search-index"')) {
    console.error(
      `SynaraNseCore must not enable the desktop search-index feature (${target})`,
    );
    process.exit(1);
  }
  // Inverse Core readback cannot list upstream crypto features. Inspect their
  // exact Cargo feature nodes in the forward production graph instead.
  const forwarding = spawnSync(
    "cargo",
    [
      "tree",
      "--locked",
      "--manifest-path",
      manifest,
      "-p",
      "synara-nse-core",
      "-e",
      "normal,build,features",
      "--format",
      "{p} [{f}]",
      "--target",
      target,
    ],
    {
      encoding: "utf8",
      maxBuffer: 16 * 1024 * 1024,
      env: { ...process.env, CARGO_TERM_COLOR: "never" },
    },
  );
  if (forwarding.error || forwarding.status !== 0) {
    console.error(
      `SynaraNseCore forwarding-feature query failed for ${target}.`,
    );
    if (forwarding.stderr) console.error(forwarding.stderr.trim());
    process.exit(1);
  }
  // Forward feature-node trees can omit requests forwarded by a selected
  // root feature. The package's effective feature set catches those too.
  const effectiveFeatures = new Set();
  for (const line of forwarding.stdout.split("\n")) {
    const match = /\bv\S+.* \[([^\]]*)\](?: \(\*\))?$/.exec(line);
    if (match)
      for (const feature of match[1].split(",")) effectiveFeatures.add(feature);
  }
  if (
    /\bfeature "(?:x509-identity|experimental-x509-identity-verification|rust-x509-verifier-impl)"/.test(
      forwarding.stdout,
    ) ||
    [
      "x509-identity",
      "experimental-x509-identity-verification",
      "rust-x509-verifier-impl",
    ].some((feature) => effectiveFeatures.has(feature))
  ) {
    console.error(
      `SynaraNseCore must not enable X.509 identity verification (${target})`,
    );
    process.exit(1);
  }
  if (
    /\bfeature "automatic-room-key-forwarding"/.test(forwarding.stdout) ||
    effectiveFeatures.has("automatic-room-key-forwarding")
  ) {
    console.error(
      `SynaraNseCore must not compile automatic-room-key-forwarding (${target})`,
    );
    process.exit(1);
  }
  const tree = spawnSync(
    "cargo",
    [
      "tree",
      "--locked",
      "--manifest-path",
      manifest,
      "-p",
      "synara-nse-core",
      "-e",
      "normal,build",
      "--target",
      target,
    ],
    {
      encoding: "utf8",
      maxBuffer: 16 * 1024 * 1024,
      env: { ...process.env, CARGO_TERM_COLOR: "never" },
    },
  );
  if (tree.error || tree.status !== 0) {
    console.error(
      `SynaraNseCore production crate tree query failed for ${target}.`,
    );
    if (tree.stderr) console.error(tree.stderr.trim());
    process.exit(1);
  }
  for (const leaked of [
    "matrix-sdk-search",
    "tantivy",
    "matrix-sdk-qrcode",
    "pulldown-cmark",
    "synara-embeds",
    "synara-live-voice",
    "tokio-tungstenite",
  ]) {
    if (tree.stdout.includes(leaked)) {
      console.error(`SynaraNseCore must not pull ${leaked} on ${target}`);
      process.exit(1);
    }
  }
}
console.log(
  "Synara NSE Core production feature isolation passed for Apple slices and target-gated build dependencies.",
);
