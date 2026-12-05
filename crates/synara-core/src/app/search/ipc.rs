//! Bounded homeserver message-search IPC DTOs.
//!
//! Result rows carry ids, a body snippet, and an optional closed `msg_type`.
//! No raw event JSON, tokens, or unbounded dumps.

use serde::{Deserialize, Serialize};

/// One search hit. Body is a capped plain-text snippet.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MatrixMessageSearchItem {
    pub rank: f64,
    pub event_id: String,
    pub sender: String,
    pub origin_server_ts: u64,
    pub body: String,
    pub room_id: String,
    /// The sender's display name in the room, when the local store knows it.
    /// Only the room's shared listing fills this.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sender_display_name: Option<String>,
    /// Closed Matrix `msgtype` (`m.image`, `m.text`, …). Omitted when unknown.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub msg_type: Option<String>,
    /// Web links in the message, in reading order. Only the room's shared
    /// listing fills this; it is omitted when empty.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub links: Vec<String>,
    /// The file the message carries. Only the room's shared listing fills this.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub attachment: Option<MatrixSharedAttachment>,
}

/// An attachment as the shared listing shows it: what it is, never where it
/// is stored. `preview_handle` is an opaque media handle for a small picture
/// of an image or video, resolved only by the native media protocol.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MatrixSharedAttachment {
    /// `image`, `video`, `audio` or `file`.
    pub kind: String,
    pub filename: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub size: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mime_type: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub duration_ms: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub preview_handle: Option<String>,
    /// The preview is a thumbnail the sender attached, not the file itself.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub preview_is_thumbnail: bool,
}

/// Consecutive hits that share a room id.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MatrixMessageSearchGroup {
    pub room_id: String,
    pub items: Vec<MatrixMessageSearchItem>,
}

/// Homeserver room-event search page. Highlights and groups are capped.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MatrixMessageSearchResult {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub next_token: Option<String>,
    pub highlights: Vec<String>,
    pub groups: Vec<MatrixMessageSearchGroup>,
    /// Room shared listing only: the oldest message time this call read, so the
    /// caller can say how far back it has looked.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scanned_to_ts: Option<u64>,
}
