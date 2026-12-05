//! Typed SharedCore operation for a room's shared listing: the web links and
//! attachments posted in one room over a time range.
//!
//! One call reads a bounded stretch of history and returns a token to carry
//! on from; the caller keeps going until `next_token` is `None`. Attachments
//! cross as a name, a size and an opaque preview handle for
//! `timeline_media_bytes`. No `mxc://` and no decryption key crosses.

use super::*;
use crate::app::search::{
    MatrixMessageSearchResult, MatrixSharedAttachment, MAX_LINKS_PER_MESSAGE, MAX_LINK_CHARS,
    MAX_MESSAGE_SEARCH_BODY_CHARS, MAX_MESSAGE_SEARCH_NEXT_TOKEN_CHARS, MAX_SHARED_LISTING_ITEMS,
    SHARED_LISTING_KIND,
};
use crate::app::timeline::TIMELINE_MEDIA_HANDLE_PREFIX;

/// A call reads whole pages, so it can pass `MAX_SHARED_LISTING_ITEMS` by at
/// most one page (100 events) less one.
const MAX_ROOM_SHARED_DTO_ITEMS: usize = MAX_SHARED_LISTING_ITEMS + 100;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum RoomSharedAttachmentKindDto {
    Image,
    Video,
    Audio,
    File,
}

/// What a row shows of an attachment. `preview_handle` is a small picture of
/// an image or video; `preview_is_thumbnail` is false when that picture is
/// the image file itself, which can be large.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct RoomSharedAttachmentDto {
    pub kind: RoomSharedAttachmentKindDto,
    pub filename: String,
    pub size: Option<u64>,
    pub mime_type: Option<String>,
    pub duration_ms: Option<u64>,
    pub preview_handle: Option<String>,
    pub preview_is_thumbnail: bool,
}

/// One message that carries links, an attachment, or both. `body` is the
/// message text (an attachment's caption), capped; `links` are in reading
/// order.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct RoomSharedItemDto {
    pub event_id: String,
    pub sender: String,
    pub sender_display_name: Option<String>,
    pub origin_server_ts: u64,
    pub body: String,
    pub links: Vec<String>,
    pub attachment: Option<RoomSharedAttachmentDto>,
}

/// One batch, newest first. `scanned_to_ts` is the oldest message time this
/// call read; `next_token` is `None` once the range is covered.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct RoomSharedListingDto {
    pub items: Vec<RoomSharedItemDto>,
    pub next_token: Option<String>,
    pub scanned_to_ts: Option<u64>,
}

fn room_shared_attachment_dto(
    attachment: MatrixSharedAttachment,
) -> Option<RoomSharedAttachmentDto> {
    let kind = match attachment.kind.as_str() {
        "image" => RoomSharedAttachmentKindDto::Image,
        "video" => RoomSharedAttachmentKindDto::Video,
        "audio" => RoomSharedAttachmentKindDto::Audio,
        "file" => RoomSharedAttachmentKindDto::File,
        _ => return None,
    };
    let preview_handle = attachment
        .preview_handle
        .filter(|handle| handle.starts_with(TIMELINE_MEDIA_HANDLE_PREFIX));
    Some(RoomSharedAttachmentDto {
        kind,
        filename: attachment.filename,
        size: attachment.size,
        mime_type: attachment.mime_type,
        duration_ms: attachment.duration_ms,
        preview_is_thumbnail: preview_handle.is_some() && attachment.preview_is_thumbnail,
        preview_handle,
    })
}

pub(super) fn room_shared_listing_dto(
    room_id: &str,
    result: MatrixMessageSearchResult,
) -> RoomSharedListingDto {
    let next_token = result.next_token.filter(|token| {
        !token.is_empty()
            && token.chars().count() <= MAX_MESSAGE_SEARCH_NEXT_TOKEN_CHARS
            && !token.contains("syt_")
            && !token.contains("access_token")
    });
    let mut items = Vec::new();
    for item in result
        .groups
        .into_iter()
        .filter(|group| group.room_id == room_id)
        .flat_map(|group| group.items)
    {
        if items.len() >= MAX_ROOM_SHARED_DTO_ITEMS {
            break;
        }
        if !item.event_id.starts_with('$') || !item.sender.starts_with('@') {
            continue;
        }
        let links: Vec<String> = item
            .links
            .into_iter()
            .filter(|link| {
                (link.starts_with("https://") || link.starts_with("http://"))
                    && link.chars().count() <= MAX_LINK_CHARS
            })
            .take(MAX_LINKS_PER_MESSAGE)
            .collect();
        let attachment = item.attachment.and_then(room_shared_attachment_dto);
        if links.is_empty() && attachment.is_none() {
            continue;
        }
        items.push(RoomSharedItemDto {
            event_id: item.event_id,
            sender: item.sender,
            sender_display_name: item.sender_display_name,
            origin_server_ts: item.origin_server_ts,
            body: item
                .body
                .chars()
                .take(MAX_MESSAGE_SEARCH_BODY_CHARS)
                .collect(),
            links,
            attachment,
        });
    }
    RoomSharedListingDto {
        items,
        next_token,
        scanned_to_ts: result.scanned_to_ts,
    }
}

#[uniffi::export(async_runtime = "tokio")]
impl SharedCore {
    /// Links and attachments posted in `room_id` since `from_ts` (epoch
    /// milliseconds; 0 for all of the room's history), newest first. Pass the
    /// previous batch's `next_token` to carry on further back.
    ///
    /// Failed errors stay static and never echo the room id or the token.
    pub async fn room_shared_listing(
        &self,
        room_id: String,
        from_ts: u64,
        next_token: Option<String>,
    ) -> Result<RoomSharedListingDto, MessageSearchError> {
        message_search_envelope_payload(serde_json::json!({
            "rooms": [room_id],
            "fromTs": from_ts,
            "nextToken": next_token}))?;
        let response = self
            .core
            .message_search(crate::core_api::MatrixMessageSearchRequest {
                term: String::new(),
                next_token,
                rooms: Some(vec![room_id.clone()]),
                senders: None,
                order: None,
                listing_kind: Some(SHARED_LISTING_KIND.to_owned()),
                from_ts: Some(from_ts),
                to_ts: Some(u64::MAX),
            })
            .await
            .map_err(|error| {
                map_message_search_core_error(MESSAGE_SEARCH_NO_SESSION_CODE, error)
            })?;
        Ok(room_shared_listing_dto(&room_id, response))
    }
}
