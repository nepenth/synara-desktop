//! Module-aware Swift/UniFFI scaffold and privacy boundary checks replacing
//! `scripts/check-synara-core-swift-scaffold.mjs`.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

const FORBIDDEN_DTO_FIELD_NAMES: &[&str] = &[
    "password",
    "passphrase",
    "secret",
    "token",
    "bytes",
    "path",
    "privateKey",
    "recoveryKey",
    "authorizationHeader",
    "dialUrl",
];

// Minimal explicit allowlist of intentional, audited sensitive-named wire fields.
const ALLOWED_SENSITIVE_DTO_FIELDS: &[(&str, &str)] = &[
    ("LiveVoiceDialRequest", "dialUrl"),
    ("LiveVoiceDialRequest", "authorizationHeader"),
    ("LiveVoiceTokenPullDto", "token"),
    ("SecretStorageSetupDto", "recoveryKey"),
    ("XPostTargetDto", "token"),
];

const RECOVERY_OPERATIONS: &[(&str, &str, &str, &str, &str)] = &[
    (
        "secret_storage_bootstrap",
        "secretStorageBootstrap",
        "passphrase",
        "SecretStorageSetupDto",
        "SessionStatusError",
    ),
    (
        "secret_storage_unlock",
        "secretStorageUnlock",
        "recoverySecret",
        "SecretStorageStatusDto",
        "SessionStatusError",
    ),
    (
        "secret_storage_reset",
        "secretStorageReset",
        "passphrase",
        "SecretStorageSetupDto",
        "SessionStatusError",
    ),
    (
        "backup_setup",
        "backupSetup",
        "passphrase",
        "BackupStatusDto",
        "LeftoverCommandError",
    ),
    (
        "cross_signing_setup_password",
        "crossSigningSetupPassword",
        "password",
        "CrossSigningSetupDto",
        "SessionStatusError",
    ),
    (
        "identity_reset_password",
        "identityResetPassword",
        "password",
        "IdentityResetStateDto",
        "SessionStatusError",
    ),
    (
        "backup_repair",
        "backupRepair",
        "recoverySecret",
        "BackupStatusDto",
        "LeftoverCommandError",
    ),
];

const FORBIDDEN_SHARED_CORE_EXPORTS: &[&str] = &[
    "command(",
    "sendRawRoomEvent",
    "send_raw_room_event",
    "matrixLoginPassword",
    "matrix_login_password",
    "persistPlanted",
    "persist_planted",
    "attachTyping",
    "attach_typing",
    "matrixSendPoll",
    "matrix_send_poll",
    "matrixEditMessage",
    "matrix_edit_message",
    "matrixPollRespond",
    "matrix_poll_respond",
    "matrixTimelineEditText",
    "matrix_timeline_edit_text",
    "matrixTimelineRedact",
    "matrix_timeline_redact",
    "matrixTimelineReport",
    "matrix_timeline_report",
    "matrixTimelinePin",
    "matrix_timeline_pin",
    "matrixTimelineUnpin",
    "matrix_timeline_unpin",
    "matrixTimelinePollVote",
    "matrix_timeline_poll_vote",
    "matrixTimelineCallDecline",
    "matrix_timeline_call_decline",
    "matrixTimelineForwardText",
    "matrix_timeline_forward_text",
    "matrixTimelineForwardMedia",
    "matrix_timeline_forward_media",
    "matrixSessionSnapshot",
    "matrix_session_snapshot",
    "matrixSyncStatus",
    "matrix_sync_status",
    "matrixMediaConfig",
    "matrix_media_config",
    "matrixSecretStorageStatus",
    "matrix_secret_storage_status",
    "matrixBackupStatus",
    "matrix_backup_status",
    "matrixRoomKeyTransferStatus",
    "matrix_room_key_transfer_status",
    "matrixCrossSigningSetup",
    "matrix_cross_signing_setup",
    "matrixCryptoStatus",
    "matrix_crypto_status",
    "matrixCrossSigningStatus",
    "matrix_cross_signing_status",
    "setRoomJoinRule",
    "set_room_join_rule",
];

const SESSION_PROJECTION_FIELDS: &[&str] = &[
    "generation",
    "userId",
    "deviceId",
    "homeserverUrl",
    "lifecycle",
    "cryptoReady",
];

fn read(root: &Path, rel: &str) -> Result<String, String> {
    fs::read_to_string(root.join(rel)).map_err(|e| format!("failed to read {rel}: {e}"))
}

