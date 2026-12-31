//! X post embeds: URL classification, embed token derivation, SSRF-guarded
//! syndication JSON fetching, and CDN-pinned parsing shared by desktop and iOS.

use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};

use regex::Regex;
use serde::Serialize;
use serde_json::Value;
use url::{Host, Url};

use crate::ssrf::{
    build_embed_http_client, validate_embed_request_url, EMBED_MAX_BODY_BYTES, EMBED_USER_AGENT,
};

const SYNDICATION_URL: &str = "https://cdn.syndication.twimg.com/tweet-result";
const MAX_POST_ID_DIGITS: usize = 20;
const MAX_TOKEN_CHARS: usize = 32;
const MAX_CONCURRENT_FETCHES: usize = 6;
const MAX_TEXT_UTF16_UNITS: usize = 1000;
const MAX_MEDIA: usize = 4;

const X_HOSTS: &[&str] = &[
    "x.com",
    "www.x.com",
    "mobile.x.com",
    "twitter.com",
    "www.twitter.com",
    "mobile.twitter.com",
];
pub const VIDEO_HOST: &str = "video.twimg.com";
pub const IMAGE_HOST: &str = "pbs.twimg.com";

/// Classified X status link and its derived syndication token.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct XPostTarget {
    pub id: String,
    pub token: String,
    pub url: String,
}

/// Media attachment kind inside an X post.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum XPostMediaKind {
    Photo,
    Video,
    Gif,
}

/// Validated, CDN-pinned media entry from an X post.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct XPostMedia {
    pub kind: XPostMediaKind,
    pub url: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub poster_url: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub width: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub height: Option<f64>,
}

/// Parsed X post card metadata.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct XPostEmbed {
    pub id: String,
    pub url: String,
    pub author_name: String,
    pub author_handle: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub avatar_url: Option<String>,
    pub text: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub created_at: Option<String>,
    pub media: Vec<XPostMedia>,
}

type InFlight = Arc<tokio::sync::OnceCell<Option<String>>>;

struct XEmbedFetcher {
    client: reqwest::Client,
    fetches: tokio::sync::Semaphore,
    in_flight: Mutex<HashMap<String, InFlight>>,
}

impl XEmbedFetcher {
    fn new() -> Option<Self> {
        Some(Self {
            client: build_embed_http_client()?,
            fetches: tokio::sync::Semaphore::new(MAX_CONCURRENT_FETCHES),
            in_flight: Mutex::new(HashMap::new()),
        })
    }

    async fn fetch(&self, url: String) -> Option<String> {
        let cell = {
            let Ok(mut in_flight) = self.in_flight.lock() else {
                return None;
            };
            in_flight.entry(url.clone()).or_default().clone()
        };
        let result = cell
            .get_or_init(|| async {
                let _permit = self.fetches.acquire().await.ok()?;
                fetch_post_with_client(&self.client, url.clone()).await
            })
            .await
            .clone();
        if let Ok(mut in_flight) = self.in_flight.lock() {
            if in_flight
                .get(&url)
                .is_some_and(|current| Arc::ptr_eq(current, &cell))
            {
                in_flight.remove(&url);
            }
        }
        result
    }
}

fn shared_fetcher() -> Option<&'static XEmbedFetcher> {
    static FETCHER: OnceLock<Option<XEmbedFetcher>> = OnceLock::new();
    FETCHER.get_or_init(XEmbedFetcher::new).as_ref()
}

pub fn is_post_id(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= MAX_POST_ID_DIGITS
        && value.bytes().all(|byte| byte.is_ascii_digit())
}

pub fn is_token(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= MAX_TOKEN_CHARS
        && value
            .bytes()
            .all(|byte| byte.is_ascii_digit() || byte.is_ascii_lowercase())
}

