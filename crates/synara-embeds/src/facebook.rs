//! Facebook video and reel embeds: resolves public Facebook video/reel/share
//! links via Facebook's lightweight `plugins/video.php` embed page and extracts
//! the progressive H.264 MP4 stream, poster, author, and caption — no iframe,
//! cookies, or JS SDK.
//!
//! Only recognized Facebook video/reel/share URLs are accepted and normalized
//! onto allowlisted Facebook hosts; share redirects are followed by hand (at
//! most two hops) and must land on a canonical Facebook video/reel URL. Every
//! returned media URL is pinned to `https://*.fbcdn.net`, and DNS resolution is
//! restricted to public IPs via [`crate::ssrf::GuardedResolver`].

use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};

use regex::Regex;
use serde::Serialize;
use url::{Host, Url};

use crate::ssrf::{
    build_embed_http_client, decode_path_segment, validate_embed_request_url, EMBED_MAX_BODY_BYTES,
    EMBED_USER_AGENT,
};

const PLUGIN_BASE_URL: &str = "https://www.facebook.com/plugins/video.php";
const MAX_SHARE_REDIRECTS: usize = 2;
const MAX_CONCURRENT_FETCHES: usize = 6;
const MAX_TEXT_CHARS: usize = 1000;
const MAX_AUTHOR_CHARS: usize = 120;

const FACEBOOK_HOSTS: &[&str] = &[
    "facebook.com",
    "www.facebook.com",
    "m.facebook.com",
    "mobile.facebook.com",
    "web.facebook.com",
];
const FB_WATCH_HOSTS: &[&str] = &["fb.watch", "www.fb.watch"];

/// Structured payload shared by desktop IPC and iOS UniFFI.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FacebookVideoEmbed {
    pub id: String,
    pub url: String,
    pub canonical_url: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub author_name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub avatar_url: Option<String>,
    pub text: String,
    pub video_src: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub poster_url: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub width: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub height: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub aspect_ratio: Option<f64>,
}

/// Normalized target classification for a Facebook video, reel, or share URL.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FacebookTarget {
    /// A short/share link (`/share/v/…`, `/share/r/…`, `fb.watch/…`) that
    /// resolves via an HTTP redirect on Facebook's own hosts.
    Share(String),
    /// A canonical video or reel URL ready for `plugins/video.php`.
    Canonical { id: String, url: String },
}

impl FacebookTarget {
    pub fn cache_key(&self) -> &str {
        match self {
            Self::Share(url) | Self::Canonical { url, .. } => url.as_str(),
        }
    }
}

type InFlight = Arc<tokio::sync::OnceCell<Option<FacebookVideoEmbed>>>;

struct FacebookEmbedFetcher {
    client: reqwest::Client,
    fetches: tokio::sync::Semaphore,
    in_flight: Mutex<HashMap<String, InFlight>>,
}

impl FacebookEmbedFetcher {
    fn new() -> Option<Self> {
        Some(Self {
            client: build_embed_http_client()?,
            fetches: tokio::sync::Semaphore::new(MAX_CONCURRENT_FETCHES),
            in_flight: Mutex::new(HashMap::new()),
        })
    }

    async fn fetch(&self, target: FacebookTarget) -> Option<FacebookVideoEmbed> {
        let key = target.cache_key().to_owned();
        let cell = {
            let Ok(mut in_flight) = self.in_flight.lock() else {
                return None;
            };
            in_flight.entry(key.clone()).or_default().clone()
        };
        let result = cell
            .get_or_init(|| async {
                let _permit = self.fetches.acquire().await.ok()?;
                fetch_embed_with_client(&self.client, target).await
            })
            .await
            .clone();
        if let Ok(mut in_flight) = self.in_flight.lock() {
            if in_flight
                .get(&key)
                .is_some_and(|current| Arc::ptr_eq(current, &cell))
            {
                in_flight.remove(&key);
            }
        }
        result
    }
}