fn collect_files(dir: &Path, ext: &str, out: &mut Vec<PathBuf>) -> Result<(), String> {
    if !dir.exists() {
        return Ok(());
    }
    for entry in fs::read_dir(dir).map_err(|e| format!("failed to read {}: {e}", dir.display()))? {
        let entry = entry.map_err(|e| format!("dir entry error in {}: {e}", dir.display()))?;
        let path = entry.path();
        let ty = entry
            .file_type()
            .map_err(|e| format!("file_type error on {}: {e}", path.display()))?;
        if ty.is_dir() {
            collect_files(&path, ext, out)?;
        } else if path.extension().and_then(|s| s.to_str()) == Some(ext) {
            out.push(path);
        }
    }
    Ok(())
}

/// Remove Rust comments only while preserving string literal contents (used
/// when scanning for forbidden string tokens such as `"p4-s3b-store-key"`).
pub fn rust_comment_stripped(source: &str) -> Result<String, String> {
    let bytes = source.as_bytes();
    let mut out = String::with_capacity(source.len());
    let mut i = 0usize;
    let push_masked = |dst: &mut String, slice: &str| {
        for ch in slice.chars() {
            dst.push(if ch == '\n' { '\n' } else { ' ' });
        }
    };
    while i < bytes.len() {
        let rest = &source[i..];
        if rest.starts_with("//") {
            let end = rest.find('\n').map_or(source.len(), |off| i + off);
            push_masked(&mut out, &source[i..end]);
            i = end;
        } else if rest.starts_with("/*") {
            let mut depth = 1usize;
            let mut cur = i + 2;
            while cur < bytes.len() && depth > 0 {
                let tail = &source[cur..];
                if tail.starts_with("/*") {
                    depth += 1;
                    cur += 2;
                } else if tail.starts_with("*/") {
                    depth -= 1;
                    cur += 2;
                } else {
                    cur += tail.chars().next().unwrap().len_utf8();
                }
            }
            if depth != 0 {
                return Err("unterminated Rust block comment".to_owned());
            }
            push_masked(&mut out, &source[i..cur]);
            i = cur;
        } else if let Some(after_prefix) = rest
            .strip_prefix("br")
            .or_else(|| rest.strip_prefix('r'))
            .filter(|s| s.starts_with('#') || s.starts_with('"'))
        {
            let hashes = after_prefix.bytes().take_while(|&b| b == b'#').count();
            let prefix_len = rest.len() - after_prefix.len() + hashes;
            if after_prefix.as_bytes().get(hashes) == Some(&b'"') {
                let terminator = format!("\"{}", "#".repeat(hashes));
                let body_start = i + prefix_len + 1;
                let close = source[body_start..]
                    .find(&terminator)
                    .ok_or_else(|| "unterminated Rust raw string".to_owned())?;
                let end = body_start + close + terminator.len();
                out.push_str(&source[i..end]);
                i = end;
            } else {
                let ch = rest.chars().next().unwrap();
                out.push(ch);
                i += ch.len_utf8();
            }
        } else if bytes[i] == b'"' {
            let mut cur = i + 1;
            while cur < bytes.len() {
                if bytes[cur] == b'\\' {
                    let next = cur + 1;
                    if next < bytes.len() {
                        cur = next + source[next..].chars().next().unwrap().len_utf8();
                    } else {
                        cur = bytes.len();
                    }
                } else if bytes[cur] == b'"' {
                    cur += 1;
                    break;
                } else {
                    cur += source[cur..].chars().next().unwrap().len_utf8();
                }
            }
            out.push_str(&source[i..cur]);
            i = cur;
        } else {
            let ch = rest.chars().next().unwrap();
            out.push(ch);
            i += ch.len_utf8();
        }
    }
    Ok(out)
}

