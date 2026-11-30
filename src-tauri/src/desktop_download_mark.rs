//! Marks a file saved from a message as downloaded from the internet, the
//! way a browser marks its downloads, so the operating system runs its
//! first-open checks on it: Gatekeeper on macOS (`com.apple.quarantine`),
//! SmartScreen and the "came from another computer" prompt on Windows (a
//! `Zone.Identifier` stream with zone 3, Internet). Linux has no such check.
//!
//! The mark is set per file. `LSFileQuarantineEnabled` would mark everything
//! the app writes, including the bundle the in-app updater swaps in.
//!
//! Marking never fails a save: a file system without extended attributes or
//! streams (FAT, some network shares) keeps the file unmarked.

use std::path::Path;

/// The app name the mark carries (shown by macOS as "downloaded by").
#[cfg(any(target_os = "macos", test))]
const AGENT_NAME: &str = "Synara";

/// `com.apple.quarantine`: flags, download time in hex seconds, agent and an
/// empty event id. `0081` is what browsers write for a download the user
/// has not opened yet.
#[cfg(any(target_os = "macos", test))]
fn quarantine_value(unix_seconds: u64) -> String {
    format!("0081;{unix_seconds:08x};{AGENT_NAME};")
}

/// The `Zone.Identifier` stream of a file from the Internet zone.
#[cfg(any(target_os = "windows", test))]
const ZONE_IDENTIFIER: &[u8] = b"[ZoneTransfer]\r\nZoneId=3\r\n";

/// The alternate data stream that holds a file's zone.
#[cfg(any(target_os = "windows", test))]
fn zone_identifier_path(path: &Path) -> std::ffi::OsString {
    let mut stream = path.as_os_str().to_owned();
    stream.push(":Zone.Identifier");
    stream
}

#[cfg(target_os = "macos")]
fn mark(path: &Path) -> std::io::Result<()> {
    use std::os::unix::ffi::OsStrExt;
    let path = std::ffi::CString::new(path.as_os_str().as_bytes())
        .map_err(|_| std::io::Error::other("path contains a NUL byte"))?;
    let seconds = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|elapsed| elapsed.as_secs())
        .unwrap_or(0);
    let value = quarantine_value(seconds);
    // SAFETY: `path` and the attribute name are NUL-terminated and `value`
    // is valid for `value.len()` bytes for the duration of the call.
    let result = unsafe {
        libc::setxattr(
            path.as_ptr(),
            c"com.apple.quarantine".as_ptr(),
            value.as_ptr().cast(),
            value.len(),
            0,
            libc::XATTR_NOFOLLOW,
        )
    };
    if result == 0 {
        Ok(())
    } else {
        Err(std::io::Error::last_os_error())
    }
}

#[cfg(target_os = "windows")]
fn mark(path: &Path) -> std::io::Result<()> {
    std::fs::write(zone_identifier_path(path), ZONE_IDENTIFIER)
}

#[cfg(not(any(target_os = "macos", target_os = "windows")))]
fn mark(_path: &Path) -> std::io::Result<()> {
    Ok(())
}

/// Marks the saved file at `path` as downloaded. Best effort.
pub(crate) fn mark_downloaded(path: &Path) {
    if let Err(error) = mark(path) {
        eprintln!("[synara] Saved file left without a download mark: {error}");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_quarantine_value_has_the_fields_gatekeeper_reads() {
        assert_eq!(quarantine_value(0x6565_0000), "0081;65650000;Synara;");
        assert_eq!(quarantine_value(1), "0081;00000001;Synara;");
        assert_eq!(quarantine_value(0).split(';').count(), 4);
    }

    #[test]
    fn the_zone_identifier_stream_names_the_internet_zone() {
        assert_eq!(ZONE_IDENTIFIER, b"[ZoneTransfer]\r\nZoneId=3\r\n");
        assert_eq!(
            zone_identifier_path(Path::new("C:\\Users\\a\\Downloads\\setup.exe")),
            "C:\\Users\\a\\Downloads\\setup.exe:Zone.Identifier"
        );
    }

    #[test]
    fn a_missing_file_does_not_panic() {
        mark_downloaded(Path::new("/nonexistent/synara-download-mark-test"));
    }

    /// Reads the attribute back the way a person would, with `xattr`.
    #[cfg(target_os = "macos")]
    #[test]
    fn a_marked_file_carries_the_quarantine_attribute() {
        let dir = tempfile::tempdir().expect("temp dir");
        let path = dir.path().join("setup.dmg");
        std::fs::write(&path, b"bytes").expect("fixture");
        mark_downloaded(&path);
        let output = std::process::Command::new("/usr/bin/xattr")
            .args(["-p", "com.apple.quarantine"])
            .arg(&path)
            .output()
            .expect("xattr runs");
        assert!(output.status.success(), "{output:?}");
        let value = String::from_utf8(output.stdout).expect("utf-8");
        let fields: Vec<&str> = value.trim().split(';').collect();
        assert_eq!(fields.len(), 4, "{value}");
        assert_eq!(fields[0], "0081");
        assert!(u64::from_str_radix(fields[1], 16).expect("hex time") > 1_700_000_000);
        assert_eq!(fields[2], "Synara");
    }
}
