//! In-room shared listing: every web link and attachment posted in one room
//! over a time range, each with the message it came in.
//!
//! Walks the room's history with `/messages` (never Client-Server `/search`),
//! newest first, so encrypted rooms are read after local decryption. One call
//! reads a bounded number of pages and returns a token to carry on from; the
//! caller keeps going until the range is covered. A page is always read to
//! its end, so a token never skips messages.
//!
//! Media sources never leave this crate: an image or video comes back as a
//! [`SharedPreview`] for the timeline owner to turn into an opaque handle.

use std::collections::{HashMap, HashSet};

use matrix_sdk::deserialized_responses::TimelineEvent;
use matrix_sdk::room::MessagesOptions;
use matrix_sdk::ruma::api::client::filter::RoomEventFilter;
use matrix_sdk::ruma::events::room::message::{
    FormattedBody, MessageType, RoomMessageEventContent,
};
use matrix_sdk::ruma::events::room::MediaSource;
use matrix_sdk::ruma::{uint, UInt, UserId};
use matrix_sdk::Client;
use url::Url;

use super::live::{accept_msg_type, cap_body};
use super::{
    parse_message_search_rooms, MatrixMessageSearchGroup, MatrixMessageSearchItem,
    MatrixMessageSearchResult, MatrixSharedAttachment, MAX_MESSAGE_SEARCH_NEXT_TOKEN_CHARS,
};

/// `/messages` pages read by one call (100 events each).
pub const MAX_SHARED_LISTING_PAGES: usize = 5;
/// One call stops paging once it holds this many messages.
pub const MAX_SHARED_LISTING_ITEMS: usize = 100;
pub const MAX_LINKS_PER_MESSAGE: usize = 8;
pub const MAX_LINK_CHARS: usize = 2048;
const MAX_FILENAME_CHARS: usize = 255;
const MAX_SENDER_NAME_CHARS: usize = 255;

pub const SHARED_LISTING_KIND: &str = "shared";

/// One batch of the listing, and the pictures its rows may show.
pub struct SharedListing {
    pub result: MatrixMessageSearchResult,
    pub previews: Vec<SharedPreview>,
}

/// A small picture for one row: an image, or the thumbnail of an image or
/// video. Native-only; it becomes an opaque handle before any IPC.
pub struct SharedPreview {
    pub event_id: String,
    pub source: MediaSource,
    pub mime_type: Option<String>,
}

pub async fn list_room_shared(
    client: &Client,
    room_id: &str,
    from_ts: u64,
    to_ts: u64,
    next_token: Option<&str>,
) -> Result<SharedListing, &'static str> {
    let _ = client.user_id().ok_or("v-search.no-session")?;
    if from_ts > to_ts {
        return Err("v-search.invalid-range");
    }
    let mut token = parse_shared_listing_token(next_token)?;
    let rooms = parse_message_search_rooms(Some(&[room_id.to_owned()]))?;
    let room_id = rooms
        .as_ref()
        .and_then(|rooms| rooms.first())
        .ok_or("v-search.invalid-room")?;
    let room = client
        .get_room(room_id.as_ref())
        .ok_or("v-search.invalid-room")?;

    let mut scan = SharedScan::new(room_id.as_str(), from_ts, to_ts);
    // Where the next call carries on; `None` once the range is covered.
    let mut resume: Option<String> = None;

    for page_index in 0..MAX_SHARED_LISTING_PAGES {
        let mut options = MessagesOptions::backward();
        options.limit = uint!(100);
        let mut filter = RoomEventFilter::default();
        filter.types = Some(vec!["m.room.message".into(), "m.room.encrypted".into()]);
        options.filter = filter;
        if let Some(from) = token.as_deref() {
            options = options.from(Some(from));
        }
        let page = match room.messages(options).await {
            Ok(page) => page,
            // Nothing read yet: say so. Later pages keep what was found and
            // hand back the token of the page that failed.
            Err(_) if page_index == 0 => return Err("v-search.sdk-failed"),
            Err(_) => {
                resume = token;
                break;
            }
        };
        for event in &page.chunk {
            scan.consider_event(event);
        }
        let end = page.end.filter(|end| !end.is_empty());
        let advanced = end.is_some() && end != token;
        if scan.reached_from || !advanced {
            resume = None;
            break;
        }
        token = end;
        resume = token.clone();
        if scan.items.len() >= MAX_SHARED_LISTING_ITEMS {
            break;
        }
    }

    let mut listing = scan.into_listing(resume);
    name_senders(&room, &mut listing.result).await;
    Ok(listing)
}