/// Remove Rust comments, raw strings, quoted strings, and char literals while
/// preserving line structure so documentation or test strings cannot trigger or
/// mask declarations.
pub fn rust_declaration_surface(source: &str) -> Result<String, String> {
    let bytes = source.as_bytes();
    let mut out = String::with_capacity(source.len());
    let mut i = 0usize;

    let push_masked = |dst: &mut String, slice: &str| {
        for ch in slice.chars() {
            if ch == '\n' {
                dst.push('\n');
            } else {
                dst.push(' ');
            }
        }
    };

    while i < bytes.len() {
        let rest = &source[i..];
        if rest.starts_with("//") {
            let end = rest.find('\n').map_or(source.len(), |off| i + off);
            push_masked(&mut out, &source[i..end]);
            i = end;
        } else if rest.starts_with("/*") {
            let mut depth = 1usize;
            let mut cur = i + 2;
            while cur < bytes.len() && depth > 0 {
                let tail = &source[cur..];
                if tail.starts_with("/*") {
                    depth += 1;
                    cur += 2;
                } else if tail.starts_with("*/") {
                    depth -= 1;
                    cur += 2;
                } else {
                    let ch = tail.chars().next().unwrap();
                    cur += ch.len_utf8();
                }
            }
            if depth != 0 {
                return Err("unterminated Rust block comment".to_owned());
            }
            push_masked(&mut out, &source[i..cur]);
            i = cur;
        } else if let Some(after_prefix) = rest
            .strip_prefix("br")
            .or_else(|| rest.strip_prefix('r'))
            .filter(|s| s.starts_with('#') || s.starts_with('"'))
        {
            let hashes = after_prefix.bytes().take_while(|&b| b == b'#').count();
            let prefix_len = rest.len() - after_prefix.len() + hashes;
            if after_prefix.as_bytes().get(hashes) == Some(&b'"') {
                let terminator = format!("\"{}", "#".repeat(hashes));
                let body_start = i + prefix_len + 1;
                let close = source[body_start..]
                    .find(&terminator)
                    .ok_or_else(|| "unterminated Rust raw string".to_owned())?;
                let end = body_start + close + terminator.len();
                push_masked(&mut out, &source[i..end]);
                i = end;
            } else {
                let ch = rest.chars().next().unwrap();
                out.push(ch);
                i += ch.len_utf8();
            }
        } else if bytes[i] == b'"' {
            let mut cur = i + 1;
            while cur < bytes.len() {
                if bytes[cur] == b'\\' {
                    let next = cur + 1;
                    if next < bytes.len() {
                        let ch = source[next..].chars().next().unwrap();
                        cur = next + ch.len_utf8();
                    } else {
                        cur = bytes.len();
                    }
                } else if bytes[cur] == b'"' {
                    cur += 1;
                    break;
                } else {
                    let ch = source[cur..].chars().next().unwrap();
                    cur += ch.len_utf8();
                }
            }
            push_masked(&mut out, &source[i..cur]);
            i = cur;
        } else if bytes[i] == b'\'' {
            // Distinguish char literals from lifetimes like `'a`.
            let after = &source[i + 1..];
            let char_len = if let Some(esc) = after.strip_prefix('\\') {
                let mut chars = esc.chars();
                let first = chars.next();
                match first {
                    Some('u') if esc.starts_with("u{") => esc.find('}').and_then(|end| {
                        let close = &esc[end + 1..];
                        close.starts_with('\'').then_some(1 + 1 + end + 2)
                    }),
                    Some('x') if esc.len() >= 4 && esc.as_bytes()[3] == b'\'' => Some(6),
                    Some(c) => {
                        let rest_after = &esc[c.len_utf8()..];
                        rest_after
                            .starts_with('\'')
                            .then_some(1 + 1 + c.len_utf8() + 1)
                    }
                    None => None,
                }
            } else if let Some(c) = after.chars().next() {
                let rest_after = &after[c.len_utf8()..];
                (c != '\n' && c != '\\' && rest_after.starts_with('\''))
                    .then_some(1 + c.len_utf8() + 1)
            } else {
                None
            };
            if let Some(len) = char_len {
                push_masked(&mut out, &source[i..i + len]);
                i += len;
            } else {
                out.push('\'');
                i += 1;
            }
        } else {
            let ch = rest.chars().next().unwrap();
            out.push(ch);
            i += ch.len_utf8();
        }
    }
    Ok(out)
}

fn cfg_is_test_only(expr: &str) -> bool {
    let trimmed = expr.trim();
    if trimmed == "test" {
        return true;
    }
    let Some(inner) = trimmed
        .strip_prefix("all(")
        .and_then(|s| s.strip_suffix(')'))
    else {
        return false;
    };
    let mut depth = 0usize;
    let mut start = 0usize;
    for (idx, ch) in inner.char_indices() {
        match ch {
            '(' => depth += 1,
            ')' => depth = depth.saturating_sub(1),
            ',' if depth == 0 => {
                if cfg_is_test_only(&inner[start..idx]) {
                    return true;
                }
                start = idx + 1;
            }
            _ => {}
        }
    }
    cfg_is_test_only(&inner[start..])
}

