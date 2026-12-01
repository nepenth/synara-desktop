import test from "node:test";
import assert from "node:assert/strict";

import { inspectReleaseUpdaterReadiness } from "../check-release-updater.mjs";

const readyInputs = {
  tauriConfig: {
    bundle: {
      createUpdaterArtifacts: true,
    },
    plugins: {
      updater: {
        pubkey:
          "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789",
        endpoints: ["https://updates.synara.chat/latest.json"],
      },
    },
  },
  cargoToml: 'tauri-plugin-updater = "2"\ntauri-plugin-process = "2"\n',
  rustLib:
    "WebviewUrl::App(Default::default()); desktop_navigation::PACKAGED_ASSET_ORIGIN; tauri_plugin_updater::Builder::new().build(); tauri_plugin_process::init()",
  navigation: 'pub const PACKAGED_ASSET_ORIGIN: &str = "tauri://localhost";',
  capabilities: {
    local: true,
    permissions: ["core:default"],
  },
  updaterCapability: {
    identifier: "desktop-updater",
    local: true,
    windows: ["main"],
    platforms: ["macOS", "windows"],
    permissions: [
      "updater:allow-check",
      "updater:allow-download-and-install",
      "allow-desktop-updater-install",
      "process:allow-restart",
    ],
  },
  desktopPackage: {
    dependencies: {
      "@tauri-apps/plugin-updater": "2.11.0",
      "@tauri-apps/plugin-process": "2.3.1",
    },
  },
  releaseWorkflow: `
    - name: Configure release updater channel
      run: node scripts/configure-release-updater.mjs
      env:
        SYNARA_UPDATER_PUBKEY: \${{ vars.SYNARA_UPDATER_PUBKEY }}
        SYNARA_UPDATER_ENDPOINT: \${{ vars.SYNARA_UPDATER_ENDPOINT }}
    - name: Build macOS universal release packages
      run: npm run tauri build -- --target universal-apple-darwin
      env:
        APPLE_ID: \${{ secrets.APPLE_ID }}
        APPLE_PASSWORD: \${{ secrets.APPLE_APP_SPECIFIC_PASSWORD }}
        APPLE_TEAM_ID: \${{ secrets.APPLE_TEAM_ID }}
        TAURI_SIGNING_PRIVATE_KEY: \${{ secrets.TAURI_SIGNING_PRIVATE_KEY }}
        TAURI_SIGNING_PRIVATE_KEY_PASSWORD: \${{ secrets.TAURI_SIGNING_PRIVATE_KEY_PASSWORD }}
    files: |
      target/universal-apple-darwin/release/bundle/macos/*.sig
      latest.json
    - name: Verify macOS distributable contents
      run: |
        hdiutil attach "$dmg_path" -readonly -nobrowse -mountpoint "$mount_dir"
        codesign --verify --all-architectures --deep --strict --verbose=2 "$mount_dir/Synara.app"
        tar -xzf "$updater_archive" -C "$extract_dir"
        codesign --verify --all-architectures --deep --strict --verbose=2 "$extract_dir/Synara.app"
    updater-metadata:
      needs: [macos, windows]
      steps:
        - uses: actions/download-artifact@v4
        - run: |
            node scripts/generate-release-updater-metadata.mjs \
              --artifacts updater-artifacts \
              --repo "$GITHUB_REPOSITORY" \
              --tag "$GITHUB_REF_NAME" \
              --version "1.2.20" \
              --output latest.json
        - uses: actions/upload-artifact@v4
          with:
            name: gh-release-updater
            path: latest.json
        - uses: softprops/action-gh-release@v3
          with:
            files: |
              release-artifacts/gh-release-updater/latest.json
  `,
};

test("release updater gate accepts complete production updater wiring", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    requireEnabled: true,
  });

  assert.equal(result.ok, true);
  assert.deepEqual(result.errors, []);
});

test("release updater gate rejects a remote grant on the main webview", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    capabilities: {
      ...readyInputs.capabilities,
      remote: {
        urls: ["http://localhost:*/*"],
      },
    },
    requireEnabled: true,
  });

  assert.equal(result.ok, false);
  assert.match(result.errors.join("\n"), /must not grant remote\.urls/);
});

test("release updater gate rejects updater permissions on the shared capability", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    capabilities: {
      permissions: [
        ...readyInputs.capabilities.permissions,
        "updater:allow-check",
        "process:allow-restart",
      ],
    },
    requireEnabled: false,
  });

  assert.equal(result.ok, false);
  assert.match(result.errors.join("\n"), /must not grant updater:allow-check/);
  assert.match(result.errors.join("\n"), /must not grant process:allow-restart/);
});

test("release updater gate keeps the macOS in-place install command off the shared capability", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    capabilities: {
      permissions: [
        ...readyInputs.capabilities.permissions,
        "allow-desktop-updater-install",
      ],
    },
  });

  assert.equal(result.ok, false);
  assert.match(
    result.errors.join("\n"),
    /must not grant allow-desktop-updater-install/,
  );
});

test("release updater gate requires the macOS in-place install command on the updater capability", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    updaterCapability: {
      ...readyInputs.updaterCapability,
      permissions: readyInputs.updaterCapability.permissions.filter(
        (permission) => permission !== "allow-desktop-updater-install",
      ),
    },
    requireEnabled: true,
  });

  assert.equal(result.ok, false);
  assert.match(
    result.errors.join("\n"),
    /must grant allow-desktop-updater-install/,
  );
});