/// Extracts the numeric post id from an `x.com` or `twitter.com` status URL.
pub fn extract_x_post_id(raw: &str) -> Option<String> {
    static STATUS_PATH_RE: OnceLock<Regex> = OnceLock::new();
    let parsed = Url::parse(raw.trim()).ok()?;
    if parsed.scheme() != "https" && parsed.scheme() != "http" {
        return None;
    }
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return None;
    }
    let host = parsed.host_str()?.to_ascii_lowercase();
    if !X_HOSTS.contains(&host.as_str()) {
        return None;
    }
    let re = STATUS_PATH_RE.get_or_init(|| {
        Regex::new(r"^/(?:[A-Za-z0-9_]{1,15}|i(?:/web)?)/status(?:es)?/(\d{1,20})(?:/|$)")
            .expect("valid X status regex")
    });
    let caps = re.captures(parsed.path())?;
    let id = caps.get(1)?.as_str();
    is_post_id(id).then(|| id.to_owned())
}

/// Extracts an X status link target and derives its syndication token.
pub fn extract_x_post_target(raw: &str) -> Option<XPostTarget> {
    let id = extract_x_post_id(raw)?;
    let token = derive_x_embed_token(&id);
    is_token(&token).then(|| XPostTarget {
        id,
        token,
        url: raw.trim().to_owned(),
    })
}

/// Derives X's embed syndication token:
/// `((Number(id) / 1e15) * Math.PI).toString(36)` with `0` and `.` stripped.
pub fn derive_x_embed_token(id: &str) -> String {
    let parsed = id.parse::<f64>().unwrap_or(f64::NAN);
    let value = (parsed / 1e15_f64) * std::f64::consts::PI;
    js_radix_string(value, 36)
        .chars()
        .filter(|&ch| ch != '0' && ch != '.')
        .collect()
}

/// Matches ECMAScript `Number.prototype.toString(radix)` for finite doubles
/// (rounded half-to-even up to IEEE-754 precision).
pub fn js_radix_string(input: f64, radix: u32) -> String {
    if !input.is_finite() || !(2..=36).contains(&radix) {
        return if input.is_nan() {
            "NaN".to_owned()
        } else if input < 0.0 {
            "-Infinity".to_owned()
        } else {
            "Infinity".to_owned()
        };
    }
    const DIGITS: &[u8] = b"0123456789abcdefghijklmnopqrstuvwxyz";
    let base = f64::from(radix);
    let negative = input < 0.0;
    let value = input.abs();
    let mut integer = value.floor();
    let mut fraction = value - integer;
    let mut delta = f64::MIN_POSITIVE.max(0.5 * (value.next_up() - value));
    // Match `Double.leastNonzeroMagnitude` for subnormals near zero.
    if value == 0.0 {
        delta = f64::from_bits(1);
    }
    let mut fraction_digits: Vec<u32> = Vec::new();
    if fraction >= delta {
        loop {
            fraction *= base;
            delta *= base;
            let digit = fraction as u32;
            fraction_digits.push(digit);
            fraction -= f64::from(digit);
            if (fraction > 0.5 || (fraction == 0.5 && digit & 1 == 1)) && fraction + delta > 1.0 {
                loop {
                    let Some(last) = fraction_digits.pop() else {
                        integer += 1.0;
                        break;
                    };
                    if last + 1 < radix {
                        fraction_digits.push(last + 1);
                        break;
                    }
                }
                break;
            }
            if fraction < delta {
                break;
            }
        }
    }

    let mut integer_digits: Vec<u8> = Vec::new();
    while integer / base >= 9_007_199_254_740_992.0 {
        integer /= base;
        integer_digits.push(b'0');
    }
    loop {
        let remainder = integer % base;
        integer_digits.push(DIGITS[remainder as usize]);
        integer = (integer - remainder) / base;
        if integer <= 0.0 {
            break;
        }
    }

    let mut result = if negative {
        "-".to_owned()
    } else {
        String::new()
    };
    for &b in integer_digits.iter().rev() {
        result.push(b as char);
    }
    if !fraction_digits.is_empty() {
        result.push('.');
        for d in fraction_digits {
            result.push(DIGITS[d as usize] as char);
        }
    }
    result
}