/// Fill in each sender's display name from the local member store. A sender
/// the store does not know keeps `None`; nothing is fetched for a name.
async fn name_senders(room: &matrix_sdk::Room, result: &mut MatrixMessageSearchResult) {
    let mut names: HashMap<String, Option<String>> = HashMap::new();
    for item in result
        .groups
        .iter_mut()
        .flat_map(|group| group.items.iter_mut())
    {
        if !names.contains_key(&item.sender) {
            let name = match <&UserId>::try_from(item.sender.as_str()) {
                Ok(user_id) => room
                    .get_member_no_sync(user_id)
                    .await
                    .ok()
                    .flatten()
                    .and_then(|member| member.display_name().map(str::trim).map(str::to_owned))
                    .filter(|name| !name.is_empty())
                    .map(|name| name.chars().take(MAX_SENDER_NAME_CHARS).collect()),
                Err(_) => None,
            };
            names.insert(item.sender.clone(), name);
        }
        item.sender_display_name = names.get(&item.sender).cloned().flatten();
    }
}

/// A `/messages` pagination token: opaque, bounded, one line.
pub fn parse_shared_listing_token(
    next_token: Option<&str>,
) -> Result<Option<String>, &'static str> {
    let Some(token) = next_token.map(str::trim).filter(|value| !value.is_empty()) else {
        return Ok(None);
    };
    if token.chars().count() > MAX_MESSAGE_SEARCH_NEXT_TOKEN_CHARS
        || token.chars().any(|c| c.is_whitespace() || c.is_control())
    {
        return Err("v-search.invalid-token");
    }
    Ok(Some(token.to_owned()))
}

#[derive(serde::Deserialize)]
struct SharedEvent {
    event_id: Option<String>,
    sender: Option<String>,
    origin_server_ts: Option<u64>,
    #[serde(rename = "type")]
    kind: Option<String>,
    content: Option<serde_json::Value>,
}

pub(crate) struct SharedScan {
    room_id: String,
    from_ts: u64,
    to_ts: u64,
    seen: HashSet<String>,
    pub(crate) items: Vec<MatrixMessageSearchItem>,
    pub(crate) previews: Vec<SharedPreview>,
    pub(crate) reached_from: bool,
    scanned_to_ts: Option<u64>,
}

impl SharedScan {
    pub(crate) fn new(room_id: &str, from_ts: u64, to_ts: u64) -> Self {
        Self {
            room_id: room_id.to_owned(),
            from_ts,
            to_ts,
            seen: HashSet::new(),
            items: Vec::new(),
            previews: Vec::new(),
            reached_from: false,
            scanned_to_ts: None,
        }
    }

    fn consider_event(&mut self, event: &TimelineEvent) {
        if let Ok(json) = serde_json::from_str(event.raw().json().get()) {
            self.consider_json(json);
        }
    }

