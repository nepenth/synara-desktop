//! Desktop Tauri command wrapper for shared X post embeds
//! (`synara_embeds::x_post`).

/// The post's syndication JSON as text, or `None` when the id or token is
/// malformed or X does not answer with JSON in time.
#[tauri::command]
pub async fn desktop_x_post(id: String, token: String) -> Option<String> {
    synara_embeds::x_post::fetch_x_post_raw_json(&id, &token).await
}