/// Builds the fixed X syndication URL for a validated id and base36 token.
pub fn syndication_url(id: &str, token: &str) -> Option<String> {
    (is_post_id(id) && is_token(token))
        .then(|| format!("{SYNDICATION_URL}?id={id}&lang=en&token={token}"))
}

fn post_request(client: &reqwest::Client, url: String) -> Option<reqwest::RequestBuilder> {
    let validated = validate_embed_request_url(&url)?;
    Some(
        client
            .get(validated)
            .header(reqwest::header::ACCEPT, "application/json")
            .header(reqwest::header::USER_AGENT, EMBED_USER_AGENT),
    )
}

async fn fetch_post_with_client(client: &reqwest::Client, url: String) -> Option<String> {
    let mut response = post_request(client, url)?.send().await.ok()?;
    if !response.status().is_success() {
        return None;
    }
    let is_json = response
        .headers()
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|value| value.to_str().ok())
        .is_some_and(|value| value.to_ascii_lowercase().starts_with("application/json"));
    if !is_json || response.content_length().unwrap_or(0) > EMBED_MAX_BODY_BYTES as u64 {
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

fn on_exact_https_host(value: Option<&Value>, host: &str) -> Option<String> {
    let raw = value?.as_str()?;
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
    (domain.trim_end_matches('.').eq_ignore_ascii_case(host)).then(|| raw.to_owned())
}

fn positive_f64(value: Option<&Value>) -> Option<f64> {
    let n = value?.as_f64()?;
    (n.is_finite() && n > 0.0).then_some(n)
}

fn best_mp4(video_info: Option<&Value>) -> Option<String> {
    let variants = video_info?.get("variants")?.as_array()?;
    let mut best: Option<(String, f64)> = None;
    for variant in variants {
        if variant.get("content_type").and_then(Value::as_str) != Some("video/mp4") {
            continue;
        }
        let Some(url) = on_exact_https_host(variant.get("url"), VIDEO_HOST) else {
            continue;
        };
        let bitrate = variant
            .get("bitrate")
            .and_then(Value::as_f64)
            .unwrap_or(0.0);
        if best
            .as_ref()
            .is_none_or(|(_, best_rate)| bitrate > *best_rate)
        {
            best = Some((url, bitrate));
        }
    }
    best.map(|(url, _)| url)
}

fn parse_media(raw: &Value) -> Option<XPostMedia> {
    let info = raw.get("original_info");
    let width = positive_f64(info.and_then(|v| v.get("width")));
    let height = positive_f64(info.and_then(|v| v.get("height")));
    let image = on_exact_https_host(raw.get("media_url_https"), IMAGE_HOST);
    match raw.get("type").and_then(Value::as_str)? {
        "photo" => image.map(|url| XPostMedia {
            kind: XPostMediaKind::Photo,
            url,
            poster_url: None,
            width,
            height,
        }),
        "video" => best_mp4(raw.get("video_info")).map(|url| XPostMedia {
            kind: XPostMediaKind::Video,
            url,
            poster_url: image,
            width,
            height,
        }),
        "animated_gif" => best_mp4(raw.get("video_info")).map(|url| XPostMedia {
            kind: XPostMediaKind::Gif,
            url,
            poster_url: image,
            width,
            height,
        }),
        _ => None,
    }
}

fn display_text(post: &Value) -> String {
    let raw = post.get("text").and_then(Value::as_str).unwrap_or("");
    let mut text = raw.to_owned();
    if let Some(range) = post.get("display_text_range").and_then(Value::as_array) {
        if range.len() >= 2 {
            if let (Some(start), Some(end)) = (range[0].as_f64(), range[1].as_f64()) {
                let scalars: Vec<char> = raw.chars().collect();
                let lower = (start.max(0.0) as usize).min(scalars.len());
                let upper = (end.max(0.0) as usize).min(scalars.len());
                text = if lower < upper {
                    scalars[lower..upper].iter().collect()
                } else {
                    String::new()
                };
            }
        }
    }
    if let Some(urls) = post
        .get("entities")
        .and_then(|e| e.get("urls"))
        .and_then(Value::as_array)
    {
        for entry in urls {
            if let (Some(short), Some(expanded)) = (
                entry.get("url").and_then(Value::as_str),
                entry.get("expanded_url").and_then(Value::as_str),
            ) {
                text = text.replace(short, expanded);
            }
        }
    }
    let decoded = text
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">");
    let trimmed = decoded.trim();
    let total_utf16: usize = trimmed.chars().map(char::len_utf16).sum();
    if total_utf16 <= MAX_TEXT_UTF16_UNITS {
        return trimmed.to_owned();
    }
    let mut clipped = String::new();
    let mut units = 0usize;
    for ch in trimmed.chars() {
        units += ch.len_utf16();
        if units > MAX_TEXT_UTF16_UNITS {
            break;
        }
        clipped.push(ch);
    }
    clipped.push('…');
    clipped
}