fn shared_fetcher() -> Option<&'static FacebookEmbedFetcher> {
    static FETCHER: OnceLock<Option<FacebookEmbedFetcher>> = OnceLock::new();
    FETCHER.get_or_init(FacebookEmbedFetcher::new).as_ref()
}

fn is_numeric_id(value: &str) -> bool {
    !value.is_empty() && value.len() <= 25 && value.bytes().all(|b| b.is_ascii_digit())
}

fn is_share_token(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= 64
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

fn is_owner_segment(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= 100
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'.' || b == b'_' || b == b'-')
}

fn is_slug_segment(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= 200
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-' | b'%'))
}

fn query_video_id(parsed: &Url) -> Option<String> {
    parsed
        .query_pairs()
        .find(|(key, _)| key == "v")
        .map(|(_, value)| value.into_owned())
        .filter(|value| is_numeric_id(value))
}

/// Classifies and normalizes a Facebook video, reel, or share URL.
pub fn classify_facebook_url(raw: &str) -> Option<FacebookTarget> {
    let parsed = Url::parse(raw.trim()).ok()?;
    if parsed.scheme() != "https" && parsed.scheme() != "http" {
        return None;
    }
    if parsed.port().is_some() {
        return None;
    }
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return None;
    }
    let host = parsed.host_str()?.to_ascii_lowercase();
    let decoded_segments: Vec<String> = parsed
        .path_segments()
        .map(|iter| {
            iter.filter(|seg| !seg.is_empty())
                .map(decode_path_segment)
                .collect::<Option<Vec<_>>>()
        })?
        .unwrap_or_default();
    let segments: Vec<&str> = decoded_segments.iter().map(String::as_str).collect();

    if FB_WATCH_HOSTS.contains(&host.as_str()) {
        let token = *segments.first()?;
        if segments.len() == 1 && is_share_token(token) {
            return Some(FacebookTarget::Share(format!("https://fb.watch/{token}/")));
        }
        return None;
    }

    if !FACEBOOK_HOSTS.contains(&host.as_str()) {
        return None;
    }

    match segments.as_slice() {
        ["share", kind @ ("v" | "r"), token] if is_share_token(token) => Some(
            FacebookTarget::Share(format!("https://www.facebook.com/share/{kind}/{token}/")),
        ),
        ["reel" | "reels", id] if is_numeric_id(id) => Some(FacebookTarget::Canonical {
            id: (*id).to_owned(),
            url: format!("https://www.facebook.com/reel/{id}/"),
        }),
        ["watch"] | ["watch", "live"] | ["video.php"] => {
            let id = query_video_id(&parsed)?;
            Some(FacebookTarget::Canonical {
                url: format!("https://www.facebook.com/watch/?v={id}"),
                id,
            })
        }
        ["videos", id] if is_numeric_id(id) => Some(FacebookTarget::Canonical {
            id: (*id).to_owned(),
            url: format!("https://www.facebook.com/watch/?v={id}"),
        }),
        [owner, "videos", id] if is_owner_segment(owner) && is_numeric_id(id) => {
            Some(FacebookTarget::Canonical {
                id: (*id).to_owned(),
                url: format!("https://www.facebook.com/{owner}/videos/{id}/"),
            })
        }
        [owner, "videos", slug, id]
            if is_owner_segment(owner) && is_slug_segment(slug) && is_numeric_id(id) =>
        {
            Some(FacebookTarget::Canonical {
                id: (*id).to_owned(),
                url: format!("https://www.facebook.com/{owner}/videos/{id}/"),
            })
        }
        _ => None,
    }
}

/// Returns the canonical cache-key URL for a supported Facebook video, reel,
/// or share link, or `None` when unsupported.
pub fn normalize_facebook_video_url(raw: &str) -> Option<String> {
    classify_facebook_url(raw).map(|target| target.cache_key().to_owned())
}

