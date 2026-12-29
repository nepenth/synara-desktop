//! P6.4 — Media upload queue foundation (harness).
//! P7.2 — Media download / local-delivery queue foundation (harness).
//!
//! Tracks upload and download job **metadata only** — **no file bytes**, no
//! SDK media network, no production Tauri commands, no dual-backend.
//!
//! Authoritative design notes:
//! - `docs/matrix-rust-sdk/p6.4-media-upload.md`
//! - `docs/matrix-rust-sdk/p7.2-media-download.md`

mod bounded;
mod cache;
mod content;
mod download_queue;
mod error;
mod ipc;
mod plain;
mod preview;
mod upload_queue;

pub use bounded::{
    download_file_with_progress, download_media_bounded, download_media_bounded_with_progress,
    download_plain_mxc_file_with_progress, BoundedMediaError, MediaDownloadProgress,
    MediaProgressSink,
};
pub use cache::{
    clear_hot_media_cache, clear_hot_media_cache_for_client, clear_hot_media_cache_for_user,
    fetch_file_bytes, fetch_media_cached, fetch_plain_mxc_file_bytes,
    fetch_plain_mxc_thumbnail_bytes, fetch_thumbnail_bytes, HotMediaCache, OwnedMxcUri,
    HOT_MEDIA_CACHE_MAX_BYTES, HOT_MEDIA_CACHE_MAX_ITEM_BYTES,
};
#[cfg(test)]
pub(crate) use cache::{
    hot_media_cache_contains_for_test, hot_media_cache_insert_for_test, HOT_MEDIA_CACHE_TEST_LOCK,
};
pub use content::{
    parse_content_upload_mime, upload_content, validate_content_upload_filename,
    MAX_CONTENT_UPLOAD_BYTES,
};
pub use download_queue::{
    DownloadId, DownloadJob, DownloadKind, DownloadQueue, DownloadState, MAX_ACTIVE_DOWNLOADS,
    MAX_MEDIA_ID_CHARS, MAX_TRACKED_DOWNLOADS,
};
pub use error::MediaError;
pub use ipc::{
    MatrixMediaConfigResult, MatrixMediaDownloadRequest, MatrixMediaDownloadResult,
    MatrixUploadMediaResult,
};
pub use plain::{
    download_plain_media, parse_plain_media_uri, thumbnail_plain_media,
    MAX_PLAIN_MEDIA_DOWNLOAD_BYTES, MAX_PLAIN_MEDIA_URI_BYTES,
};
pub use preview::{
    map_open_graph_preview, media_preview_gate, preview_url_is_allowed, room_media_preview,
    skipped_media_preview, MappedOpenGraphPreview, MatrixMediaPreviewSnapshot, MediaPreviewCache,
    MediaPreviewGate, MAX_MEDIA_PREVIEW_CACHE, MAX_MEDIA_PREVIEW_URL_BYTES,
};
pub use upload_queue::{UploadQueue, MAX_ACTIVE_UPLOADS};

/// Read the homeserver upload-size limit through a live [`SessionClient`] and
/// return the closed scalar Platform projection.
pub async fn media_config_projection(
    client: &crate::app::SessionClient,
) -> Result<crate::platform::PlatformMediaConfig, crate::platform::PlatformMediaConfigError> {
    let upload_size = client
        .load_or_fetch_max_upload_size()
        .await
        .map_err(|_| crate::platform::PlatformMediaConfigError::LoadFailed)?;
    let upload_size = u64::try_from(i64::from(upload_size))
        .map_err(|_| crate::platform::PlatformMediaConfigError::UnsafeSize)?;
    crate::platform::PlatformMediaConfig::new(upload_size)
}

#[cfg(test)]
mod tests;
