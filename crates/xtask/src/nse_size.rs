//! NSE executable size budget and (on macOS) Mach-O slice / linkage guard.

use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

pub const DEFAULT_MAX_NSE_BYTES: u64 = 25_000_000;

pub fn default_max_bytes() -> u64 {
    env::var("SYNARA_NSE_MAX_EXECUTABLE_BYTES")
        .ok()
        .and_then(|v| v.parse::<u64>().ok())
        .unwrap_or(DEFAULT_MAX_NSE_BYTES)
}

pub fn check_bytes_within_budget(actual: u64, max_bytes: u64, label: &str) -> Result<(), String> {
    if actual > max_bytes {
        return Err(format!(
            "NSE executable {label} is {actual} bytes; budget is {max_bytes} bytes"
        ));
    }
    Ok(())
}

fn resolve_executable(path: &Path) -> Result<(PathBuf, bool), String> {
    if !path.exists() {
        return Err(format!("path does not exist: {}", path.display()));
    }
    let ext = path.extension().and_then(|s| s.to_str()).unwrap_or("");
    let appex = match ext {
        "appex" => Some(path.to_path_buf()),
        "app" => Some(path.join("PlugIns/SynaraNotificationService.appex")),
        "xcarchive" => Some(
            path.join("Products/Applications/Synara.app/PlugIns/SynaraNotificationService.appex"),
        ),
        _ => None,
    };
    let Some(appex_dir) = appex else {
        if !path.is_file() {
            return Err(format!(
                "expected a regular file or .appex/.app/.xcarchive bundle: {}",
                path.display()
            ));
        }
        let is_macho = ext != "a";
        return Ok((path.to_path_buf(), is_macho));
    };
    let info_plist = appex_dir.join("Info.plist");
    if !info_plist.exists() {
        return Err(format!("missing Info.plist at {}", info_plist.display()));
    }
    let out = Command::new("plutil")
        .args(["-extract", "CFBundleExecutable", "raw"])
        .arg(&info_plist)
        .output()
        .map_err(|e| format!("failed to run plutil: {e}"))?;
    if !out.status.success() {
        return Err(format!(
            "plutil failed on {}: {}",
            info_plist.display(),
            String::from_utf8_lossy(&out.stderr).trim()
        ));
    }
    let exec_name = String::from_utf8_lossy(&out.stdout).trim().to_owned();
    if exec_name.is_empty() {
        return Err("CFBundleExecutable was empty".to_owned());
    }
    Ok((appex_dir.join(exec_name), true))
}

pub fn check(path: &Path, max_bytes: u64) -> Result<(), String> {
    let (executable, is_macho) = resolve_executable(path)?;
    let size = fs::metadata(&executable)
        .map_err(|e| format!("failed to stat {}: {e}", executable.display()))?
        .len();
    check_bytes_within_budget(size, max_bytes, &executable.display().to_string())?;

    if is_macho && cfg!(target_os = "macos") {
        let file_out = Command::new("file")
            .arg(&executable)
            .output()
            .map_err(|e| format!("failed to run file: {e}"))?;
        let file_str = String::from_utf8_lossy(&file_out.stdout);
        if !file_str.contains("arm64") {
            return Err(format!(
                "NSE executable lacks arm64 slice: {}",
                file_str.trim()
            ));
        }

        let otool_out = Command::new("otool")
            .arg("-L")
            .arg(&executable)
            .output()
            .map_err(|e| format!("failed to run otool -L: {e}"))?;
        if !otool_out.status.success() {
            return Err(format!(
                "otool -L failed: {}",
                String::from_utf8_lossy(&otool_out.stderr).trim()
            ));
        }
        let linked = String::from_utf8_lossy(&otool_out.stdout);
        let lower = linked.to_ascii_lowercase();
        if lower.contains("synaracore") || lower.contains("libsynara_core") {
            return Err("NSE executable links the forbidden full SynaraCore image".to_owned());
        }
    }

    println!(
        "[xtask] NSE size check passed: {} bytes (budget {} bytes) — {}",
        size,
        max_bytes,
        executable.display()
    );
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn size_budget_enforces_exact_ceiling() {
        assert!(check_bytes_within_budget(20_537_144, DEFAULT_MAX_NSE_BYTES, "nse").is_ok());
        assert!(
            check_bytes_within_budget(DEFAULT_MAX_NSE_BYTES, DEFAULT_MAX_NSE_BYTES, "nse").is_ok()
        );
        assert!(
            check_bytes_within_budget(DEFAULT_MAX_NSE_BYTES + 1, DEFAULT_MAX_NSE_BYTES, "nse")
                .is_err()
        );
    }
}