/// Builds the `plugins/video.php` URL for an already-canonical Facebook video
/// or reel URL.
pub fn plugin_request_url(canonical_url: &str) -> Option<String> {
    let url = Url::parse_with_params(
        PLUGIN_BASE_URL,
        &[("href", canonical_url), ("show_text", "true")],
    )
    .ok()?;
    Some(url.into())
}

fn html_request(client: &reqwest::Client, url: String) -> Option<reqwest::RequestBuilder> {
    let validated = validate_embed_request_url(&url)?;
    Some(
        client
            .get(validated)
            .header(reqwest::header::ACCEPT, "text/html,application/xhtml+xml")
            .header(reqwest::header::USER_AGENT, EMBED_USER_AGENT),
    )
}

async fn resolve_share_target(
    client: &reqwest::Client,
    mut current_url: String,
) -> Option<(String, String)> {
    for _ in 0..MAX_SHARE_REDIRECTS {
        let response = html_request(client, current_url.clone())?
            .send()
            .await
            .ok()?;
        if !response.status().is_redirection() {
            return None;
        }
        let location = response
            .headers()
            .get(reqwest::header::LOCATION)?
            .to_str()
            .ok()?;
        let base = Url::parse(&current_url).ok()?;
        let next = base.join(location).ok()?;
        match classify_facebook_url(next.as_str())? {
            FacebookTarget::Canonical { id, url } => return Some((id, url)),
            FacebookTarget::Share(next_share) => {
                if next_share == current_url {
                    return None;
                }
                current_url = next_share;
            }
        }
    }
    None
}

async fn fetch_plugin_html(client: &reqwest::Client, plugin_url: String) -> Option<String> {
    let mut response = html_request(client, plugin_url)?.send().await.ok()?;
    if !response.status().is_success() {
        return None;
    }
    let is_html = response
        .headers()
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|value| value.to_str().ok())
        .is_some_and(|value| value.to_ascii_lowercase().starts_with("text/html"));
    if !is_html || response.content_length().unwrap_or(0) > EMBED_MAX_BODY_BYTES as u64 {
        return None;
    }
    let mut body = Vec::new();
    while let Some(chunk) = response.chunk().await.ok()? {
        if body.len() + chunk.len() > EMBED_MAX_BODY_BYTES {
            return None;
        }
        body.extend_from_slice(&chunk);
    }
    String::from_utf8(body).ok()
}

async fn fetch_embed_with_client(
    client: &reqwest::Client,
    target: FacebookTarget,
) -> Option<FacebookVideoEmbed> {
    let (canonical_id, canonical_url) = match target {
        FacebookTarget::Canonical { id, url } => (id, url),
        FacebookTarget::Share(share_url) => resolve_share_target(client, share_url).await?,
    };
    let plugin_url = plugin_request_url(&canonical_url)?;
    let html = fetch_plugin_html(client, plugin_url).await?;
    parse_plugin_html(&html, &canonical_id, &canonical_url)
}

/// Validates that a media or image URL is a safe HTTPS URL on `*.fbcdn.net`.
pub fn is_fbcdn_url(raw: &str) -> bool {
    fbcdn_url(raw).is_some()
}

fn fbcdn_url(raw: &str) -> Option<String> {
    if raw.is_empty() || raw.chars().any(|ch| ch.is_whitespace() || ch.is_control()) {
        return None;
    }
    let parsed = Url::parse(raw).ok()?;
    if parsed.scheme() != "https" || !parsed.username().is_empty() || parsed.password().is_some() {
        return None;
    }
    let Host::Domain(domain) = parsed.host()? else {
        return None;
    };
    let lower = domain.trim_end_matches('.').to_ascii_lowercase();
    if !lower.ends_with(".fbcdn.net") || lower.len() <= ".fbcdn.net".len() {
        return None;
    }
    Some(parsed.into())
}

fn extract_json_string_field(html: &str, key: &str) -> Option<String> {
    let needle = format!("\"{key}\":\"");
    let start = html.find(&needle)? + needle.len() - 1;
    let bytes = html.as_bytes();
    let mut i = start + 1;
    let mut escaped = false;
    while i < bytes.len() {
        let b = bytes[i];
        if escaped {
            escaped = false;
        } else if b == b'\\' {
            escaped = true;
        } else if b == b'"' {
            let slice = &html[start..=i];
            return serde_json::from_str::<String>(slice).ok();
        }
        i += 1;
    }
    None
}

