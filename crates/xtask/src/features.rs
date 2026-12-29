//! Workspace feature and dependency isolation checks driven by `cargo metadata`
//! and `cargo tree`.

use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;
use std::process::Command;

use serde::Deserialize;

const DESKTOP_TARGETS: &[&str] = &[
    "x86_64-unknown-linux-gnu",
    "aarch64-apple-darwin",
    "x86_64-pc-windows-msvc",
    "all",
];

const APPLE_TARGETS: &[&str] = &[
    "aarch64-apple-ios",
    "aarch64-apple-ios-sim",
    "x86_64-apple-ios",
    "all",
];

const APPLE_CORE_FORBIDDEN_FEATURES: &[&str] = &[
    "search-index",
    "experimental-search",
    "x509-identity",
    "experimental-x509-identity-verification",
    "rust-x509-verifier-impl",
];

const NSE_FORBIDDEN_FEATURES: &[&str] = &[
    "x509-identity",
    "experimental-x509-identity-verification",
    "rust-x509-verifier-impl",
    "automatic-room-key-forwarding",
];

const NSE_FORBIDDEN_CRATES: &[&str] = &[
    "matrix-sdk-search",
    "tantivy",
    "matrix-sdk-qrcode",
    "pulldown-cmark",
    "synara-embeds",
    "synara-live-voice",
    "tokio-tungstenite",
];

const DESKTOP_FORBIDDEN_PROD_CRATES: &[&str] = &[
    "matrix-sdk",
    "matrix-sdk-ui",
    "matrix-sdk-crypto",
    "matrix-sdk-sqlite",
    "ruma",
];

const DESKTOP_REQUIRED_SDK_FEATURES: &[&str] = &[
    "sqlite",
    "bundled-sqlite",
    "rustls-aws-lc-rs",
    "markdown",
    "qrcode",
    "unstable-msc3814",
    "unstable-msc4426",
    "experimental-widgets",
    "experimental-search",
    "experimental-encrypted-state-events",
];

#[derive(Debug, Deserialize)]
pub struct CargoMetadata {
    pub packages: Vec<MetadataPackage>,
}

#[derive(Debug, Deserialize)]
pub struct MetadataPackage {
    pub name: String,
    pub features: BTreeMap<String, Vec<String>>,
    pub dependencies: Vec<MetadataDependency>,
}

#[derive(Debug, Deserialize)]
pub struct MetadataDependency {
    pub name: String,
    #[serde(default)]
    pub kind: Option<String>,
    #[serde(default)]
    pub uses_default_features: bool,
    #[serde(default)]
    pub features: Vec<String>,
}