    /// Events arrive newest first, so an edit is met before the message it
    /// replaces: the edit's content stands for the message and the original
    /// is then skipped.
    pub(crate) fn consider_json(&mut self, json: serde_json::Value) {
        let Ok(event) = serde_json::from_value::<SharedEvent>(json) else {
            return;
        };
        let ts = event.origin_server_ts.unwrap_or(0);
        if ts > 0 {
            self.scanned_to_ts = Some(self.scanned_to_ts.map_or(ts, |oldest| oldest.min(ts)));
            if ts < self.from_ts {
                self.reached_from = true;
                return;
            }
            if ts > self.to_ts {
                return;
            }
        }
        if event.kind.as_deref() != Some("m.room.message") {
            return;
        }
        let Some(event_id) = event.event_id.filter(|value| value.starts_with('$')) else {
            return;
        };
        let Some(sender) = event.sender.filter(|value| value.starts_with('@')) else {
            return;
        };
        let Some(content) = event.content else {
            return;
        };
        let relation = content.get("m.relates_to");
        let replaces = relation
            .filter(|relation| {
                relation.get("rel_type").and_then(|value| value.as_str()) == Some("m.replace")
            })
            .and_then(|relation| relation.get("event_id"))
            .and_then(|value| value.as_str())
            .filter(|value| value.starts_with('$'));
        let (target_id, text) = match replaces {
            Some(target) => match content.get("m.new_content") {
                Some(new_content) => (target.to_owned(), new_content),
                None => return,
            },
            None => (event_id, &content),
        };
        if !self.seen.insert(target_id.clone()) {
            return;
        }
        let msg_type = text
            .get("msgtype")
            .and_then(|value| value.as_str())
            .and_then(accept_msg_type);

        let shared = match attachment_of(text) {
            // A file's own text is its name; only a caption is prose.
            Some(found) => {
                let links = extract_links(
                    found.caption.as_deref().unwrap_or(""),
                    found.formatted_caption.as_deref(),
                );
                if let Some(source) = found.preview {
                    self.previews.push(SharedPreview {
                        event_id: target_id.clone(),
                        source,
                        mime_type: found.preview_mime_type,
                    });
                }
                Some((
                    found.caption.unwrap_or_default(),
                    links,
                    Some(found.attachment),
                ))
            }
            None => {
                let is_reply = relation
                    .and_then(|relation| relation.get("m.in_reply_to"))
                    .is_some();
                let body = text
                    .get("body")
                    .and_then(|value| value.as_str())
                    .unwrap_or("");
                let body = if is_reply {
                    strip_reply_fallback(body)
                } else {
                    body
                };
                let formatted = text.get("formatted_body").and_then(|value| value.as_str());
                let links = extract_links(body, formatted);
                (!links.is_empty()).then(|| (body.to_owned(), links, None))
            }
        };
        let Some((body, links, attachment)) = shared else {
            return;
        };
        self.items.push(MatrixMessageSearchItem {
            rank: 1.0,
            event_id: target_id,
            sender,
            origin_server_ts: ts,
            body: cap_body(body),
            room_id: self.room_id.clone(),
            sender_display_name: None,
            msg_type,
            links,
            attachment,
        });
    }

    pub(crate) fn into_listing(mut self, next_token: Option<String>) -> SharedListing {
        self.items
            .sort_by_key(|item| std::cmp::Reverse(item.origin_server_ts));
        let groups = if self.items.is_empty() {
            Vec::new()
        } else {
            vec![MatrixMessageSearchGroup {
                room_id: self.room_id,
                items: self.items,
            }]
        };
        SharedListing {
            result: MatrixMessageSearchResult {
                next_token,
                highlights: Vec::new(),
                groups,
                scanned_to_ts: self.scanned_to_ts,
            },
            previews: self.previews,
        }
    }
}

struct FoundAttachment {
    attachment: MatrixSharedAttachment,
    caption: Option<String>,
    formatted_caption: Option<String>,
    /// What a row can show small: an image itself or its thumbnail, a
    /// video's thumbnail. Audio and files have none.
    preview: Option<MediaSource>,
    preview_mime_type: Option<String>,
}