fn extract_json_number_field(html: &str, key: &str) -> Option<f64> {
    let needle = format!("\"{key}\":");
    let start = html.find(&needle)? + needle.len();
    let rest = &html[start..];
    let end = rest
        .bytes()
        .take_while(|b| b.is_ascii_digit() || *b == b'.')
        .count();
    if end == 0 {
        return None;
    }
    let value: f64 = rest[..end].parse().ok()?;
    (value.is_finite() && value > 0.0).then_some(value)
}

fn decode_html_entities(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut rest = input;
    while let Some(amp) = rest.find('&') {
        out.push_str(&rest[..amp]);
        rest = &rest[amp..];
        let Some(semi) = rest[..rest.len().min(12)].find(';') else {
            out.push('&');
            rest = &rest[1..];
            continue;
        };
        let entity = &rest[1..semi];
        let decoded = match entity {
            "amp" => Some("&".to_owned()),
            "lt" => Some("<".to_owned()),
            "gt" => Some(">".to_owned()),
            "quot" => Some("\"".to_owned()),
            "apos" => Some("'".to_owned()),
            "nbsp" => Some(" ".to_owned()),
            _ if entity.starts_with("#x") || entity.starts_with("#X") => {
                u32::from_str_radix(&entity[2..], 16)
                    .ok()
                    .and_then(char::from_u32)
                    .map(|c| c.to_string())
            }
            _ if entity.starts_with('#') => entity[1..]
                .parse::<u32>()
                .ok()
                .and_then(char::from_u32)
                .map(|c| c.to_string()),
            _ => None,
        };
        if let Some(ch) = decoded {
            out.push_str(&ch);
            rest = &rest[semi + 1..];
        } else {
            out.push('&');
            rest = &rest[1..];
        }
    }
    out.push_str(rest);
    out
}

fn extract_attr(tag: &str, attr: &str) -> Option<String> {
    let needle = format!("{attr}=\"");
    let start = tag.find(&needle)? + needle.len();
    let end = tag[start..].find('"')?;
    Some(decode_html_entities(&tag[start..start + end]))
}

fn extract_images_and_author(html: &str) -> (Option<String>, Option<String>, Option<String>) {
    static IMG_RE: OnceLock<Regex> = OnceLock::new();
    static AUTHOR_LINK_RE: OnceLock<Regex> = OnceLock::new();

    let img_re = IMG_RE.get_or_init(|| Regex::new(r"<img\b[^>]*>").expect("valid img regex"));
    let mut poster_url: Option<String> = None;
    let mut avatar_url: Option<String> = None;
    let mut author_name: Option<String> = None;

    for matched in img_re.find_iter(html) {
        let tag = matched.as_str();
        let Some(src) = extract_attr(tag, "src").and_then(|s| fbcdn_url(&s)) else {
            continue;
        };
        let aria_label = extract_attr(tag, "aria-label").map(|s| s.trim().to_owned());
        let is_avatar =
            tag.contains("role=\"img\"") && aria_label.as_deref().is_some_and(|s| !s.is_empty());
        if is_avatar {
            if avatar_url.is_none() {
                avatar_url = Some(src);
            }
            if author_name.is_none() {
                author_name = aria_label;
            }
        } else if poster_url.is_none() && !is_chrome_asset(&src) {
            poster_url = Some(src);
        }
    }

    if author_name.is_none() {
        let author_re = AUTHOR_LINK_RE.get_or_init(|| {
            Regex::new(r#"<a\b[^>]*title="([^"]+)"[^>]*href="[^"]*ref=embed_video[^"]*""#)
                .expect("valid author link regex")
        });
        if let Some(caps) = author_re.captures(html) {
            let candidate = decode_html_entities(&caps[1]).trim().to_owned();
            if !candidate.is_empty() {
                author_name = Some(candidate);
            }
        }
    }

    let author_name = author_name.map(|name| truncate_chars(&name, MAX_AUTHOR_CHARS));
    (poster_url, avatar_url, author_name)
}

fn extract_balanced_div_inner<'a>(html: &'a str, marker: &str) -> Option<&'a str> {
    let marker_pos = html.find(marker)?;
    let open_end = html[marker_pos..].find('>')? + marker_pos + 1;
    let mut depth: usize = 1;
    let mut idx = open_end;
    let bytes = html.as_bytes();
    while idx < bytes.len() {
        let Some(rel) = html[idx..].find('<') else {
            break;
        };
        let tag_start = idx + rel;
        let rest = &html[tag_start..];
        if rest.starts_with("<div")
            && rest
                .as_bytes()
                .get(4)
                .is_some_and(|b| b.is_ascii_whitespace() || *b == b'>')
        {
            depth += 1;
            idx = tag_start + 4;
        } else if rest.starts_with("</div>") {
            depth -= 1;
            if depth == 0 {
                return Some(&html[open_end..tag_start]);
            }
            idx = tag_start + 6;
        } else {
            idx = tag_start + 1;
        }
    }
    None
}

