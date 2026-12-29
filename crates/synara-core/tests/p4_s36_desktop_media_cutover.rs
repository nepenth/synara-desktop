//! P4-S36: desktop leftover download may resolve timeline handles.
//! Bytes still must not cross Core.command.

#[test]
fn media_download_stays_off_core_command() {
    let udl = crate::ffi_surface::udl();
    assert!(!udl.contains("matrix_media_download"));
    assert!(!udl.contains("matrix_send_attachment"));
    assert!(udl.contains("timeline_media_bytes"));
}

#[test]
fn desktop_download_owner_resolves_timeline_handles() {
    let download = include_str!("../../../src-tauri/src/matrix/media/product_commands.rs");
    assert!(download.contains("is_timeline_media_handle"));
    assert!(download.contains("resolve_timeline_media"));
    assert!(download.contains("download_file_with_progress"));
    assert!(download.contains("download_plain_mxc_file_with_progress"));
    assert!(!download.contains("matrix_login_password"));
}

#[test]
fn desktop_protocol_source_guard_keeps_the_64_mib_cap_and_no_store_policy() {
    let protocol = include_str!("../../../src-tauri/src/lib.rs");
    assert!(protocol.contains("const TIMELINE_MEDIA_MAX_BYTES: usize = 64 * 1_048_576;"));
    assert!(protocol.contains("tauri::http::header::CACHE_CONTROL, \"no-store\""));
    assert!(!protocol.contains("MediaCacheIndex"));
}