pub fn load_metadata(manifest: &Path) -> Result<CargoMetadata, String> {
    let output = Command::new("cargo")
        .env("CARGO_TERM_COLOR", "never")
        .args([
            "metadata",
            "--format-version",
            "1",
            "--no-deps",
            "--locked",
            "--manifest-path",
        ])
        .arg(manifest)
        .output()
        .map_err(|e| format!("failed to run cargo metadata: {e}"))?;
    if !output.status.success() {
        return Err(format!(
            "cargo metadata failed: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        ));
    }
    serde_json::from_slice(&output.stdout)
        .map_err(|e| format!("failed to parse cargo metadata JSON: {e}"))
}

fn run_cargo_tree(manifest: &Path, args: &[&str]) -> Result<String, String> {
    let output = Command::new("cargo")
        .env("CARGO_TERM_COLOR", "never")
        .args(["tree", "--locked", "--manifest-path"])
        .arg(manifest)
        .args(args)
        .output()
        .map_err(|e| format!("failed to run cargo tree: {e}"))?;
    if !output.status.success() {
        return Err(format!(
            "cargo tree {:?} failed: {}",
            args,
            String::from_utf8_lossy(&output.stderr).trim()
        ));
    }
    Ok(String::from_utf8_lossy(&output.stdout).into_owned())
}

pub fn parse_tree_features(stdout: &str) -> BTreeMap<String, BTreeSet<String>> {
    let mut packages: BTreeMap<String, BTreeSet<String>> = BTreeMap::new();
    for line in stdout.lines() {
        let Some((head, tail)) = line.split_once(" [") else {
            continue;
        };
        let Some(bracket_end) = tail.find(']') else {
            continue;
        };
        let mut head_parts = head.split_whitespace();
        let Some(pkg) = head_parts.next() else {
            continue;
        };
        let Some(ver) = head_parts.next() else {
            continue;
        };
        if !ver.starts_with('v') {
            continue;
        }
        let features = packages.entry(pkg.to_owned()).or_default();
        for feat in tail[..bracket_end].split(',').filter(|s| !s.is_empty()) {
            features.insert(feat.to_owned());
        }
    }
    packages
}

pub fn validate_manifest_metadata(meta: &CargoMetadata) -> Result<(), String> {
    let core = meta
        .packages
        .iter()
        .find(|p| p.name == "synara-core")
        .ok_or_else(|| "workspace metadata missing synara-core".to_owned())?;
    let nse = meta
        .packages
        .iter()
        .find(|p| p.name == "synara-nse-core")
        .ok_or_else(|| "workspace metadata missing synara-nse-core".to_owned())?;

    if core.features.get("default").map(Vec::as_slice) != Some(&["full-uniffi".to_owned()][..]) {
        return Err("synara-core default feature must be strictly [\"full-uniffi\"]".to_owned());
    }
    if core.features.get("nse-preview").map(Vec::as_slice) != Some(&[][..]) {
        return Err("synara-core nse-preview feature must remain empty".to_owned());
    }
    let full_uniffi = core
        .features
        .get("full-uniffi")
        .ok_or_else(|| "synara-core missing full-uniffi feature".to_owned())?;
    if !full_uniffi.iter().any(|f| f == "full-app")
        || !full_uniffi.iter().any(|f| f == "dep:uniffi")
    {
        return Err("synara-core full-uniffi must enable full-app and dep:uniffi".to_owned());
    }
    for (feat_name, deps) in &core.features {
        if deps
            .iter()
            .any(|d| d.contains("automatic-room-key-forwarding"))
        {
            return Err(format!(
                "synara-core feature {feat_name} must not enable automatic-room-key-forwarding"
            ));
        }
    }
    if let Some(nse_deps) = core.features.get("nse-preview") {
        for forbidden in [
            "synara-embeds",
            "synara-live-voice",
            "search-index",
            "x509-identity",
        ] {
            if nse_deps.iter().any(|d| d.contains(forbidden)) {
                return Err(format!(
                    "synara-core nse-preview must not depend on {forbidden}"
                ));
            }
        }
    }

    let nse_core_deps: Vec<_> = nse
        .dependencies
        .iter()
        .filter(|d| d.name == "synara-core" && d.kind.as_deref() != Some("dev"))
        .collect();
    if nse_core_deps.is_empty() {
        return Err("synara-nse-core must depend on synara-core".to_owned());
    }
    for nse_core_dep in nse_core_deps {
        if nse_core_dep.uses_default_features {
            return Err(
                "synara-nse-core must set default-features = false on synara-core".to_owned(),
            );
        }
        if nse_core_dep.features != vec!["nse-preview".to_owned()] {
            return Err(format!(
                "synara-nse-core must enable only [\"nse-preview\"] on synara-core, got {:?}",
                nse_core_dep.features
            ));
        }
    }
    for dep in &nse.dependencies {
        if NSE_FORBIDDEN_CRATES.contains(&dep.name.as_str()) {
            return Err(format!("synara-nse-core must not depend on {}", dep.name));
        }
    }
    for feat in NSE_FORBIDDEN_FEATURES {
        if nse.features.contains_key(*feat) {
            return Err(format!("synara-nse-core must not define feature {feat}"));
        }
    }
    for feat in ["search-index", "x509-identity"] {
        if nse.features.contains_key(feat) {
            return Err(format!("synara-nse-core must not define feature {feat}"));
        }
    }
    let desktop = meta
        .packages
        .iter()
        .find(|p| p.name == "synara")
        .ok_or_else(|| "workspace metadata missing synara".to_owned())?;
    for dep in &desktop.dependencies {
        if dep.kind.as_deref() != Some("dev")
            && DESKTOP_FORBIDDEN_PROD_CRATES.contains(&dep.name.as_str())
        {
            return Err(format!(
                "desktop package synara must not have a normal/build dependency on {}",
                dep.name
            ));
        }
    }
    Ok(())
}

pub fn check_desktop_graph(
    packages: &BTreeMap<String, BTreeSet<String>>,
    target: &str,
) -> Result<(), String> {
    if packages
        .get("synara-core")
        .is_some_and(|f| f.contains("full-uniffi"))
        || packages
            .keys()
            .any(|name| name == "uniffi" || name.starts_with("uniffi_"))
    {
        return Err(format!(
            "Desktop must not compile Apple UniFFI runtime or scaffolding ({target})"
        ));
    }
    let core_features = packages.get("synara-core");
    if !core_features.is_some_and(|f| f.contains("full-app")) {
        return Err(format!(
            "Desktop must retain full application owners ({target})"
        ));
    }
    if !core_features.is_some_and(|f| f.contains("search-index")) {
        return Err(format!(
            "Desktop must retain search-index on synara-core ({target})"
        ));
    }
    let sdk_features = packages
        .get("matrix-sdk")
        .ok_or_else(|| format!("Desktop graph missing matrix-sdk ({target})"))?;
    for feat in DESKTOP_REQUIRED_SDK_FEATURES {
        if !sdk_features.contains(*feat) {
            return Err(format!(
                "Desktop matrix-sdk must retain feature {feat} ({target})"
            ));
        }
    }
    for sdk in ["matrix-sdk", "matrix-sdk-crypto"] {
        if packages
            .get(sdk)
            .is_some_and(|f| f.contains("automatic-room-key-forwarding"))
        {
            return Err(format!(
                "Desktop must not compile automatic room-key forwarding ({target})"
            ));
        }
    }
    Ok(())
}

pub fn check_apple_core_graph(
    packages: &BTreeMap<String, BTreeSet<String>>,
    target: &str,
) -> Result<(), String> {
    if packages.contains_key("matrix-sdk-search")
        || packages.contains_key("tantivy")
        || packages.values().any(|feats| {
            feats
                .iter()
                .any(|f| APPLE_CORE_FORBIDDEN_FEATURES.contains(&f.as_str()))
        })
    {
        return Err(format!(
            "Apple full Core must not compile desktop search or X.509 dependencies ({target})"
        ));
    }
    if !packages.contains_key("uniffi") {
        return Err(format!("Apple full Core must retain UniFFI ({target})"));
    }
    for sdk in ["matrix-sdk", "matrix-sdk-crypto"] {
        if packages
            .get(sdk)
            .is_some_and(|f| f.contains("automatic-room-key-forwarding"))
        {
            return Err(format!(
                "Apple full Core must not compile automatic room-key forwarding ({target})"
            ));
        }
    }
    Ok(())
}

pub fn check_nse_graphs(
    inverse_stdout: &str,
    forward_stdout: &str,
    crate_tree_stdout: &str,
    target: &str,
) -> Result<(), String> {
    for forbidden in [
        "synara-core feature \"full-uniffi\"",
        "synara-core feature \"room-key-forwarding\"",
        "synara-core feature \"full-app\"",
        "synara-core feature \"search-index\"",
    ] {
        if inverse_stdout.contains(forbidden) {
            return Err(format!(
                "SynaraNseCore must not enable {forbidden} ({target})"
            ));
        }
    }

    let forward_pkgs = parse_tree_features(forward_stdout);
    let effective: BTreeSet<&str> = forward_pkgs
        .values()
        .flat_map(|set| set.iter().map(String::as_str))
        .collect();
    for feat in NSE_FORBIDDEN_FEATURES {
        let needle = format!("feature \"{feat}\"");
        if forward_stdout.contains(&needle) || effective.contains(feat) {
            return Err(format!(
                "SynaraNseCore must not enable forbidden feature {feat} ({target})"
            ));
        }
    }
    for leaked in NSE_FORBIDDEN_CRATES {
        if crate_tree_stdout.contains(leaked) {
            return Err(format!("SynaraNseCore must not pull {leaked} on {target}"));
        }
    }
    Ok(())
}

pub fn check_all(manifest: &Path) -> Result<(), String> {
    let meta = load_metadata(manifest)?;
    validate_manifest_metadata(&meta)?;

    for target in DESKTOP_TARGETS {
        let out = run_cargo_tree(
            manifest,
            &[
                "-e",
                "normal,build",
                "--prefix",
                "none",
                "--format",
                "{p} [{f}]",
                "-p",
                "synara",
                "--target",
                target,
            ],
        )?;
        let pkgs = parse_tree_features(&out);
        check_desktop_graph(&pkgs, target)?;
    }

    for target in APPLE_TARGETS {
        let out = run_cargo_tree(
            manifest,
            &[
                "-e",
                "normal,build",
                "--prefix",
                "none",
                "--format",
                "{p} [{f}]",
                "-p",
                "synara-core",
                "--no-default-features",
                "--features",
                "full-uniffi",
                "--target",
                target,
            ],
        )?;
        let pkgs = parse_tree_features(&out);
        check_apple_core_graph(&pkgs, target)?;

        let inverse = run_cargo_tree(
            manifest,
            &[
                "-p",
                "synara-nse-core",
                "-e",
                "normal,build,features",
                "-i",
                "synara-core",
                "--target",
                target,
            ],
        )?;
        let forward = run_cargo_tree(
            manifest,
            &[
                "-p",
                "synara-nse-core",
                "-e",
                "normal,build,features",
                "--prefix",
                "none",
                "--format",
                "{p} [{f}]",
                "--target",
                target,
            ],
        )?;
        let plain = run_cargo_tree(
            manifest,
            &[
                "-p",
                "synara-nse-core",
                "-e",
                "normal,build",
                "--target",
                target,
            ],
        )?;
        check_nse_graphs(&inverse, &forward, &plain, target)?;
    }

    println!("[xtask] feature and NSE dependency isolation passed.");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_tree_features_handles_multiple_crates_and_dedup_stars() {
        let sample = "\
synara-core v0.1.0 (/repo/crates/synara-core) [full-app,full-uniffi]
uniffi v0.33.0 [tokio] (*)
matrix-sdk v0.21.0 [e2e-encryption]
";
        let pkgs = parse_tree_features(sample);
        assert!(pkgs["synara-core"].contains("full-app"));
        assert!(pkgs["uniffi"].contains("tokio"));
        assert!(pkgs["matrix-sdk"].contains("e2e-encryption"));
    }

    #[test]
    fn desktop_graph_rejects_uniffi_and_requires_full_app() {
        let mut ok = BTreeMap::new();
        ok.insert(
            "synara-core".to_owned(),
            BTreeSet::from(["full-app".to_owned(), "search-index".to_owned()]),
        );
        ok.insert(
            "matrix-sdk".to_owned(),
            DESKTOP_REQUIRED_SDK_FEATURES
                .iter()
                .map(|s| (*s).to_owned())
                .collect(),
        );
        assert!(check_desktop_graph(&ok, "all").is_ok());

        let mut bad_uniffi = ok.clone();
        bad_uniffi.insert("uniffi_core".to_owned(), BTreeSet::new());
        assert!(check_desktop_graph(&bad_uniffi, "all").is_err());

        let mut missing_full = ok.clone();
        missing_full.insert("synara-core".to_owned(), BTreeSet::new());
        assert!(check_desktop_graph(&missing_full, "all").is_err());

        let mut missing_search = ok.clone();
        missing_search.insert(
            "synara-core".to_owned(),
            BTreeSet::from(["full-app".to_owned()]),
        );
        assert!(check_desktop_graph(&missing_search, "all").is_err());

        let mut missing_sdk_feat = ok.clone();
        missing_sdk_feat
            .get_mut("matrix-sdk")
            .unwrap()
            .remove("experimental-widgets");
        assert!(check_desktop_graph(&missing_sdk_feat, "all").is_err());
    }

    #[test]
    fn apple_core_and_nse_graphs_reject_leaks() {
        let mut apple = BTreeMap::new();
        apple.insert("uniffi".to_owned(), BTreeSet::new());
        apple.insert(
            "synara-core".to_owned(),
            BTreeSet::from(["full-uniffi".to_owned()]),
        );
        assert!(check_apple_core_graph(&apple, "aarch64-apple-ios").is_ok());

        let mut bad_apple = apple.clone();
        bad_apple.insert("tantivy".to_owned(), BTreeSet::new());
        assert!(check_apple_core_graph(&bad_apple, "aarch64-apple-ios").is_err());

        assert!(check_nse_graphs(
            "synara-core v0.1.0",
            "synara-nse-core v0.1.0 [default]",
            "synara-nse-core v0.1.0\n└── synara-core v0.1.0",
            "aarch64-apple-ios"
        )
        .is_ok());
        assert!(check_nse_graphs("", "", "synara-embeds v0.1.0", "aarch64-apple-ios").is_err());
        assert!(check_nse_graphs("", "", "synara-live-voice v0.1.0", "aarch64-apple-ios").is_err());
        assert!(check_nse_graphs(
            "",
            "matrix-sdk v0.21.0 [automatic-room-key-forwarding]",
            "",
            "aarch64-apple-ios"
        )
        .is_err());
        // Prefix-free transitive line (as produced by `cargo tree --prefix none`)
        // must be parsed and rejected.
        assert!(check_nse_graphs(
            "",
            "synara-nse-core v0.1.0 [default]\nsome-dep v1.0.0 [x509-identity]",
            "",
            "aarch64-apple-ios"
        )
        .is_err());
        // Indented tree rows are intentionally not relied upon when `--prefix none` is used.
        let parsed = parse_tree_features(
            "synara-nse-core v0.1.0 [default]\nsynara-core v0.1.0 [nse-preview]\n└── ignored v0.1.0 [search-index]",
        );
        assert!(parsed.contains_key("synara-core"));
        assert!(!parsed.contains_key("ignored"));
    }

    #[test]
    fn manifest_metadata_rejects_second_target_specific_nse_core_dep() {
        let meta = CargoMetadata {
            packages: vec![
                MetadataPackage {
                    name: "synara-core".to_owned(),
                    features: BTreeMap::from([
                        ("default".to_owned(), vec!["full-uniffi".to_owned()]),
                        (
                            "full-uniffi".to_owned(),
                            vec!["full-app".to_owned(), "dep:uniffi".to_owned()],
                        ),
                        ("nse-preview".to_owned(), vec![]),
                    ]),
                    dependencies: vec![],
                },
                MetadataPackage {
                    name: "synara-nse-core".to_owned(),
                    features: BTreeMap::new(),
                    dependencies: vec![
                        MetadataDependency {
                            name: "synara-core".to_owned(),
                            kind: None,
                            uses_default_features: false,
                            features: vec!["nse-preview".to_owned()],
                        },
                        MetadataDependency {
                            name: "synara-core".to_owned(),
                            kind: None,
                            uses_default_features: false,
                            features: vec!["full-app".to_owned()],
                        },
                    ],
                },
                MetadataPackage {
                    name: "synara".to_owned(),
                    features: BTreeMap::new(),
                    dependencies: vec![],
                },
            ],
        };
        assert!(validate_manifest_metadata(&meta).is_err());
    }

    #[test]
    fn manifest_metadata_rejects_desktop_normal_matrix_sdk_dep_but_allows_dev() {
        let base_meta = |crate_name: &str, kind: Option<&str>, include_desktop: bool| {
            let mut packages = vec![
                MetadataPackage {
                    name: "synara-core".to_owned(),
                    features: BTreeMap::from([
                        ("default".to_owned(), vec!["full-uniffi".to_owned()]),
                        (
                            "full-uniffi".to_owned(),
                            vec!["full-app".to_owned(), "dep:uniffi".to_owned()],
                        ),
                        ("nse-preview".to_owned(), vec![]),
                    ]),
                    dependencies: vec![],
                },
                MetadataPackage {
                    name: "synara-nse-core".to_owned(),
                    features: BTreeMap::new(),
                    dependencies: vec![MetadataDependency {
                        name: "synara-core".to_owned(),
                        kind: None,
                        uses_default_features: false,
                        features: vec!["nse-preview".to_owned()],
                    }],
                },
            ];
            if include_desktop {
                packages.push(MetadataPackage {
                    name: "synara".to_owned(),
                    features: BTreeMap::new(),
                    dependencies: vec![MetadataDependency {
                        name: crate_name.to_owned(),
                        kind: kind.map(str::to_owned),
                        uses_default_features: false,
                        features: vec![],
                    }],
                });
            }
            CargoMetadata { packages }
        };

        assert!(validate_manifest_metadata(&base_meta("matrix-sdk", None, false)).is_err());
        for crate_name in DESKTOP_FORBIDDEN_PROD_CRATES {
            assert!(validate_manifest_metadata(&base_meta(crate_name, None, true)).is_err());
            assert!(
                validate_manifest_metadata(&base_meta(crate_name, Some("build"), true)).is_err()
            );
            assert!(validate_manifest_metadata(&base_meta(crate_name, Some("dev"), true)).is_ok());
        }
    }
}
