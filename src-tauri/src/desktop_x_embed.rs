//! X post embeds: fetches a post's public JSON from X's embed syndication
//! endpoint for the renderer, which parses it and draws the post and its
//! video. The endpoint only allows `platform.twitter.com` as a CORS origin,
//! so the request has to come from here rather than the webview.
//!
//! Only a numeric post id and its derived token cross the bridge, so the
//! renderer cannot point this request anywhere else. The response is bounded
//! in time and size and returned as text; nothing is stored.

use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

const SYNDICATION_URL: &str = "https://cdn.syndication.twimg.com/tweet-result";
const REQUEST_TIMEOUT: Duration = Duration::from_secs(10);
const MAX_BODY_BYTES: usize = 1024 * 1024;
const MAX_POST_ID_DIGITS: usize = 20;
const MAX_TOKEN_CHARS: usize = 32;
const MAX_CONCURRENT_FETCHES: usize = 6;
/// X answers a request without a User-Agent with an empty 400, so every post
/// failed to load and its card never appeared. Reuse Core's generic preview
/// User-Agent so X does not see the app name or version.
const USER_AGENT: &str = synara_core::app::link_preview::PREVIEW_USER_AGENT;

type InFlight = Arc<tokio::sync::OnceCell<Option<String>>>;

struct XEmbedFetcher {
    client: reqwest::Client,
    fetches: tokio::sync::Semaphore,
    in_flight: Mutex<HashMap<String, InFlight>>,
}

impl XEmbedFetcher {
    fn new() -> Option<Self> {
        let client = reqwest::Client::builder()
            .timeout(REQUEST_TIMEOUT)
            .connect_timeout(REQUEST_TIMEOUT)
            .redirect(reqwest::redirect::Policy::none())
            .referer(false)
            .build()
            .ok()?;
        Some(Self {
            client,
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

fn is_post_id(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= MAX_POST_ID_DIGITS
        && value.bytes().all(|byte| byte.is_ascii_digit())
}

fn is_token(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= MAX_TOKEN_CHARS
        && value
            .bytes()
            .all(|byte| byte.is_ascii_digit() || byte.is_ascii_lowercase())
}

fn syndication_url(id: &str, token: &str) -> Option<String> {
    (is_post_id(id) && is_token(token))
        .then(|| format!("{SYNDICATION_URL}?id={id}&lang=en&token={token}"))
}

fn post_request(client: &reqwest::Client, url: String) -> reqwest::RequestBuilder {
    client
        .get(url)
        .header(reqwest::header::ACCEPT, "application/json")
        .header(reqwest::header::USER_AGENT, USER_AGENT)
}

async fn fetch_post_with_client(client: &reqwest::Client, url: String) -> Option<String> {
    let mut response = post_request(client, url).send().await.ok()?;
    if !response.status().is_success() {
        return None;
    }
    let is_json = response
        .headers()
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|value| value.to_str().ok())
        .is_some_and(|value| value.starts_with("application/json"));
    if !is_json || response.content_length().unwrap_or(0) > MAX_BODY_BYTES as u64 {
        return None;
    }
    let mut body = Vec::new();
    while let Some(chunk) = response.chunk().await.ok()? {
        if body.len() + chunk.len() > MAX_BODY_BYTES {
            return None;
        }
        body.extend_from_slice(&chunk);
    }
    String::from_utf8(body).ok()
}

/// The post's syndication JSON as text, or `None` when the id or token is
/// malformed or X does not answer with JSON in time.
#[tauri::command]
pub async fn desktop_x_post(id: String, token: String) -> Option<String> {
    let url = syndication_url(&id, &token)?;
    shared_fetcher()?.fetch(url).await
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
    }

    #[test]
    fn the_request_sends_a_generic_user_agent_without_app_name_or_version() {
        let request = post_request(
            &reqwest::Client::new(),
            syndication_url("20", "6dq1a2xwd93").unwrap(),
        )
        .build()
        .unwrap();
        let user_agent = request.headers()[reqwest::header::USER_AGENT]
            .to_str()
            .unwrap();
        assert_eq!(
            user_agent,
            synara_core::app::link_preview::PREVIEW_USER_AGENT
        );
        assert!(!user_agent.to_ascii_lowercase().contains("synara"));
        assert!(!user_agent.contains(env!("CARGO_PKG_VERSION")));
        assert_eq!(
            request.headers()[reqwest::header::ACCEPT],
            "application/json"
        );
    }
}