fn attachment_of(content: &serde_json::Value) -> Option<FoundAttachment> {
    let msgtype = content.get("msgtype").and_then(|value| value.as_str())?;
    if !matches!(msgtype, "m.image" | "m.video" | "m.audio" | "m.file") {
        return None;
    }
    let content = serde_json::from_value::<RoomMessageEventContent>(content.clone()).ok()?;
    let size = |size: Option<UInt>| size.map(u64::from);
    let html = |formatted: Option<&FormattedBody>| formatted.map(|body| body.body.clone());
    let found = |kind: &str,
                 filename: &str,
                 caption: Option<&str>,
                 formatted_caption: Option<String>,
                 size: Option<u64>,
                 mime_type: Option<String>,
                 duration_ms: Option<u64>,
                 preview: Option<MediaSource>,
                 preview_mime_type: Option<String>| FoundAttachment {
        attachment: MatrixSharedAttachment {
            kind: kind.to_owned(),
            filename: filename.trim().chars().take(MAX_FILENAME_CHARS).collect(),
            size,
            mime_type,
            duration_ms,
            preview_handle: None,
            preview_is_thumbnail: false,
        },
        caption: caption
            .map(str::trim)
            .filter(|caption| !caption.is_empty())
            .map(str::to_owned),
        formatted_caption,
        preview,
        preview_mime_type,
    };
    let millis = |duration: Option<std::time::Duration>| {
        duration.and_then(|duration| u64::try_from(duration.as_millis()).ok())
    };
    match &content.msgtype {
        MessageType::Image(image) => {
            let info = image.info.as_deref();
            let thumbnail = info.and_then(|info| info.thumbnail_source.clone());
            let preview_mime_type = match &thumbnail {
                Some(_) => info
                    .and_then(|info| info.thumbnail_info.as_deref())
                    .and_then(|info| info.mimetype.clone()),
                None => info.and_then(|info| info.mimetype.clone()),
            };
            let has_thumbnail = thumbnail.is_some();
            let mut item = found(
                "image",
                image.filename(),
                image.caption(),
                html(image.formatted_caption()),
                size(info.and_then(|info| info.size)),
                info.and_then(|info| info.mimetype.clone()),
                None,
                Some(thumbnail.unwrap_or_else(|| image.source.clone())),
                preview_mime_type,
            );
            item.attachment.preview_is_thumbnail = has_thumbnail;
            Some(item)
        }
        MessageType::Video(video) => {
            let info = video.info.as_deref();
            let mut item = found(
                "video",
                video.filename(),
                video.caption(),
                html(video.formatted_caption()),
                size(info.and_then(|info| info.size)),
                info.and_then(|info| info.mimetype.clone()),
                millis(info.and_then(|info| info.duration)),
                info.and_then(|info| info.thumbnail_source.clone()),
                info.and_then(|info| info.thumbnail_info.as_deref())
                    .and_then(|info| info.mimetype.clone()),
            );
            item.attachment.preview_is_thumbnail = item.preview.is_some();
            Some(item)
        }
        MessageType::Audio(audio) => {
            let info = audio.info.as_deref();
            Some(found(
                "audio",
                audio.filename(),
                audio.caption(),
                html(audio.formatted_caption()),
                size(info.and_then(|info| info.size)),
                info.and_then(|info| info.mimetype.clone()),
                millis(info.and_then(|info| info.duration)),
                None,
                None,
            ))
        }
        MessageType::File(file) => {
            let info = file.info.as_deref();
            Some(found(
                "file",
                file.filename(),
                file.caption(),
                html(file.formatted_caption()),
                size(info.and_then(|info| info.size)),
                info.and_then(|info| info.mimetype.clone()),
                None,
                None,
                None,
            ))
        }
        _ => None,
    }
}

/// The plain-text reply fallback: leading `> ` lines and the blank line after.
fn strip_reply_fallback(body: &str) -> &str {
    let mut rest = body;
    let mut quoted = false;
    while rest.starts_with('>') {
        quoted = true;
        rest = match rest.split_once('\n') {
            Some((_, after)) => after,
            None => "",
        };
    }
    if quoted {
        rest.strip_prefix('\n').unwrap_or(rest)
    } else {
        body
    }
}