test("release updater gate rejects an updater capability that includes Linux", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    updaterCapability: {
      ...readyInputs.updaterCapability,
      platforms: ["macOS", "windows", "linux"],
    },
    requireEnabled: false,
  });

  assert.equal(result.ok, false);
  assert.match(result.errors.join("\n"), /platforms \["macOS", "windows"\]/);
});

test("release updater gate requires the private packaged asset origin", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    rustLib: "tauri_plugin_localhost::Builder::new(port).build(); WebviewUrl::External(parsed_url)",
    navigation: "",
    requireEnabled: false,
  });

  assert.equal(result.ok, false);
  assert.match(result.errors.join("\n"), /tauri:\/\/localhost/);
});

test("non-release gate requires all Apple credentials on the Tauri build step", () => {
  for (const variable of ["APPLE_ID", "APPLE_PASSWORD", "APPLE_TEAM_ID"]) {
    const result = inspectReleaseUpdaterReadiness({
      ...readyInputs,
      releaseWorkflow: readyInputs.releaseWorkflow.replace(
        new RegExp(`\\s*${variable}:.*\\n`),
        "\n",
      ),
      requireEnabled: false,
    });

    assert.equal(result.ok, false, variable);
    assert.match(result.errors.join("\n"), /Tauri build step/, variable);
  }
});

test("release updater gate fails when release config forces updater artifacts off", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    releaseWorkflow: '{"bundle":{"createUpdaterArtifacts":false}}',
    requireEnabled: true,
  });

  assert.equal(result.ok, false);
  assert.match(result.errors.join("\n"), /createUpdaterArtifacts to false/);
});

test("non-release gate requires workflow updater channel materialization when config is disabled", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    tauriConfig: {
      bundle: {
        createUpdaterArtifacts: false,
      },
    },
    releaseWorkflow: `
      env:
        TAURI_SIGNING_PRIVATE_KEY: \${{ secrets.TAURI_SIGNING_PRIVATE_KEY }}
        TAURI_SIGNING_PRIVATE_KEY_PASSWORD: \${{ secrets.TAURI_SIGNING_PRIVATE_KEY_PASSWORD }}
      files: |
        target/release/bundle/appimage/*.sig
        latest.json
    `,
    requireEnabled: false,
  });

  assert.equal(result.ok, false);
  assert.match(
    result.errors.join("\n"),
    /configure the release updater channel/,
  );
});

test("release updater gate requires signed update metadata upload", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    releaseWorkflow: `
      env:
        TAURI_SIGNING_PRIVATE_KEY: \${{ secrets.TAURI_SIGNING_PRIVATE_KEY }}
        TAURI_SIGNING_PRIVATE_KEY_PASSWORD: \${{ secrets.TAURI_SIGNING_PRIVATE_KEY_PASSWORD }}
      files: |
        target/release/bundle/appimage/*.sig
        latest.json
    `,
    requireEnabled: true,
  });

  assert.equal(result.ok, false);
  assert.match(
    result.errors.join("\n"),
    /generate and upload signed updater metadata/,
  );
});

test("release updater gate requires updater signature sidecars", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    releaseWorkflow: `
      env:
        TAURI_SIGNING_PRIVATE_KEY: \${{ secrets.TAURI_SIGNING_PRIVATE_KEY }}
        TAURI_SIGNING_PRIVATE_KEY_PASSWORD: \${{ secrets.TAURI_SIGNING_PRIVATE_KEY_PASSWORD }}
      files: |
        latest.json
    `,
    requireEnabled: true,
  });

  assert.equal(result.ok, false);
  assert.match(result.errors.join("\n"), /signature sidecars/);
});

test("release updater gate requires packaged macOS artifact verification", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    releaseWorkflow: readyInputs.releaseWorkflow.replace(
      /- name: Verify macOS distributable contents[\s\S]*?updater-metadata:/,
      "updater-metadata:",
    ),
    requireEnabled: true,
  });

  assert.equal(result.ok, false);
  assert.match(result.errors.join("\n"), /mounted macOS DMG app/);
});

test("non-release check warns instead of failing while updater is intentionally disabled", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    tauriConfig: {
      bundle: {
        createUpdaterArtifacts: false,
      },
    },
    cargoToml: "",
    rustLib:
      "WebviewUrl::App(Default::default()); desktop_navigation::PACKAGED_ASSET_ORIGIN",
    navigation: 'pub const PACKAGED_ASSET_ORIGIN: &str = "tauri://localhost";',
    capabilities: {
      local: true,
      permissions: ["core:default"],
    },
    updaterCapability: readyInputs.updaterCapability,
    desktopPackage: {
      dependencies: {},
    },
    releaseWorkflow: readyInputs.releaseWorkflow,
    requireEnabled: false,
  });

  assert.equal(result.ok, true);
  assert.equal(result.errors.length, 0);
  assert.ok(result.warnings.length >= 8);
});

test("release updater gate accepts matrix single-arch macOS targets with Apple notarization", () => {
  const result = inspectReleaseUpdaterReadiness({
    ...readyInputs,
    releaseWorkflow: readyInputs.releaseWorkflow.replace(
      "npm run tauri build -- --target universal-apple-darwin",
      "npm run tauri build -- --target ${{ matrix.target }}",
    ),
    requireEnabled: true,
  });

  assert.equal(result.ok, true, result.errors.join("\n"));
  assert.deepEqual(result.errors, []);
});