/// Parses X's syndication JSON payload into a CDN-pinned [`XPostEmbed`].
pub fn parse_x_post_json(raw_json: &str, canonical_url: &str) -> Option<XPostEmbed> {
    let value: Value = serde_json::from_str(raw_json).ok()?;
    if value.get("__typename").and_then(Value::as_str) != Some("Tweet") {
        return None;
    }
    let id = value.get("id_str").and_then(Value::as_str)?;
    let user = value.get("user")?;
    let handle = user.get("screen_name").and_then(Value::as_str)?;
    let author_name = user
        .get("name")
        .and_then(Value::as_str)
        .unwrap_or(handle)
        .to_owned();
    let media: Vec<XPostMedia> = value
        .get("mediaDetails")
        .and_then(Value::as_array)
        .map(|items| {
            items
                .iter()
                .filter_map(parse_media)
                .take(MAX_MEDIA)
                .collect()
        })
        .unwrap_or_default();
    Some(XPostEmbed {
        id: id.to_owned(),
        url: canonical_url.to_owned(),
        author_name,
        author_handle: handle.to_owned(),
        avatar_url: on_exact_https_host(user.get("profile_image_url_https"), IMAGE_HOST),
        text: display_text(&value),
        created_at: value
            .get("created_at")
            .and_then(Value::as_str)
            .map(ToOwned::to_owned),
        media,
    })
}

/// Fetches raw syndication JSON text for a validated id and token.
pub async fn fetch_x_post_raw_json(id: &str, token: &str) -> Option<String> {
    let url = syndication_url(id, token)?;
    shared_fetcher()?.fetch(url).await
}

