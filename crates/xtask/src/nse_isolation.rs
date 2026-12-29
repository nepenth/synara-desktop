//! Static isolation checks for `synara-nse-core`, its Swift API golden,
//! `NotificationService.swift`, generators, symbol reader, and CI/release workflows.

use std::fs;
use std::path::Path;
use std::process::Command;

use crate::features::{load_metadata, validate_manifest_metadata};

fn read(root: &Path, rel: &str) -> Result<String, String> {
    fs::read_to_string(root.join(rel)).map_err(|e| format!("failed to read {rel}: {e}"))
}

fn require_text(haystack: &str, needle: &str, label: &str) -> Result<(), String> {
    if !haystack.contains(needle) {
        return Err(format!("missing {label}: {needle}"));
    }
    Ok(())
}

fn forbid_text(haystack: &str, needle: &str, label: &str) -> Result<(), String> {
    if haystack.contains(needle) {
        return Err(format!("forbidden {label}: {needle}"));
    }
    Ok(())
}

fn bash_syntax_check(root: &Path, rel: &str) -> Result<(), String> {
    let output = Command::new("bash")
        .arg("-n")
        .arg(root.join(rel))
        .output()
        .map_err(|e| format!("failed to invoke bash -n on {rel}: {e}"))?;
    if !output.status.success() {
        return Err(format!(
            "shell syntax check failed for {rel}: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        ));
    }
    Ok(())
}

pub fn check_nse_swift_api(api: &str) -> Result<(), String> {
    require_text(
        api,
        "open class NsePreviewRequest",
        "cancelable NSE request class",
    )?;
    require_text(
        api,
        "open func resolve() async throws -> NsePreviewDto",
        "one-shot NSE resolve method",
    )?;
    require_text(api, "open func cancel()", "prompt NSE cancel method")?;
    require_text(
        api,
        "func get(key: String) throws -> Data?",
        "read-only secret vault callback",
    )?;
    for forbidden in [
        " put(",
        " delete(",
        "closeReadOnlyStore",
        "class NseCore",
        "protocol NseCore",
    ] {
        forbid_text(api, forbidden, "NSE API capability")?;
    }
    let async_count = api
        .lines()
        .filter(|line| {
            let trimmed = line.trim_start();
            (trimmed.starts_with("open func ") || trimmed.starts_with("public func "))
                && trimmed.contains(" async ")
        })
        .count();
    if async_count != 1 {
        return Err(format!(
            "NSE Swift API must expose exactly one async method, found {async_count}"
        ));
    }
    Ok(())
}

pub fn check_apple_toolchain_llvm(workflow_name: &str, yaml: &str) -> Result<(), String> {
    let marker = "      - name: Install Rust 1.96 and Apple targets\n";
    let mut found = 0usize;
    let mut rest = yaml;
    while let Some(idx) = rest.find(marker) {
        found += 1;
        let after = &rest[idx + marker.len()..];
        let mut step_lines = Vec::new();
        for line in after.lines() {
            if line.starts_with("      - name:")
                || (!line.is_empty() && !line.starts_with("        "))
            {
                break;
            }
            step_lines.push(line);
        }
        let has_llvm = step_lines.iter().any(|line| {
            let t = line.trim_start();
            t.starts_with("components:") && t.contains("llvm-tools-preview")
        });
        if !has_llvm {
            return Err(format!(
                "{workflow_name} Apple toolchain step is missing llvm-tools-preview"
            ));
        }
        rest = after;
    }
    if found == 0 {
        return Err(format!(
            "{workflow_name} has no Apple generator toolchain entrypoint"
        ));
    }
    Ok(())
}

pub fn check(root: &Path) -> Result<(), String> {
    let meta = load_metadata(&root.join("Cargo.toml"))?;
    validate_manifest_metadata(&meta)?;

    let workspace = read(root, "Cargo.toml")?;
    let nse_api = read(
        root,
        "synara-ios/SynaraCore/api/synara_nse_core.swift-api.txt",
    )?;
    let nse_rust = read(root, "crates/synara-nse-core/src/lib.rs")?;
    let generator = read(root, "scripts/generate-synara-nse-core-swift.sh")?;
    let archive_exports = read(root, "scripts/check-synara-nse-core-archive-exports.sh")?;
    let symbol_reader = read(root, "scripts/lib/rust-llvm-symbols.sh")?;
    let notification_service = read(
        root,
        "synara-ios/SynaraNotificationService/NotificationService.swift",
    )?;
    let project = read(root, "synara-ios/project.yml")?;
    let publication = read(root, "scripts/lib/publish-generated-apple-pair.sh")?;
    let ci_workflow = read(root, ".github/workflows/ci.yml")?;
    let release_workflow = read(root, ".github/workflows/release.yml")?;
    let ios_ci_build = read(root, "synara-ios/scripts/ci-build.sh")?;

    bash_syntax_check(root, "scripts/generate-synara-nse-core-swift.sh")?;
    bash_syntax_check(root, "scripts/check-synara-nse-core-archive-exports.sh")?;

    require_text(&workspace, "[profile.nse-release]", "NSE size profile")?;
    require_text(&workspace, "lto = \"fat\"", "NSE cross-crate LTO")?;
    check_nse_swift_api(&nse_api)?;
    forbid_text(
        &nse_rust,
        "synara_core::SharedCore",
        "full application owner in NSE Rust boundary",
    )?;
    require_text(
        &generator,
        "--package synara-nse-core --lib --crate-type staticlib",
        "explicit NSE static archive",
    )?;
    require_text(
        &generator,
        "--profile \"$rust_profile\"",
        "NSE-specific Cargo profile",
    )?;
    require_text(
        &generator,
        "headers_tmp=\"$headers_root/synara_nse_coreFFI\"",
        "namespaced NSE C module",
    )?;
    require_text(
        &generator,
        "simulator-arm64",
        "bounded simulator generation mode",
    )?;
    require_text(
        &generator,
        "SYNARA_NSE_CORE_APPLE_SPACE_BOUNDED",
        "space-bounded NSE build mode",
    )?;
    require_text(
        &generator,
        "\"$publication_helper\"",
        "shared artifact publication",
    )?;
    require_text(
        &publication,
        "publication_state=\"publishing\"",
        "transactional publication state",
    )?;
    require_text(
        &publication,
        "publication_state=\"committed\"",
        "coherent pair commit point",
    )?;
    require_text(
        &notification_service,
        "import SynaraNseCore",
        "NSE-only Swift import",
    )?;
    require_text(
        &notification_service,
        "request.cancel()",
        "NSE deadline cancellation",
    )?;
    forbid_text(
        &notification_service,
        "import SynaraCore",
        "full Core import in NSE",
    )?;
    require_text(
        &project,
        "package: SynaraNseCore",
        "NSE-only package dependency",
    )?;
    require_text(
        &ios_ci_build,
        "node \"$repo_root/scripts/check-synara-nse-core-production-features.mjs\"",
        "NSE production feature CI invocation",
    )?;
    require_text(
        &ios_ci_build,
        "\"$nse_archive_checker\" \"${nse_archives[@]}\"",
        "NSE archive export CI invocation",
    )?;
    require_text(
        &symbol_reader,
        "uniffi_synara_core_",
        "NSE full-Core export rejection",
    )?;
    require_text(
        &symbol_reader,
        "_uniffi_synara_nse_core_fn_method_nsepreviewrequest_resolve",
        "positive NSE ABI export",
    )?;
    require_text(
        &symbol_reader,
        "LLVM version mismatch",
        "matching selected Rust decoder",
    )?;
    require_text(
        &archive_exports,
        "inspect_nse_apple_symbols \"$archive\" 1",
        "mandatory archive positive readback",
    )?;
    let combined_sym = format!("{archive_exports}\n{symbol_reader}");
    if combined_sym.contains("grep -a") || combined_sym.contains("nm_cannot_read") {
        return Err("NSE isolation cannot fall back to raw byte inspection".to_owned());
    }
    require_text(
        &generator,
        "target_build_dir=\"$work_dir/cargo-target-$target\"",
        "isolated NSE target build dir",
    )?;
    require_text(
        &generator,
        "remove_bounded_target_dir \"$target_build_dir\"",
        "bounded NSE target cleanup",
    )?;
    let prod_features = read(
        root,
        "scripts/check-synara-nse-core-production-features.mjs",
    )?;
    for required in [
        "aarch64-apple-ios",
        "aarch64-apple-ios-sim",
        "x86_64-apple-ios",
        "automatic-room-key-forwarding",
        "matrix-sdk-search",
        "tantivy",
        "x509-identity",
        "rust-x509-verifier-impl",
        "synara-embeds",
        "synara-live-voice",
        "tokio-tungstenite",
    ] {
        require_text(&prod_features, required, "NSE production-feature pin")?;
    }
    check_apple_toolchain_llvm("CI", &ci_workflow)?;
    check_apple_toolchain_llvm("release", &release_workflow)?;

    println!("[xtask] Synara NSE Core isolation checks passed.");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nse_swift_api_allows_single_async_and_rejects_write_or_extra_async() {
        let valid = "\
open class NsePreviewRequest: NsePreviewRequestProtocol, @unchecked Sendable
  open func cancel()
  open func resolve() async throws -> NsePreviewDto
public protocol NseSecretVault: AnyObject, Sendable
  func get(key: String) throws -> Data?
";
        assert!(check_nse_swift_api(valid).is_ok());

        let extra_async = format!("{valid}\n  open func extra() async -> Bool\n");
        assert!(check_nse_swift_api(&extra_async).is_err());

        let with_put = format!("{valid}\n  func put(key: String, val: Data)\n");
        assert!(check_nse_swift_api(&with_put).is_err());
    }

    #[test]
    fn apple_toolchain_check_requires_llvm_tools_preview() {
        let ok = "\
jobs:
  ios:
    steps:
      - name: Install Rust 1.96 and Apple targets
        uses: dtolnay/rust-toolchain@abc
        with:
          toolchain: 1.96
          components: llvm-tools-preview
      - name: Next
";
        assert!(check_apple_toolchain_llvm("ok", ok).is_ok());

        let missing = ok.replace("components: llvm-tools-preview", "components: clippy");
        assert!(check_apple_toolchain_llvm("bad", &missing).is_err());
    }
}