fn extract_caption_text(html: &str) -> String {
    static HIDE_RE: OnceLock<Regex> = OnceLock::new();
    static LINK_RE: OnceLock<Regex> = OnceLock::new();
    static BREAK_RE: OnceLock<Regex> = OnceLock::new();
    static TAG_RE: OnceLock<Regex> = OnceLock::new();

    let Some(raw) = extract_balanced_div_inner(html, "class=\"text_exposed_root\"")
        .or_else(|| extract_balanced_div_inner(html, "userContent"))
    else {
        return String::new();
    };

    let hide_re = HIDE_RE.get_or_init(|| {
        Regex::new(r#"(?s)<span\b[^>]*class="text_exposed_hide"[^>]*>.*?</span>"#)
            .expect("valid hide regex")
    });
    let link_re = LINK_RE.get_or_init(|| {
        Regex::new(r#"(?s)<span\b[^>]*class="text_exposed_link"[^>]*>.*?</span>"#)
            .expect("valid link regex")
    });
    let break_re = BREAK_RE
        .get_or_init(|| Regex::new(r"(?i)</p\s*>|<br\s*/?>|</div\s*>").expect("valid break regex"));
    let tag_re = TAG_RE.get_or_init(|| Regex::new(r"(?s)<[^>]+>").expect("valid tag regex"));

    let cleaned = hide_re.replace_all(raw, "");
    let cleaned = link_re.replace_all(&cleaned, "");
    let cleaned = break_re.replace_all(&cleaned, "\n");
    let stripped = tag_re.replace_all(&cleaned, "");
    let decoded = decode_html_entities(&stripped);

    let mut lines: Vec<String> = Vec::new();
    for line in decoded.lines() {
        let collapsed: String = line.split_whitespace().collect::<Vec<_>>().join(" ");
        if collapsed.is_empty() {
            if lines.last().is_some_and(|prev| !prev.is_empty()) {
                lines.push(String::new());
            }
        } else {
            lines.push(collapsed);
        }
    }
    while lines.last().is_some_and(|line| line.is_empty()) {
        lines.pop();
    }
    let text = lines.join("\n");
    truncate_chars(&text, MAX_TEXT_CHARS)
}

fn truncate_chars(value: &str, max_chars: usize) -> String {
    let mut chars = value.chars();
    let prefix: String = chars.by_ref().take(max_chars).collect();
    if chars.next().is_some() {
        format!("{prefix}…")
    } else {
        prefix
    }
}

fn is_chrome_asset(url: &str) -> bool {
    if url.contains("/images/emoji.php/") || url.contains("/rsrc.php/") {
        return true;
    }
    Url::parse(url)
        .ok()
        .and_then(|parsed| parsed.host_str().map(str::to_ascii_lowercase))
        .is_some_and(|host| host.starts_with("static."))
}

/// Parses Facebook `plugins/video.php` HTML for a validated canonical video or
/// reel URL.
pub fn parse_plugin_html(
    html: &str,
    canonical_id: &str,
    canonical_url: &str,
) -> Option<FacebookVideoEmbed> {
    let Some(FacebookTarget::Canonical {
        url: validated_canonical,
        ..
    }) = classify_facebook_url(canonical_url)
    else {
        return None;
    };

    let video_src = extract_json_string_field(html, "hd_src")
        .and_then(|s| fbcdn_url(&s))
        .or_else(|| extract_json_string_field(html, "sd_src").and_then(|s| fbcdn_url(&s)))?;

    let id = extract_json_string_field(html, "video_id")
        .filter(|s| is_numeric_id(s))
        .unwrap_or_else(|| canonical_id.to_owned());

    let raw_width = extract_json_number_field(html, "original_width")
        .filter(|n| *n <= 16_384.0)
        .map(|n| n.round() as u32)
        .filter(|n| *n > 0);
    let raw_height = extract_json_number_field(html, "original_height")
        .filter(|n| *n <= 16_384.0)
        .map(|n| n.round() as u32)
        .filter(|n| *n > 0);
    let (width, height, aspect_ratio) = match (raw_width, raw_height) {
        (Some(w), Some(h)) => {
            let ratio = f64::from(w) / f64::from(h);
            if (0.1..=10.0).contains(&ratio) {
                (Some(w), Some(h), Some(ratio))
            } else {
                (None, None, None)
            }
        }
        _ => (
            None,
            None,
            extract_json_number_field(html, "aspect_ratio").filter(|r| (0.1..=10.0).contains(r)),
        ),
    };

    let (poster_url, avatar_url, author_name) = extract_images_and_author(html);
    let text = extract_caption_text(html);

    Some(FacebookVideoEmbed {
        id,
        url: validated_canonical.clone(),
        canonical_url: validated_canonical,
        author_name,
        avatar_url,
        text,
        video_src,
        poster_url,
        width,
        height,
        aspect_ratio,
    })
}

/// Resolves a public Facebook video, reel, or share URL and returns its direct
/// MP4 stream and card metadata.
pub async fn fetch_facebook_video_embed(url: &str) -> Option<FacebookVideoEmbed> {
    let target = classify_facebook_url(url)?;
    shared_fetcher()?.fetch(target).await
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE_PLUGIN_HTML: &str = r#"<!DOCTYPE html><html><body>
<div><img class="_1p6f _3fnw img" src="https://scontent-lga3-2.xx.fbcdn.net/v/poster.jpg?oh=1&amp;oe=2" alt="" height="889" width="500" /></div>
<div><img class="_2qgu img" src="https://scontent-lga3-2.xx.fbcdn.net/v/avatar.jpg?oh=3&amp;oe=4" alt="" aria-label="STAR AI" role="img" /><a title="STAR AI" target="_blank" href="/watch/123/?ref=embed_video">STAR AI</a></div>
<div class="_5pbx userContent"><div class="text_exposed_root"><p>Christmas Eve on the porch. <span class="_5mfr"><span class="_6qdm">🎄</span></span></p><p>It&#039;s &quot;Silent Night&quot; &amp; snow.</p><span class="text_exposed_hide">...</span><div class="text_exposed_show"><p>Second part <span class="_6qdm">😅</span></p></div></div></div>
<script>{"video_id":"1454507203502087","aspect_ratio":0.5625,"hd_src":"https:\/\/video-lga3-2.xx.fbcdn.net\/o1\/v\/clip_720.mp4?oh=1&oe=2","sd_src":"https:\/\/video-lga3-2.xx.fbcdn.net\/o1\/v\/clip_360.mp4?oh=1&oe=2","original_height":1920,"original_width":1080}</script>
</body></html>"#;

    #[test]
    fn classifies_supported_facebook_video_reel_and_share_urls() {
        assert_eq!(
            classify_facebook_url("https://www.facebook.com/share/v/1CYBXkV3oe/"),
            Some(FacebookTarget::Share(
                "https://www.facebook.com/share/v/1CYBXkV3oe/".to_owned()
            ))
        );
        assert_eq!(
            classify_facebook_url("https://m.facebook.com/share/r/abc_123-XYZ/?mibextid=foo"),
            Some(FacebookTarget::Share(
                "https://www.facebook.com/share/r/abc_123-XYZ/".to_owned()
            ))
        );
        assert_eq!(
            classify_facebook_url("https://fb.watch/abc123XYZ/"),
            Some(FacebookTarget::Share(
                "https://fb.watch/abc123XYZ/".to_owned()
            ))
        );
        assert_eq!(
            classify_facebook_url("https://www.facebook.com/reel/1454507203502087/?rdid=abc"),
            Some(FacebookTarget::Canonical {
                id: "1454507203502087".to_owned(),
                url: "https://www.facebook.com/reel/1454507203502087/".to_owned(),
            })
        );
        assert_eq!(
            classify_facebook_url("https://www.facebook.com/reel/%31%32%33"),
            Some(FacebookTarget::Canonical {
                id: "123".to_owned(),
                url: "https://www.facebook.com/reel/123/".to_owned(),
            })
        );
        assert_eq!(
            classify_facebook_url("https://www.facebook.com/watch/?v=1454507203502087&ref=sharing"),
            Some(FacebookTarget::Canonical {
                id: "1454507203502087".to_owned(),
                url: "https://www.facebook.com/watch/?v=1454507203502087".to_owned(),
            })
        );
        assert_eq!(
            classify_facebook_url("https://facebook.com/some.page/videos/my-clip/9876543210/"),
            Some(FacebookTarget::Canonical {
                id: "9876543210".to_owned(),
                url: "https://www.facebook.com/some.page/videos/9876543210/".to_owned(),
            })
        );
        assert_eq!(
            classify_facebook_url("https://www.facebook.com/video.php?v=55555"),
            Some(FacebookTarget::Canonical {
                id: "55555".to_owned(),
                url: "https://www.facebook.com/watch/?v=55555".to_owned(),
            })
        );

        assert!(classify_facebook_url("https://www.facebook.com/somepage").is_none());
        assert!(classify_facebook_url("https://www.facebook.com/groups/12345").is_none());
        assert!(classify_facebook_url("https://facebook.com.evil.example/reel/123").is_none());
        assert!(classify_facebook_url("https://user:pass@www.facebook.com/reel/123").is_none());
        assert!(classify_facebook_url("ftp://www.facebook.com/reel/123").is_none());
        assert!(classify_facebook_url("https://www.facebook.com/reel/notanumber").is_none());
        assert!(classify_facebook_url("https://www.facebook.com/share/p/1CYBXkV3oe/").is_none());
        assert!(classify_facebook_url("https://www.facebook.com:4443/reel/123").is_none());
        assert!(classify_facebook_url("https://www.facebook.com/reel/١٢٣").is_none());
    }

    #[test]
    fn parses_plugin_html_and_prefers_hd_stream() {
        let embed = parse_plugin_html(
            SAMPLE_PLUGIN_HTML,
            "1454507203502087",
            "https://www.facebook.com/reel/1454507203502087/",
        )
        .expect("should parse sample plugin html");

        assert_eq!(embed.id, "1454507203502087");
        assert_eq!(embed.url, "https://www.facebook.com/reel/1454507203502087/");
        assert_eq!(embed.author_name.as_deref(), Some("STAR AI"));
        assert_eq!(
            embed.avatar_url.as_deref(),
            Some("https://scontent-lga3-2.xx.fbcdn.net/v/avatar.jpg?oh=3&oe=4")
        );
        assert_eq!(
            embed.poster_url.as_deref(),
            Some("https://scontent-lga3-2.xx.fbcdn.net/v/poster.jpg?oh=1&oe=2")
        );
        assert_eq!(
            embed.video_src,
            "https://video-lga3-2.xx.fbcdn.net/o1/v/clip_720.mp4?oh=1&oe=2"
        );
        assert_eq!(embed.width, Some(1080));
        assert_eq!(embed.height, Some(1920));
        assert_eq!(
            embed.text,
            "Christmas Eve on the porch. 🎄\nIt's \"Silent Night\" & snow.\nSecond part 😅"
        );
    }

    #[test]
    fn falls_back_to_sd_drops_chrome_posters_and_clamps_extreme_aspect() {
        let html = r#"
<img class="_1p6f" src="https://static.xx.fbcdn.net/rsrc.php/v3/y1/r/placeholder.gif" />
<div class="_5pbx userContent" data-ft="&#123;&quot;tn&quot;:&quot;K&quot;&#125;"><p>Short caption &amp; info</p></div>
<script>{"sd_src":"https:\/\/video.xx.fbcdn.net\/sd.mp4","hd_src":"https:\/\/video.xx.fbcdn.net\/hd.mp4","original_width":1,"original_height":16384}</script>
"#;
        let embed = parse_plugin_html(html, "42", "https://www.facebook.com/watch/?v=42")
            .expect("should parse hd_src even when sd_src appears first");
        assert_eq!(embed.video_src, "https://video.xx.fbcdn.net/hd.mp4");
        assert_eq!(embed.poster_url, None);
        assert_eq!(embed.width, None);
        assert_eq!(embed.height, None);
        assert_eq!(embed.aspect_ratio, None);
        assert_eq!(embed.text, "Short caption & info");

        let sd_only = r#"<script>{"hd_src":null,"sd_src":"https:\/\/video.xx.fbcdn.net\/sd.mp4","aspect_ratio":1.777}</script>"#;
        let embed = parse_plugin_html(sd_only, "42", "https://www.facebook.com/watch/?v=42")
            .expect("should fall back to sd_src");
        assert_eq!(embed.video_src, "https://video.xx.fbcdn.net/sd.mp4");
        assert_eq!(embed.aspect_ratio, Some(1.777));

        let off_cdn = r#"<script>{"hd_src":"https:\/\/evil.example\/clip.mp4","sd_src":"https:\/\/fbcdn.net.evil.example\/clip.mp4"}</script>"#;
        assert!(parse_plugin_html(off_cdn, "42", "https://www.facebook.com/watch/?v=42").is_none());
        assert!(parse_plugin_html(sd_only, "42", "https://evil.example/watch/?v=42").is_none());
    }

    #[test]
    fn plugin_request_uses_generic_user_agent_and_encoded_href() {
        let url = plugin_request_url("https://www.facebook.com/reel/1454507203502087/").unwrap();
        assert_eq!(
            url,
            "https://www.facebook.com/plugins/video.php?href=https%3A%2F%2Fwww.facebook.com%2Freel%2F1454507203502087%2F&show_text=true"
        );
        let request = html_request(&reqwest::Client::new(), url)
            .unwrap()
            .build()
            .unwrap();
        let ua = request.headers()[reqwest::header::USER_AGENT]
            .to_str()
            .unwrap();
        assert_eq!(ua, EMBED_USER_AGENT);
        assert!(!ua.to_ascii_lowercase().contains("synara"));
    }

    #[tokio::test]
    async fn share_redirect_off_facebook_fails_closed() {
        let server = wiremock::MockServer::start().await;
        wiremock::Mock::given(wiremock::matchers::method("GET"))
            .respond_with(
                wiremock::ResponseTemplate::new(302)
                    .insert_header("Location", "https://evil.example/reel/1454507203502087/"),
            )
            .mount(&server)
            .await;
        let client = reqwest::Client::builder()
            .redirect(reqwest::redirect::Policy::none())
            .build()
            .unwrap();
        assert!(resolve_share_target(&client, server.uri()).await.is_none());
    }
}