/// Remove `#[cfg(test)]` / `#[cfg(all(test, ...))]` items and `#![cfg(test)]`
/// inner-attributed files from a declaration-surfaced Rust source.
pub fn strip_cfg_test_items(surface: &str) -> String {
    let bytes = surface.as_bytes();
    let mut out = String::with_capacity(surface.len());
    let mut i = 0usize;

    while i < bytes.len() {
        let is_inner = surface[i..].starts_with("#![");
        let is_outer = !is_inner && surface[i..].starts_with("#[");
        if is_inner || is_outer {
            let prefix_len = if is_inner { 3 } else { 2 };
            let mut depth = 1usize;
            let mut cur = i + prefix_len;
            while cur < bytes.len() && depth > 0 {
                match bytes[cur] {
                    b'[' => depth += 1,
                    b']' => depth -= 1,
                    _ => {}
                }
                cur += 1;
            }
            let attr_inner: String = surface[i + prefix_len..cur.saturating_sub(1)]
                .chars()
                .filter(|c| !c.is_whitespace())
                .collect();
            let is_cfg_test = attr_inner
                .strip_prefix("cfg(")
                .and_then(|s| s.strip_suffix(')'))
                .is_some_and(cfg_is_test_only);
            if is_cfg_test {
                if is_inner {
                    // Inner `#![cfg(test)]` gates the entire file.
                    for ch in surface[i..].chars() {
                        out.push(if ch == '\n' { '\n' } else { ' ' });
                    }
                    break;
                }
                // Skip optional attributes and whitespace until `{` or `;`.
                let mut scan = cur;
                let mut brace_start = None;
                let mut semi_end = None;
                while scan < bytes.len() {
                    match bytes[scan] {
                        b'{' => {
                            brace_start = Some(scan);
                            break;
                        }
                        b';' => {
                            semi_end = Some(scan + 1);
                            break;
                        }
                        _ => scan += 1,
                    }
                }
                let end = if let Some(b_start) = brace_start {
                    let mut b_depth = 1usize;
                    let mut p = b_start + 1;
                    while p < bytes.len() && b_depth > 0 {
                        match bytes[p] {
                            b'{' => b_depth += 1,
                            b'}' => b_depth -= 1,
                            _ => {}
                        }
                        p += 1;
                    }
                    p
                } else {
                    semi_end.unwrap_or(cur)
                };
                for ch in surface[i..end].chars() {
                    out.push(if ch == '\n' { '\n' } else { ' ' });
                }
                i = end;
                continue;
            }
        }
        let ch = surface[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

/// Parse `public struct Name` -> list of `public var fieldName` fields from the
/// flattened UniFFI Swift API golden.
pub fn parse_swift_api_struct_fields(api: &str) -> BTreeMap<String, Vec<String>> {
    let mut structs: BTreeMap<String, Vec<String>> = BTreeMap::new();
    let mut current: Option<String> = None;
    for line in api.lines() {
        let trimmed = line.trim_end();
        if let Some(rest) = trimmed.strip_prefix("public struct ") {
            let name = rest
                .split([':', ' ', '{'])
                .next()
                .unwrap_or("")
                .trim()
                .trim_matches('`');
            if !name.is_empty() {
                current = Some(name.to_owned());
                structs.entry(name.to_owned()).or_default();
            }
            continue;
        }
        if !trimmed.starts_with(' ') && !trimmed.is_empty() {
            current = None;
            continue;
        }
        if let Some(struct_name) = &current {
            if let Some(after_var) = trimmed.trim_start().strip_prefix("public var ") {
                if let Some((field, _)) = after_var.split_once(':') {
                    let clean = field.trim().trim_matches('`');
                    structs
                        .entry(struct_name.clone())
                        .or_default()
                        .push(clean.to_owned());
                }
            }
        }
    }
    structs
}

pub fn check_dto_privacy(api: &str) -> Result<(), String> {
    let structs = parse_swift_api_struct_fields(api);
    let allowed: BTreeSet<(&str, &str)> = ALLOWED_SENSITIVE_DTO_FIELDS.iter().copied().collect();
    let mut violations = Vec::new();
    for (struct_name, fields) in &structs {
        for field in fields {
            if FORBIDDEN_DTO_FIELD_NAMES.contains(&field.as_str())
                && !allowed.contains(&(struct_name.as_str(), field.as_str()))
            {
                violations.push(format!("{struct_name}.{field}"));
            }
        }
    }
    if !violations.is_empty() {
        return Err(format!(
            "Swift API DTOs expose unexpected sensitive-named fields: {}",
            violations.join(", ")
        ));
    }

    let setup_fields = structs
        .get("SecretStorageSetupDto")
        .ok_or_else(|| "missing SecretStorageSetupDto in Swift API golden".to_owned())?;
    if setup_fields != &vec!["status".to_owned(), "recoveryKey".to_owned()] {
        return Err(format!(
            "SecretStorageSetupDto must expose only [status, recoveryKey], got {setup_fields:?}"
        ));
    }

    let cs_fields = structs
        .get("CrossSigningSetupDto")
        .ok_or_else(|| "missing CrossSigningSetupDto in Swift API golden".to_owned())?;
    if cs_fields
        != &vec![
            "sessionGeneration".to_owned(),
            "outcome".to_owned(),
            "readiness".to_owned(),
        ]
    {
        return Err(format!(
            "CrossSigningSetupDto must expose only [sessionGeneration, outcome, readiness], got {cs_fields:?}"
        ));
    }

    let projection_fields = structs
        .get("SessionProjection")
        .ok_or_else(|| "missing SessionProjection in Swift API golden".to_owned())?;
    if projection_fields
        .iter()
        .map(String::as_str)
        .collect::<Vec<_>>()
        != SESSION_PROJECTION_FIELDS
    {
        return Err(format!(
            "SessionProjection must expose exactly {SESSION_PROJECTION_FIELDS:?}, got {projection_fields:?}"
        ));
    }

    Ok(())
}

pub fn check_projection_mirror_swift(source: &str) -> Result<(), String> {
    let lines: Vec<&str> = source.lines().collect();
    let actor_line = lines
        .iter()
        .find(|l| {
            let t = l.trim();
            !t.starts_with("//") && t.contains("actor MatrixSessionProjectionMirror")
        })
        .ok_or_else(|| "missing actor MatrixSessionProjectionMirror".to_owned())?;
    let actor_trim = actor_line.trim_start();
    if actor_trim.starts_with("public ") || actor_trim.starts_with("open ") {
        return Err("MatrixSessionProjectionMirror must remain module-internal".to_owned());
    }
    let id_start = lines
        .iter()
        .position(|l| l.trim_start().starts_with("struct CoreSessionIdentity"))
        .ok_or_else(|| "missing struct CoreSessionIdentity".to_owned())?;
    let mut fields = Vec::new();
    for line in &lines[id_start + 1..] {
        let t = line.trim();
        if t.starts_with('}') {
            break;
        }
        if let Some(rest) = t.strip_prefix("let ") {
            if let Some((name, _)) = rest.split_once(':') {
                fields.push(name.trim());
            }
        }
    }
    if fields != vec!["userID", "deviceID", "homeserverURL"] {
        return Err(format!(
            "CoreSessionIdentity must expose exactly [userID, deviceID, homeserverURL], got {fields:?}"
        ));
    }
    Ok(())
}

pub fn check_typed_recovery_boundaries(api: &str, recovery_rust: &str) -> Result<(), String> {
    let surface = strip_cfg_test_items(&rust_declaration_surface(recovery_rust)?);
    let mut errors = Vec::new();
    for &(rust_fn, swift_fn, swift_arg, ret, err_type) in RECOVERY_OPERATIONS {
        let swift_sig = format!("open func {swift_fn}({swift_arg}: String) async throws -> {ret}");
        if !api.contains(&swift_sig) {
            errors.push(format!(
                "missing typed Swift recovery signature: {swift_sig}"
            ));
        }
        let rust_marker = format!("pub async fn {rust_fn}(");
        let body = surface
            .find(&rust_marker)
            .and_then(|start| {
                let end = surface[start..].find("\n    }")?;
                Some(&surface[start..start + end])
            })
            .unwrap_or("");
        let normalized: String = body.split_whitespace().collect::<Vec<_>>().join(" ");
        let expected_ret = format!("-> Result<{ret}, {err_type}>");
        if !normalized.contains(&expected_ret) {
            errors.push(format!("{rust_fn} must return {expected_ret}"));
        }
        let rust_arg = if swift_arg == "recoverySecret" {
            "recovery_secret"
        } else {
            swift_arg
        };
        if !body.contains(&format!("Zeroizing::new({rust_arg})")) {
            errors.push(format!("{rust_fn} must wrap {rust_arg} in Zeroizing::new"));
        }
        if !body.contains(&format!(".{rust_fn}(secret.as_str())")) {
            errors.push(format!(
                "{rust_fn} must call dedicated Core operation with secret.as_str()"
            ));
        }
        for forbidden in [
            ".command(",
            "serde_json::json!",
            "println!",
            "tracing::",
            "log::",
        ] {
            if body.contains(forbidden) {
                errors.push(format!("{rust_fn} must not contain {forbidden}"));
            }
        }
    }
    if errors.is_empty() {
        Ok(())
    } else {
        Err(errors.join("; "))
    }
}

pub fn check_swift_link_presentation(source: &str, file_label: &str) -> Result<(), String> {
    for line in source.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with("//") || trimmed.starts_with("///") || trimmed.starts_with('*') {
            continue;
        }
        let tokens: Vec<&str> = trimmed.split_whitespace().collect();
        let is_import = tokens.len() >= 2
            && tokens[0] == "import"
            && tokens[1].trim_end_matches(';').trim_end_matches('.') == "LinkPresentation";
        let has_lp_call = trimmed.find("LPMetadataProvider").is_some_and(|idx| {
            let after = trimmed[idx + "LPMetadataProvider".len()..].trim_start();
            after.starts_with('(')
        });
        if is_import || has_lp_call {
            return Err(format!(
                "{file_label} must not fetch link metadata with LinkPresentation; use SharedCore.linkPreview"
            ));
        }
    }
    Ok(())
}

pub fn check_swift_no_legacy_sdk(source: &str, file_label: &str) -> Result<(), String> {
    for (idx, line) in source.lines().enumerate() {
        if !line.contains("MatrixRustSDK") {
            continue;
        }
        let trimmed = line.trim();
        if trimmed.starts_with("//") || trimmed.starts_with("///") || trimmed.starts_with('*') {
            continue;
        }
        return Err(format!(
            "{file_label}:{} still references retired MatrixRustSDK: {trimmed}",
            idx + 1
        ));
    }
    Ok(())
}

pub fn check(root: &Path, skip_js_tests: bool) -> Result<(), String> {
    let api = read(root, "synara-ios/SynaraCore/api/synara_core.swift-api.txt")?;
    check_dto_privacy(&api)?;

    // Check required Core lifecycle exports in Swift API golden.
    for required in [
        "open class SharedCore:",
        "public protocol IosSecretVault:",
        "public struct SessionProjection:",
        "open class SessionProjectionCore:",
    ] {
        if !api.contains(required) {
            return Err(format!(
                "missing required Swift API declaration: {required}"
            ));
        }
    }
    let shared_core_section = api
        .find("open class SharedCore:")
        .map(|start| {
            let rest = &api[start..];
            let end = rest.find("\npublic ").unwrap_or(rest.len());
            &rest[..end]
        })
        .ok_or_else(|| "missing open class SharedCore: section".to_owned())?;
    for forbidden in FORBIDDEN_SHARED_CORE_EXPORTS {
        if shared_core_section.contains(forbidden) {
            return Err(format!(
                "SharedCore must not expose retired or generic symbol: {forbidden}"
            ));
        }
    }
    for forbidden in [
        "sendRawRoomEvent",
        "send_raw_room_event",
        "matrix_login_password",
        "persist_planted",
        "attach_typing",
    ] {
        if api.contains(forbidden) {
            return Err(format!(
                "retired FFI symbol must stay absent from Swift API: {forbidden}"
            ));
        }
    }

    // Check MatrixSessionProjectionMirror remains module-internal with 3-field identity.
    let mirror_swift = read(
        root,
        "synara-ios/Synara/Services/MatrixSessionProjectionMirror.swift",
    )?;
    check_projection_mirror_swift(&mirror_swift)?;

    // Module-aware scan of production Rust sources under shared_core_ffi / synara-types.
    let recovery_rs = read(root, "crates/synara-core/src/shared_core_ffi/recovery.rs")?;
    check_typed_recovery_boundaries(&api, &recovery_rs)?;

    let mut ffi_files = Vec::new();
    let shared_ffi_root = root.join("crates/synara-core/src/shared_core_ffi");
    if shared_ffi_root.exists() {
        collect_files(&shared_ffi_root, "rs", &mut ffi_files)?;
    }
    let shared_ffi_mod = root.join("crates/synara-core/src/shared_core_ffi.rs");
    if shared_ffi_mod.exists() {
        ffi_files.push(shared_ffi_mod);
    }
    for file in ffi_files {
        // `shared_core_ffi/tests.rs` is mounted under `#[cfg(test)] mod tests;`.
        if file.file_name().and_then(|s| s.to_str()) == Some("tests.rs") {
            continue;
        }
        let raw = fs::read_to_string(&file)
            .map_err(|e| format!("failed to read {}: {e}", file.display()))?;
        let surface = strip_cfg_test_items(&rust_comment_stripped(&raw)?);
        for forbidden in [
            "send_raw_room_event",
            "p4-s3b-store-key",
            "matrix_login_password",
        ] {
            if surface.contains(forbidden) {
                return Err(format!(
                    "{} must not contain retired FFI token {forbidden}",
                    file.display()
                ));
            }
        }
    }

    // ProjectionOnlyPlatform::media_config must stay closed and string-free inside its impl block.
    let projection_ffi = rust_declaration_surface(&read(
        root,
        "crates/synara-core/src/session_projection_ffi.rs",
    )?)?;
    let proj_start = projection_ffi
        .find("impl Platform for ProjectionOnlyPlatform {")
        .ok_or_else(|| "missing impl Platform for ProjectionOnlyPlatform".to_owned())?;
    let proj_end = projection_ffi[proj_start..]
        .find("\n}\n\nfn inert_platform_error")
        .map(|off| proj_start + off)
        .ok_or_else(|| "missing end of impl Platform for ProjectionOnlyPlatform".to_owned())?;
    let proj_impl_norm: String = projection_ffi[proj_start..proj_end]
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    let expected_media_config =
        "fn media_config(&self) -> MediaConfigFuture<'_> { Box::pin(async { Err(PlatformMediaConfigError::NoSession) }) }";
    if !proj_impl_norm.contains(expected_media_config) {
        return Err(
            "ProjectionOnlyPlatform::media_config must implement the exact closed PlatformMediaConfigError::NoSession future"
                .to_owned(),
        );
    }

    // iOS Swift security & retirement scans.
    for target in ["Synara", "SynaraNotificationService", "SynaraShared"] {
        let mut files = Vec::new();
        collect_files(&root.join("synara-ios").join(target), "swift", &mut files)?;
        for file in files {
            let src = fs::read_to_string(&file)
                .map_err(|e| format!("failed to read {}: {e}", file.display()))?;
            let rel = file
                .strip_prefix(root)
                .unwrap_or(&file)
                .display()
                .to_string();
            check_swift_link_presentation(&src, &rel)?;
            if target == "Synara" {
                check_swift_no_legacy_sdk(&src, &rel)?;
            }
        }
    }

    // Package, generator, publication, and CI wiring invariants.
    let pkg = read(root, "synara-ios/SynaraCore/Package.swift")?;
    let gitignore = read(root, "synara-ios/SynaraCore/.gitignore")?;
    let generator = read(root, "scripts/generate-synara-core-swift.sh")?;
    let publication = read(root, "scripts/lib/publish-generated-apple-pair.sh")?;
    let ci_build = read(root, "synara-ios/scripts/ci-build.sh")?;
    let ci_workflow = read(root, ".github/workflows/ci.yml")?;

    let bash_ok = Command::new("bash")
        .arg("-n")
        .arg(root.join("scripts/generate-synara-core-swift.sh"))
        .output()
        .map_err(|e| format!("failed to run bash -n on generate-synara-core-swift.sh: {e}"))?;
    if !bash_ok.status.success() {
        return Err(format!(
            "generate-synara-core-swift.sh syntax failed: {}",
            String::from_utf8_lossy(&bash_ok.stderr).trim()
        ));
    }

    for (text, needle, label) in [
        (&pkg, "name: \"SynaraCore\"", "Swift package name"),
        (
            &pkg,
            "name: \"synara_coreFFI\"",
            "generated C FFI binary target",
        ),
        (&pkg, ".binaryTarget(", "binary target declaration"),
        (
            &pkg,
            "path: \"Artifacts/SynaraCore.xcframework\"",
            "XCFramework path",
        ),
        (
            &pkg,
            "dependencies: [\"synara_coreFFI\"]",
            "Swift-to-FFI dependency",
        ),
        (
            &gitignore,
            "/Sources/SynaraCore/Generated/*.swift",
            "generated Swift gitignore",
        ),
        (
            &gitignore,
            "/Sources/synara_coreFFI/include/*",
            "generated header gitignore",
        ),
        (&gitignore, "/Artifacts/", "generated XCFramework gitignore"),
        (&gitignore, "/.build/", "Swift build product gitignore"),
        (
            &generator,
            "[[ \"$(uname -s)\" != \"Darwin\" ]]",
            "non-Apple guard",
        ),
        (
            &generator,
            "cargo rustc --locked --release --package synara-core --lib --crate-type staticlib",
            "locked staticlib build",
        ),
        (
            &generator,
            "xcrun lipo -create",
            "combined simulator library",
        ),
        (
            &generator,
            "SYNARA_CORE_APPLE_SPACE_BOUNDED",
            "space-bounded build mode",
        ),
        (
            &generator,
            "refusing to remove non-generator target directory",
            "bounded cleanup guard",
        ),
        (
            &generator,
            "cargo run --locked --package synara-core-bindgen",
            "locked bindgen invocation",
        ),
        (
            &generator,
            "xcodebuild -create-xcframework",
            "XCFramework assembly",
        ),
        (
            &generator,
            "publish-generated-apple-pair.sh",
            "Apple pair publication helper",
        ),
        (
            &publication,
            "publication_state=\"publishing\"",
            "transactional publication state",
        ),
        (
            &publication,
            "publication_state=\"committed\"",
            "coherent pair commit point",
        ),
        (
            &ci_build,
            "cargo xtask check-swift-scaffold",
            "ci-build.sh xtask scaffold check",
        ),
        (
            &ci_build,
            "check-xcode-local-package-graph.mjs",
            "local package graph check",
        ),
        (
            &ci_workflow,
            "cargo xtask check-swift-scaffold",
            "ci.yml xtask scaffold check",
        ),
    ] {
        if !text.contains(needle) {
            return Err(format!("missing {label}: {needle}"));
        }
    }

    if !skip_js_tests {
        let output = Command::new("node")
            .args([
                "--test",
                "scripts/__tests__/xcode-local-package-graph.test.mjs",
                "scripts/__tests__/apple-pair-publication.test.mjs",
            ])
            .current_dir(root)
            .output()
            .map_err(|e| format!("failed to run node generator tests: {e}"))?;
        if !output.status.success() {
            return Err(format!(
                "Apple generator JS tests failed:\n{}{}",
                String::from_utf8_lossy(&output.stdout),
                String::from_utf8_lossy(&output.stderr)
            ));
        }
    }

    println!("[xtask] SynaraCore Swift/UniFFI scaffold checks passed.");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lexer_and_cfg_test_stripper_mask_comments_strings_and_tests() {
        let src = r##"
// send_raw_room_event
/* outer /* nested */ send_raw_room_event */
let s = r#"send_raw_room_event"#;
let hex = '\x41';
#[cfg(test)]
mod tests {
    fn hidden() { send_raw_room_event(); }
}
#[cfg(all(test, feature = "fixture"))]
fn helper() { send_raw_room_event(); }
pub fn real_fn() -> bool { true }
"##;
        let surfaced = strip_cfg_test_items(&rust_declaration_surface(src).unwrap());
        assert!(!surfaced.contains("send_raw_room_event"));
        assert!(surfaced.contains("pub fn real_fn()"));
        assert_eq!(surfaced.lines().count(), src.lines().count());

        let with_str = "let p = \"p4-s3b-store-key\"; // p4-s3b-store-key\n";
        let comment_only = rust_comment_stripped(with_str).unwrap();
        assert!(comment_only.contains("\"p4-s3b-store-key\""));
        assert_eq!(comment_only.matches("p4-s3b-store-key").count(), 1);

        let inner_cfg = "#![cfg(test)]\npub fn only_for_tests() { send_raw_room_event(); }\n";
        assert!(!strip_cfg_test_items(inner_cfg).contains("send_raw_room_event"));
    }

    #[test]
    fn dto_privacy_audit_allows_exact_wire_fields_and_rejects_new_ones() {
        let valid = "\
public struct SecretStorageSetupDto: Equatable, Hashable
  public var status: SecretStorageStatusDto
  public var recoveryKey: String?
public struct CrossSigningSetupDto: Equatable, Hashable
  public var sessionGeneration: UInt64
  public var outcome: CrossSigningSetupOutcomeDto
  public var readiness: CrossSigningReadinessDto
public struct SessionProjection: Equatable, Hashable
  public var generation: UInt64
  public var userId: String
  public var deviceId: String
  public var homeserverUrl: String
  public var lifecycle: SessionProjectionLifecycle
  public var cryptoReady: Bool
public struct LiveVoiceDialRequest: Equatable, Hashable
  public var dialUrl: String
  public var authorizationHeader: String?
";
        assert!(check_dto_privacy(valid).is_ok());

        let leaked =
            format!("{valid}\npublic struct LeakyDto: Equatable\n  public var password: String\n");
        assert!(check_dto_privacy(&leaked).is_err());

        let bad_proj = valid.replace(
            "  public var cryptoReady: Bool",
            "  public var cryptoReady: Bool\n  public var accessToken: String",
        );
        assert!(check_dto_privacy(&bad_proj).is_err());

        let extra_setup = valid.replace(
            "  public var recoveryKey: String?",
            "  public var recoveryKey: String?\n  public var extra: String",
        );
        assert!(check_dto_privacy(&extra_setup).is_err());
    }

    #[test]
    fn swift_scans_catch_link_presentation_and_legacy_sdk() {
        assert!(check_swift_link_presentation(
            "// import LinkPresentation\nimport Foundation",
            "a.swift"
        )
        .is_ok());
        assert!(check_swift_link_presentation("import  LinkPresentation\n", "a.swift").is_err());
        assert!(check_swift_link_presentation("let p = LPMetadataProvider ()", "a.swift").is_err());

        assert!(check_swift_no_legacy_sdk("// MatrixRustSDK old note", "b.swift").is_ok());
        assert!(check_swift_no_legacy_sdk("let x = MatrixRustSDK.client", "b.swift").is_err());
    }

    #[test]
    fn projection_mirror_check_requires_internal_actor_and_three_fields() {
        let valid = "\
struct CoreSessionIdentity: Equatable, Sendable {
    let userID: String
    let deviceID: String
    let homeserverURL: String
}
actor MatrixSessionProjectionMirror {
}
";
        assert!(check_projection_mirror_swift(valid).is_ok());
        assert!(check_projection_mirror_swift(&valid.replace("actor ", "public actor ")).is_err());
        assert!(check_projection_mirror_swift(&valid.replace(
            "let homeserverURL: String",
            "let homeserverURL: String\n    let accessToken: String"
        ))
        .is_err());
    }
}