/// Web links in a message: those written in the text, then any the formatted
/// body links that the text does not show (`[label](url)`). Quoted replies,
/// `matrix.to` links (mentions, permalinks) and non-web schemes are left out.
pub(crate) fn extract_links(body: &str, formatted_body: Option<&str>) -> Vec<String> {
    let mut links: Vec<String> = Vec::new();
    let push = |candidate: &str, links: &mut Vec<String>| {
        if links.len() >= MAX_LINKS_PER_MESSAGE {
            return;
        }
        let Some(link) = accept_link(candidate) else {
            return;
        };
        let key = link.trim_end_matches('/');
        if !links.iter().any(|known| known.trim_end_matches('/') == key) {
            links.push(link);
        }
    };

    let lower = body.to_ascii_lowercase();
    let mut cursor = 0usize;
    while let Some(found) = lower[cursor..].find("http") {
        let start = cursor + found;
        let rest = &lower[start..];
        let boundary = body[..start]
            .chars()
            .next_back()
            .is_none_or(|c| !c.is_alphanumeric());
        if !boundary || !(rest.starts_with("http://") || rest.starts_with("https://")) {
            cursor = start + 4;
            continue;
        }
        let len = body[start..]
            .find(|c: char| c.is_whitespace() || matches!(c, '<' | '>' | '"' | '`'))
            .unwrap_or(body.len() - start);
        push(trim_link_tail(&body[start..start + len]), &mut links);
        cursor = start + len.max(4);
    }

    if let Some(html) = formatted_body {
        let html = strip_mx_reply(html);
        let lower = html.to_ascii_lowercase();
        let mut cursor = 0usize;
        while let Some(found) = lower[cursor..].find("href=") {
            let value_start = cursor + found + 5;
            cursor = value_start;
            let Some(quote) = html[value_start..]
                .chars()
                .next()
                .filter(|c| matches!(c, '"' | '\''))
            else {
                continue;
            };
            let value = &html[value_start + 1..];
            let Some(end) = value.find(quote) else {
                break;
            };
            push(&value[..end].replace("&amp;", "&"), &mut links);
            cursor = value_start + 1 + end;
        }
    }
    links
}

fn strip_mx_reply(html: &str) -> String {
    match (html.find("<mx-reply>"), html.find("</mx-reply>")) {
        (Some(start), Some(end)) if start < end => {
            format!("{}{}", &html[..start], &html[end + "</mx-reply>".len()..])
        }
        _ => html.to_owned(),
    }
}

/// Sentence punctuation and unmatched closing brackets after a link are not
/// part of it.
fn trim_link_tail(mut link: &str) -> &str {
    while let Some(last) = link.chars().next_back() {
        let unmatched =
            |open: char, close: char| link.matches(close).count() > link.matches(open).count();
        let drop = match last {
            '.' | ',' | ';' | ':' | '!' | '?' | '\'' | '*' | '~' => true,
            ')' => unmatched('(', ')'),
            ']' => unmatched('[', ']'),
            '}' => unmatched('{', '}'),
            _ => false,
        };
        if !drop {
            break;
        }
        link = &link[..link.len() - last.len_utf8()];
    }
    link
}

fn accept_link(candidate: &str) -> Option<String> {
    let candidate = candidate.trim();
    if candidate.is_empty() || candidate.chars().count() > MAX_LINK_CHARS {
        return None;
    }
    let url = Url::parse(candidate).ok()?;
    if !matches!(url.scheme(), "http" | "https") {
        return None;
    }
    let host = url.host_str()?;
    if host.is_empty() || host.eq_ignore_ascii_case("matrix.to") {
        return None;
    }
    Some(candidate.to_owned())
}
