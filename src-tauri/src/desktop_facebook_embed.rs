//! Desktop Tauri command wrapper for shared Facebook video/reel embeds
//! (`synara_embeds::facebook`).

pub use synara_embeds::facebook::FacebookVideoEmbed;

/// Resolves a public Facebook video, reel, or share URL and returns its direct
/// MP4 stream and card metadata, or `None` when the URL is unsupported, private,
/// or Facebook does not answer in time.
#[tauri::command]
pub async fn desktop_facebook_video(url: String) -> Option<FacebookVideoEmbed> {
    synara_embeds::facebook::fetch_facebook_video_embed(&url).await
}