/// Fetches and parses an X post card directly from an `x.com` or `twitter.com`
/// status URL.
pub async fn fetch_x_post_embed(url: &str) -> Option<XPostEmbed> {
    let target = extract_x_post_target(url)?;
    let raw_json = fetch_x_post_raw_json(&target.id, &target.token).await?;
    parse_x_post_json(&raw_json, &target.url)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_numeric_ids_and_base36_tokens_build_a_request() {
        assert_eq!(
            syndication_url("20", "6dq1a2xwd93").as_deref(),
            Some("https://cdn.syndication.twimg.com/tweet-result?id=20&lang=en&token=6dq1a2xwd93")
        );
        assert!(syndication_url("", "a").is_none());
        assert!(syndication_url("20", "").is_none());
        assert!(syndication_url("20&x=1", "a").is_none());
        assert!(syndication_url("123456789012345678901", "a").is_none());
        assert!(syndication_url("20", "A").is_none());
        assert!(syndication_url("20", "a.b").is_none());
        assert!(syndication_url("20", &"a".repeat(33)).is_none());
        assert!(syndication_url("２０", "a").is_none());
    }

    #[test]
    fn status_links_and_tokens_match_v8() {
        assert_eq!(
            extract_x_post_id("https://x.com/example/status/1700000000000000001").as_deref(),
            Some("1700000000000000001")
        );
        assert_eq!(
            extract_x_post_id("https://mobile.x.com/example/status/20/video/1").as_deref(),
            Some("20")
        );
        assert_eq!(
            extract_x_post_id("https://x.com/i/web/status/20").as_deref(),
            Some("20")
        );
        assert!(extract_x_post_id("https://x.com.evil.example/a/status/20").is_none());
        assert!(extract_x_post_id("https://user@x.com/a/status/20").is_none());
        assert_eq!(derive_x_embed_token("20"), "6dq1a2xwd93");
        assert_eq!(derive_x_embed_token("1700000000000000001"), "44cpgxmyurn");
        assert_eq!(derive_x_embed_token("1849392023712358400"), "4he1b624r69");
        assert_eq!(derive_x_embed_token("463440424141459456"), "14fxvks611f");
        assert_eq!(js_radix_string(0.5, 36), "0.i");
        assert_eq!(js_radix_string(0.5, 2), "0.1");
        assert_eq!(js_radix_string(255.0, 16), "ff");
        assert_eq!(js_radix_string(1.0 / 3.0, 36), "0.c");
        assert_eq!(js_radix_string(-4.35, 36), "-4.cllllllllk");
    }

    #[test]
    fn parses_video_post_and_pins_cdn_hosts() {
        let json = serde_json::json!({
            "__typename": "Tweet",
            "id_str": "1700000000000000001",
            "text": "Launch day &amp; more https://t.co/abc https://t.co/media",
            "display_text_range": [0, 38],
            "entities": {"urls": [{"url": "https://t.co/abc", "expanded_url": "https://example.org/launch"}]},
            "created_at": "2026-10-01T12:00:00.000Z",
            "user": {
                "name": "Example",
                "screen_name": "example",
                "profile_image_url_https": "https://pbs.twimg.com/profile_images/1/a_normal.jpg",
            },
            "mediaDetails": [{
                "type": "video",
                "media_url_https": "https://pbs.twimg.com/ext_tw_video_thumb/1/pu/img/poster.jpg",
                "original_info": {"width": 1280, "height": 720},
                "video_info": {
                    "variants": [
                        {"content_type": "application/x-mpegURL", "url": "https://video.twimg.com/a.m3u8"},
                        {"bitrate": 832000, "content_type": "video/mp4", "url": "https://video.twimg.com/low.mp4"},
                        {"bitrate": 2176000, "content_type": "video/mp4", "url": "https://video.twimg.com/high.mp4"},
                        {"bitrate": 9000000, "content_type": "video/mp4", "url": "https://evil.example/x.mp4"},
                    ]
                }
            }]
        })
        .to_string();
        let post = parse_x_post_json(&json, "https://x.com/example/status/1700000000000000001")
            .expect("valid post");
        assert_eq!(post.author_handle, "example");
        assert_eq!(post.text, "Launch day & more https://example.org/launch");
        assert_eq!(post.media.len(), 1);
        assert_eq!(post.media[0].kind, XPostMediaKind::Video);
        assert_eq!(post.media[0].url, "https://video.twimg.com/high.mp4");
        assert_eq!(
            post.media[0].poster_url.as_deref(),
            Some("https://pbs.twimg.com/ext_tw_video_thumb/1/pu/img/poster.jpg")
        );
    }

    #[test]
    fn the_request_sends_a_generic_user_agent_without_app_name_or_version() {
        let request = post_request(
            &reqwest::Client::new(),
            syndication_url("20", "6dq1a2xwd93").unwrap(),
        )
        .unwrap()
        .build()
        .unwrap();
        let user_agent = request.headers()[reqwest::header::USER_AGENT]
            .to_str()
            .unwrap();
        assert_eq!(user_agent, EMBED_USER_AGENT);
        assert!(!user_agent.to_ascii_lowercase().contains("synara"));
        assert!(!user_agent.contains(env!("CARGO_PKG_VERSION")));
        assert_eq!(
            request.headers()[reqwest::header::ACCEPT],
            "application/json"
        );
    }
}
