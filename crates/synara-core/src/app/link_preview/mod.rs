//! Link previews fetched by each reader's device, shared by the desktop and
//! iOS shells: when a message shows a link, the app of everyone who reads it
//! requests the linked page itself and reads its title, description, site
//! name and image from the `<head>`. Nothing goes through the homeserver, so
//! previews work in encrypted rooms too, but the site sees every reader's IP
//! address; each shell's Link previews setting says so and turns the fetch
//! off.
//!
//! Shells hand over any URL from a message, so every request is treated as
//! hostile (SSRF):
//! - only `http` and `https`, without credentials, and never a local
//!   network name (`localhost`, `.local`, `.lan`, a single label, …), which
//!   would go to mDNS or the LAN's DNS;
//! - a literal IP in the URL, and every address a host name resolves to, must
//!   be public (no loopback, private, link-local, unique-local, CGNAT,
//!   multicast, unspecified, documentation or metadata addresses, including
//!   IPv4 embedded in IPv6). The client resolves names only through
//!   [`GuardedResolver`], so the connection goes to the addresses that were
//!   checked and DNS rebinding cannot swap them; the connected peer is checked
//!   again after the response;
//! - no proxy (a proxy would resolve the name itself);
//! - redirects are followed by hand, at most [`MAX_REDIRECTS`], each target
//!   checked like the first URL;
//! - an 8 s timeout per request and [`TOTAL_TIMEOUT`] for the whole preview
//!   (every page and image hop), a 1 MiB HTML cap read in chunks that stops
//!   at `</head>`, `text/html` only; the image is capped at 5 MB, must say
//!   `image/*` and must sniff as PNG, JPEG, GIF, WebP or AVIF (never SVG);
//! - ports of other services (mail, SSH, IRC…, the list browsers refuse)
//!   are never requested; web servers on other ports are;
//! - requests carry a fixed User-Agent that names neither the app nor its
//!   version, Accept and Accept-Encoding, and nothing else: no cookies, no
//!   Referer;
//! - at most [`MAX_CONCURRENT_FETCHES`] previews fetch at once and
//!   [`MAX_CONCURRENT_FETCHES_PER_SITE`] per site, a site that ran out of
//!   time is not asked again for a few minutes, and concurrent calls for
//!   one URL share a single fetch.
//!
//! Images are kept in memory under an unguessable handle
//! ([`LinkPreviewer::image`]): desktop serves them on its `synara-media:`
//! protocol, iOS reads the bytes over UniFFI. Results are cached per URL for
//! the session; failures for a few minutes.

use std::collections::{HashMap, VecDeque};
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use regex::Regex;
use serde::Serialize;
use url::{Host, Url};

const REQUEST_TIMEOUT: Duration = Duration::from_secs(8);
const TOTAL_TIMEOUT: Duration = Duration::from_secs(10);
const MAX_CONCURRENT_FETCHES: usize = 6;
/// Fetches in flight for one site. The rest of that site's links wait for
/// their own site, not in the shared queue, so many slow links from one
/// sender cannot hold up previews of other sites.
const MAX_CONCURRENT_FETCHES_PER_SITE: usize = 2;
const MAX_SITE_TURNS: usize = 256;
const MAX_SLOW_SITES: usize = 256;
/// Bytes of the previous chunk scanned again for a `</head` or `<body` that
/// straddles two chunks.
const HEAD_SCAN_OVERLAP: usize = 8;
const MAX_REDIRECTS: usize = 3;
const MAX_HTML_BYTES: usize = 1024 * 1024;
const MAX_IMAGE_BYTES: usize = 5 * 1024 * 1024;
const MAX_URL_CHARS: usize = 2048;
const MAX_TITLE_CHARS: usize = 300;
const MAX_DESCRIPTION_CHARS: usize = 500;
const MAX_SITE_NAME_CHARS: usize = 100;
const NEGATIVE_CACHE_TTL: Duration = Duration::from_secs(5 * 60);
const MAX_CACHE_ENTRIES: usize = 512;
const MAX_STORED_IMAGES: usize = 64;
const MAX_STORED_IMAGE_BYTES: usize = 48 * 1024 * 1024;

/// What a shell draws. `image_handle_id` names an image that
/// [`LinkPreviewer::image`] returns.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LinkPreview {
    pub url: String,
    pub title: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub site_name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub image_handle_id: Option<String>,
}

// ---------------------------------------------------------------------------
// Address policy
// ---------------------------------------------------------------------------

/// Whether this device may connect to `ip` for a preview: only globally
/// routable unicast addresses.
pub fn is_public_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => is_public_ipv4(v4),
        IpAddr::V6(v6) => is_public_ipv6(v6),
    }
}

fn is_public_ipv4(ip: Ipv4Addr) -> bool {
    let [a, b, c, _] = ip.octets();
    !(a == 0 // "this network", including 0.0.0.0
        || a == 10
        || a == 127
        || (a == 100 && (64..128).contains(&b)) // CGNAT 100.64.0.0/10
        || (a == 169 && b == 254) // link-local, including 169.254.169.254
        || (a == 172 && (16..32).contains(&b))
        || (a == 192 && b == 0 && c == 0) // IETF protocol assignments
        || (a == 192 && b == 0 && c == 2) // TEST-NET-1
        || (a == 192 && b == 88 && c == 99) // 6to4 relay anycast
        || (a == 192 && b == 168)
        || (a == 198 && (b == 18 || b == 19)) // benchmarking
        || (a == 198 && b == 51 && c == 100) // TEST-NET-2
        || (a == 203 && b == 0 && c == 113) // TEST-NET-3
        || a >= 224) // multicast, reserved and broadcast
}

fn embedded_ipv4(ip: Ipv6Addr, from_segment: usize) -> Ipv4Addr {
    let s = ip.segments();
    let [h, l] = [s[from_segment], s[from_segment + 1]];
    Ipv4Addr::new((h >> 8) as u8, h as u8, (l >> 8) as u8, l as u8)
}

fn is_public_ipv6(ip: Ipv6Addr) -> bool {
    let s = ip.segments();
    // IPv4-mapped ::ffff:a.b.c.d and IPv4-compatible ::a.b.c.d (including
    // :: and ::1) carry an IPv4 address that the stack may connect to.
    if s[..5] == [0; 5] && (s[5] == 0xffff || s[5] == 0) {
        return s[5] == 0xffff && is_public_ipv4(embedded_ipv4(ip, 6));
    }
    // IPv4-translated ::ffff:0:a.b.c.d (SIIT) reaches the embedded IPv4
    // address through a translator.
    if s[..4] == [0; 4] && s[4] == 0xffff && s[5] == 0 {
        return is_public_ipv4(embedded_ipv4(ip, 6));
    }
    // Well-known NAT64 64:ff9b::/96 reaches the embedded IPv4 address.
    if s[..6] == [0x64, 0xff9b, 0, 0, 0, 0] {
        return is_public_ipv4(embedded_ipv4(ip, 6));
    }
    // 6to4 2002::/16 embeds the IPv4 address in bits 16..48.
    if s[0] == 0x2002 {
        return is_public_ipv4(embedded_ipv4(ip, 1));
    }
    // Allowlist IANA Global Unicast (2000::/3) only, refusing unallocated
    // space, ULA (fc00::/7), link-local (fe80::/10), site-local (fec0::/10),
    // multicast (ff00::/8), discard (100::/64), local NAT64 (64:ff9b:1::/48),
    // and any future non-global allocations by default.
    if (s[0] & 0xe000) != 0x2000 {
        return false;
    }
    // Exclude RFC 6890 / RFC 9637 special-purpose prefixes inside 2000::/3:
    // - 2001::/23 (IETF protocol assignments: Teredo 2001::/32, benchmarking
    //   2001:2::/48, ORCHID/ORCHIDv2 2001:10::/28 and 2001:20::/28, etc.)
    // - 2001:db8::/32 and 3fff::/20 (documentation)
    if s[0] == 0x2001 && ((s[1] & 0xfe00) == 0 || s[1] == 0x0db8) {
        return false;
    }
    if s[0] == 0x3fff && (s[1] & 0xf000) == 0 {
        return false;
    }
    true
}

type AddressPolicy = fn(IpAddr) -> bool;

/// Resolves names for the preview client and refuses the whole name when any
/// address is not allowed, so a mixed answer cannot be raced. reqwest
/// connects only to the addresses this returns.
struct GuardedResolver {
    allow: AddressPolicy,
}

impl reqwest::dns::Resolve for GuardedResolver {
    fn resolve(&self, name: reqwest::dns::Name) -> reqwest::dns::Resolving {
        let allow = self.allow;
        let host = name.as_str().to_owned();
        Box::pin(async move {
            let addrs: Vec<SocketAddr> =
                tokio::net::lookup_host((host.as_str(), 0)).await?.collect();
            if addrs.is_empty() || addrs.iter().any(|addr| !allow(addr.ip())) {
                return Err("link preview host resolves to a non-public address".into());
            }
            Ok(Box::new(addrs.into_iter()) as reqwest::dns::Addrs)
        })
    }
}

/// A URL this fetcher may request: http(s), no credentials, a host, and a
/// literal IP only when it is allowed.
fn checked_url(url: &Url, allow: AddressPolicy) -> bool {
    if !matches!(url.scheme(), "http" | "https")
        || !url.username().is_empty()
        || url.password().is_some()
        || url.as_str().len() > MAX_URL_CHARS
        || url.port().is_some_and(is_non_web_port)
    {
        return false;
    }
    match url.host() {
        Some(Host::Ipv4(ip)) => allow(IpAddr::V4(ip)),
        Some(Host::Ipv6(ip)) => allow(IpAddr::V6(ip)),
        Some(Host::Domain(domain)) => !is_local_name(domain),
        None => false,
    }
}

/// Ports of other services (mail, SSH, IRC, databases...), the list browsers
/// refuse to fetch from. A link names such a port only to make the reader's
/// device talk to that service; web servers on other ports (8080, 8443,
/// 3000...) keep their previews.
fn is_non_web_port(port: u16) -> bool {
    const NON_WEB_PORTS: &[u16] = &[
        1, 7, 9, 11, 13, 15, 17, 19, 20, 21, 22, 23, 25, 37, 42, 43, 53, 69, 77, 79, 87, 95, 101,
        102, 103, 104, 109, 110, 111, 113, 115, 117, 119, 123, 135, 137, 139, 143, 161, 179, 389,
        427, 465, 512, 513, 514, 515, 526, 530, 531, 532, 540, 548, 554, 556, 563, 587, 601, 636,
        989, 990, 993, 995, 1719, 1720, 1723, 2049, 3659, 4045, 4190, 5060, 5061, 6000, 6566, 6665,
        6666, 6667, 6668, 6669, 6679, 6697, 10080,
    ];
    NON_WEB_PORTS.contains(&port)
}

/// The site a URL belongs to, for sharing out fetches: an IP address, or
/// the name's last two labels (three under a short second level such as
/// `co.uk`), so `a.tarpit.example` and `b.tarpit.example` count as one.
/// `with_port` tells apart servers on one address, which tests need.
fn site_key(url: &Url, with_port: bool) -> Option<String> {
    let port = match (with_port, url.port()) {
        (true, Some(port)) => format!(":{port}"),
        _ => String::new(),
    };
    match url.host()? {
        Host::Ipv4(ip) => Some(format!("{ip}{port}")),
        Host::Ipv6(ip) => Some(format!("[{ip}]{port}")),
        Host::Domain(domain) => {
            let name = domain.trim_end_matches('.').to_ascii_lowercase();
            let labels: Vec<&str> = name.split('.').collect();
            let short_second_level = labels.len() >= 3
                && labels[labels.len() - 1].len() == 2
                && labels[labels.len() - 2].len() <= 3;
            let keep = if short_second_level { 3 } else { 2 };
            let site = labels[labels.len().saturating_sub(keep)..].join(".");
            (!site.is_empty()).then(|| format!("{site}{port}"))
        }
    }
}

/// Names that only mean something on this device or its network: they
/// never reach the resolver, which would ask mDNS for `.local` (on iOS that
/// is the Local Network permission prompt) or the LAN's DNS for the rest.
fn is_local_name(domain: &str) -> bool {
    let name = domain.trim_end_matches('.').to_ascii_lowercase();
    if name.is_empty() || !name.contains('.') {
        return true;
    }
    name == "localhost"
        || [".localhost", ".local", ".home.arpa", ".internal", ".lan"]
            .iter()
            .any(|suffix| name.ends_with(suffix))
}

// ---------------------------------------------------------------------------
// Fetching
// ---------------------------------------------------------------------------

#[derive(Debug, PartialEq, Eq)]
enum FetchError {
    Refused,
    Failed,
    TooLarge,
    WrongType,
}

struct Fetched {
    url: Url,
    body: Vec<u8>,
}

/// The User-Agent of preview requests. It names neither the app nor its
/// version: the site a sender links to learns that some client fetched a
/// preview, not which one or how up to date it is. Both shells send it.
pub const PREVIEW_USER_AGENT: &str = "Mozilla/5.0 (compatible; link preview)";

/// The User-Agent of preview requests. The app version is not part of it;
/// the parameter remains for the shells that pass one.
pub fn user_agent(_app_version: &str) -> String {
    PREVIEW_USER_AGENT.to_owned()
}

/// The type a preview image sniffs as: PNG, JPEG, GIF, WebP or AVIF. Never
/// SVG, which can carry script.
fn raster_image_type(bytes: &[u8]) -> Option<&'static str> {
    if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        Some("image/png")
    } else if bytes.starts_with(&[0xff, 0xd8, 0xff]) {
        Some("image/jpeg")
    } else if bytes.starts_with(b"GIF87a") || bytes.starts_with(b"GIF89a") {
        Some("image/gif")
    } else if bytes.len() >= 12 && &bytes[..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        Some("image/webp")
    } else if bytes.len() >= 12 && &bytes[4..8] == b"ftyp" && &bytes[8..12] == b"avif" {
        Some("image/avif")
    } else {
        None
    }
}

fn is_html(content_type: &str) -> bool {
    content_type
        .split(';')
        .next()
        .is_some_and(|mime| mime.trim().eq_ignore_ascii_case("text/html"))
}

fn is_image(content_type: &str) -> bool {
    content_type
        .split(';')
        .next()
        .is_some_and(|mime| mime.trim().to_ascii_lowercase().starts_with("image/"))
}

/// Where the HTML head ends, if it has: `</head>` or the start of `<body`.
fn head_end(body: &[u8]) -> Option<usize> {
    head_end_from(body, 0)
}

/// [`head_end`] that only looks at `body[from..]`, for a body read in chunks
/// whose earlier bytes were already scanned (`from` includes the overlap).
fn head_end_from(body: &[u8], from: usize) -> Option<usize> {
    let from = from.min(body.len());
    let lower = body[from..].to_ascii_lowercase();
    let find = |needle: &[u8]| lower.windows(needle.len()).position(|w| w == needle);
    match (find(b"</head"), find(b"<body")) {
        (Some(a), Some(b)) => Some(from + a.min(b)),
        (a, b) => a.or(b).map(|at| from + at),
    }
}

type InFlight = Arc<tokio::sync::OnceCell<Option<LinkPreview>>>;

/// Removes an idle per-site semaphore even when the fetch future is dropped
/// mid-flight (cancelled).
struct SiteTurnCleanup<'a> {
    map: &'a Mutex<HashMap<String, Arc<tokio::sync::Semaphore>>>,
    site: &'a str,
    turns: &'a Arc<tokio::sync::Semaphore>,
}

impl Drop for SiteTurnCleanup<'_> {
    fn drop(&mut self) {
        if let Ok(mut all) = self.map.lock() {
            if all
                .get(self.site)
                .is_some_and(|current| Arc::ptr_eq(current, self.turns))
                && Arc::strong_count(self.turns) <= 2
            {
                all.remove(self.site);
            }
        }
    }
}

pub struct LinkPreviewer {
    client: reqwest::Client,
    allow: AddressPolicy,
    total_timeout: Duration,
    fetches: tokio::sync::Semaphore,
    /// Per-site turns, see [`MAX_CONCURRENT_FETCHES_PER_SITE`].
    site_turns: Mutex<HashMap<String, Arc<tokio::sync::Semaphore>>>,
    /// Sites whose last fetch ran out of time, and when.
    slow_sites: Mutex<HashMap<String, Instant>>,
    cache: Mutex<HashMap<String, (Instant, Option<LinkPreview>)>>,
    in_flight: Mutex<HashMap<String, InFlight>>,
    images: Mutex<VecDeque<StoredImage>>,
}

impl LinkPreviewer {
    /// A previewer that only connects to public addresses, sending
    /// `user_agent` (see [`user_agent`]). `None` when the HTTP client cannot
    /// be built.
    pub fn new(user_agent: String) -> Option<Self> {
        Self::with_policy(is_public_ip, user_agent)
    }

    fn with_policy(allow: AddressPolicy, user_agent: String) -> Option<Self> {
        Self::with_limits(allow, user_agent, TOTAL_TIMEOUT, MAX_CONCURRENT_FETCHES)
    }

    fn with_limits(
        allow: AddressPolicy,
        user_agent: String,
        total_timeout: Duration,
        permits: usize,
    ) -> Option<Self> {
        let client = reqwest::Client::builder()
            .timeout(REQUEST_TIMEOUT)
            .connect_timeout(REQUEST_TIMEOUT)
            .redirect(reqwest::redirect::Policy::none())
            // Nothing that tells requests apart or links them: no Referer,
            // and this client has no cookie store and no default headers.
            .referer(false)
            .no_proxy()
            .dns_resolver(GuardedResolver { allow })
            .user_agent(user_agent)
            .build()
            .ok()?;
        Some(Self {
            client,
            allow,
            total_timeout,
            fetches: tokio::sync::Semaphore::new(permits),
            site_turns: Mutex::new(HashMap::new()),
            slow_sites: Mutex::new(HashMap::new()),
            cache: Mutex::new(HashMap::new()),
            in_flight: Mutex::new(HashMap::new()),
            images: Mutex::new(VecDeque::new()),
        })
    }

    /// GETs `url`, following up to [`MAX_REDIRECTS`] checked redirects, and
    /// reads at most `max_bytes` of a body whose content type passes
    /// `accept`. `stop_at_head` ends the read once the HTML head is complete.
    async fn get(
        &self,
        url: Url,
        accept: &str,
        type_ok: fn(&str) -> bool,
        max_bytes: usize,
        stop_at_head: bool,
    ) -> Result<Fetched, FetchError> {
        let mut url = url;
        let mut redirects = 0;
        loop {
            if !checked_url(&url, self.allow) {
                return Err(FetchError::Refused);
            }
            let mut response = self
                .client
                .get(url.clone())
                .header(reqwest::header::ACCEPT, accept)
                .send()
                .await
                .map_err(|_| FetchError::Failed)?;
            if response
                .remote_addr()
                .is_some_and(|addr| !(self.allow)(addr.ip()))
            {
                return Err(FetchError::Refused);
            }
            let status = response.status();
            if status.is_redirection() {
                let location = response
                    .headers()
                    .get(reqwest::header::LOCATION)
                    .and_then(|value| value.to_str().ok())
                    .ok_or(FetchError::Failed)?;
                let next = url.join(location).map_err(|_| FetchError::Failed)?;
                redirects += 1;
                if redirects > MAX_REDIRECTS {
                    return Err(FetchError::Refused);
                }
                url = next;
                continue;
            }
            if !status.is_success() {
                return Err(FetchError::Failed);
            }
            let content_type = response
                .headers()
                .get(reqwest::header::CONTENT_TYPE)
                .and_then(|value| value.to_str().ok())
                .unwrap_or("");
            if !type_ok(content_type) {
                return Err(FetchError::WrongType);
            }
            if response.content_length().unwrap_or(0) > max_bytes as u64 {
                return Err(FetchError::TooLarge);
            }
            let mut body = Vec::new();
            while let Some(chunk) = response.chunk().await.map_err(|_| FetchError::Failed)? {
                if body.len() + chunk.len() > max_bytes {
                    return Err(FetchError::TooLarge);
                }
                let scan_from = body.len().saturating_sub(HEAD_SCAN_OVERLAP);
                body.extend_from_slice(&chunk);
                if stop_at_head {
                    if let Some(end) = head_end_from(&body, scan_from) {
                        body.truncate(end);
                        break;
                    }
                }
            }
            return Ok(Fetched { url, body });
        }
    }

    async fn fetch_image(&self, url: Url) -> Option<String> {
        let fetched = self
            .get(url, "image/*", is_image, MAX_IMAGE_BYTES, false)
            .await
            .ok()?;
        let content_type = raster_image_type(&fetched.body)?;
        Some(self.store_image(fetched.body, content_type))
    }

    async fn fetch_preview(&self, requested: &str) -> Option<LinkPreview> {
        let url = Url::parse(requested).ok()?;
        let page = self
            .get(
                url,
                "text/html,application/xhtml+xml;q=0.9",
                is_html,
                MAX_HTML_BYTES,
                true,
            )
            .await
            .ok()?;
        let head = String::from_utf8_lossy(&page.body);
        let meta = parse_head(&head);
        let title = meta.title?;
        let image_handle_id = match meta
            .image
            .and_then(|image| page.url.join(&image).ok())
            .filter(|image| matches!(image.scheme(), "http" | "https"))
        {
            Some(image) => self.fetch_image(image).await,
            None => None,
        };
        Some(LinkPreview {
            url: requested.to_owned(),
            title,
            description: meta.description,
            site_name: meta.site_name,
            image_handle_id,
        })
    }

    fn cached(&self, url: &str) -> Option<Option<LinkPreview>> {
        let cache = self.cache.lock().ok()?;
        let (at, preview) = cache.get(url)?;
        (preview.is_some() || at.elapsed() < NEGATIVE_CACHE_TTL).then(|| preview.clone())
    }

    fn remember(&self, url: &str, preview: Option<LinkPreview>) {
        let Ok(mut cache) = self.cache.lock() else {
            return;
        };
        if cache.len() >= MAX_CACHE_ENTRIES {
            cache.retain(|_, (at, preview)| preview.is_some() || at.elapsed() < NEGATIVE_CACHE_TTL);
            if cache.len() >= MAX_CACHE_ENTRIES {
                cache.clear();
            }
        }
        cache.insert(url.to_owned(), (Instant::now(), preview));
    }

    /// The preview for `url`, from the session cache when it has one.
    pub async fn preview(&self, url: &str) -> Option<LinkPreview> {
        if url.len() > MAX_URL_CHARS {
            return None;
        }
        if let Some(cached) = self.cached(url) {
            return cached;
        }
        // Concurrent calls for one URL share the first caller's fetch; if
        // that caller is dropped mid-fetch, a waiting one takes over.
        let cell = {
            let Ok(mut in_flight) = self.in_flight.lock() else {
                return None;
            };
            // A fetch may have finished since the check above.
            if let Some(cached) = self.cached(url) {
                return cached;
            }
            in_flight.entry(url.to_owned()).or_default().clone()
        };
        let preview = cell.get_or_init(|| self.fetch_bounded(url)).await.clone();
        if let Ok(mut in_flight) = self.in_flight.lock() {
            if in_flight
                .get(url)
                .is_some_and(|current| Arc::ptr_eq(current, &cell))
            {
                in_flight.remove(url);
                self.remember(url, preview.clone());
            }
        }
        preview
    }

    /// One preview fetch under the concurrency limits, all of its page and
    /// image hops within the total timeout. A site waits for its own turn
    /// before it takes a shared permit, and a site that ran out of time is
    /// not asked again for a while.
    async fn fetch_bounded(&self, url: &str) -> Option<LinkPreview> {
        let site = site_key(&Url::parse(url).ok()?, cfg!(test))?;
        if self.is_slow_site(&site) {
            return None;
        }
        let turns = self.site_turns(&site);
        let _cleanup = SiteTurnCleanup {
            map: &self.site_turns,
            site: &site,
            turns: &turns,
        };
        self.fetch_in_turn(url, &site, &turns).await
    }

    async fn fetch_in_turn(
        &self,
        url: &str,
        site: &str,
        turns: &tokio::sync::Semaphore,
    ) -> Option<LinkPreview> {
        let _turn = turns.acquire().await.ok()?;
        // The site may have run out of time while this link waited.
        if self.is_slow_site(site) {
            return None;
        }
        let _permit = self.fetches.acquire().await.ok()?;
        let started = Instant::now();
        let preview = tokio::time::timeout(self.total_timeout, self.fetch_preview(url))
            .await
            .ok()
            .flatten();
        if preview.is_none() && started.elapsed() >= self.total_timeout / 2 {
            self.mark_slow_site(site);
        }
        preview
    }

    fn site_turns(&self, site: &str) -> Arc<tokio::sync::Semaphore> {
        let fresh = || Arc::new(tokio::sync::Semaphore::new(MAX_CONCURRENT_FETCHES_PER_SITE));
        match self.site_turns.lock() {
            Ok(mut all) => {
                if all.len() >= MAX_SITE_TURNS {
                    all.retain(|_, sem| Arc::strong_count(sem) > 1);
                }
                all.entry(site.to_owned()).or_insert_with(fresh).clone()
            }
            Err(_) => fresh(),
        }
    }

    fn is_slow_site(&self, site: &str) -> bool {
        self.slow_sites
            .lock()
            .ok()
            .and_then(|slow| slow.get(site).map(|at| at.elapsed() < NEGATIVE_CACHE_TTL))
            .unwrap_or(false)
    }

    fn mark_slow_site(&self, site: &str) {
        let Ok(mut slow) = self.slow_sites.lock() else {
            return;
        };
        if slow.len() >= MAX_SLOW_SITES {
            slow.retain(|_, at| at.elapsed() < NEGATIVE_CACHE_TTL);
            if slow.len() >= MAX_SLOW_SITES {
                slow.clear();
            }
        }
        slow.insert(site.to_owned(), Instant::now());
    }
}

// ---------------------------------------------------------------------------
// Images
// ---------------------------------------------------------------------------

type StoredImage = (String, Arc<Vec<u8>>, &'static str);

impl LinkPreviewer {
    fn store_image(&self, bytes: Vec<u8>, content_type: &'static str) -> String {
        let mut id = [0u8; 32];
        getrandom::fill(&mut id).expect("cryptographic random bytes for a link preview image");
        let handle: String = id.iter().map(|byte| format!("{byte:02x}")).collect();
        if let Ok(mut store) = self.images.lock() {
            store.push_back((handle.clone(), Arc::new(bytes), content_type));
            while store.len() > MAX_STORED_IMAGES
                || store.iter().map(|(_, bytes, _)| bytes.len()).sum::<usize>()
                    > MAX_STORED_IMAGE_BYTES
            {
                store.pop_front();
            }
        }
        handle
    }

    /// A preview's image bytes and sniffed content type by
    /// `image_handle_id`, while it is still held. Desktop serves the same
    /// image again on every render.
    pub fn image(&self, handle: &str) -> Option<(Arc<Vec<u8>>, &'static str)> {
        if !is_image_handle(handle) {
            return None;
        }
        let store = self.images.lock().ok()?;
        store
            .iter()
            .find(|(id, _, _)| id == handle)
            .map(|(_, bytes, content_type)| (bytes.clone(), *content_type))
    }

    /// [`Self::image`] for a shell that keeps its own copy (iOS keeps a
    /// small decoded thumbnail): the image leaves the store, so this process
    /// holds nothing for it afterwards, and later calls get `None`.
    pub fn take_image(&self, handle: &str) -> Option<(Vec<u8>, &'static str)> {
        if !is_image_handle(handle) {
            return None;
        }
        let mut store = self.images.lock().ok()?;
        let index = store.iter().position(|(id, _, _)| id == handle)?;
        let (_, bytes, content_type) = store.remove(index)?;
        drop(store);
        let bytes = Arc::try_unwrap(bytes).unwrap_or_else(|shared| shared.as_ref().clone());
        Some((bytes, content_type))
    }
}

fn is_image_handle(handle: &str) -> bool {
    handle.len() == 64 && handle.bytes().all(|byte| byte.is_ascii_hexdigit())
}

// ---------------------------------------------------------------------------
// Parsing
// ---------------------------------------------------------------------------

#[derive(Debug, Default, PartialEq, Eq)]
struct HeadMeta {
    title: Option<String>,
    description: Option<String>,
    site_name: Option<String>,
    image: Option<String>,
}

fn regexes() -> &'static (Regex, Regex, Regex, Regex) {
    static RE: OnceLock<(Regex, Regex, Regex, Regex)> = OnceLock::new();
    RE.get_or_init(|| {
        (
            Regex::new(r"(?is)<!--.*?-->|<script\b.*?</script\s*>|<style\b.*?</style\s*>")
                .expect("valid ignore pattern"),
            Regex::new(r"(?is)<meta\b([^>]*)>").expect("valid meta pattern"),
            Regex::new(r#"(?is)([a-z_:.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#)
                .expect("valid attribute pattern"),
            Regex::new(r"(?is)<title\b[^>]*>(.*?)</title\s*>").expect("valid title pattern"),
        )
    })
}

/// Title, description, site name and image from an HTML head: Open Graph
/// first, then Twitter cards, then `<title>` and `description`.
fn parse_head(html: &str) -> HeadMeta {
    let (ignore, meta_re, attr_re, title_re) = regexes();
    let head = match head_end(html.as_bytes()) {
        Some(end) => &html[..end],
        None => html,
    };
    let head = ignore.replace_all(head, " ");
    let mut tags: HashMap<String, String> = HashMap::new();
    for meta in meta_re.captures_iter(&head) {
        let mut key = None;
        let mut content = None;
        for attr in attr_re.captures_iter(&meta[1]) {
            let value = attr
                .get(2)
                .or_else(|| attr.get(3))
                .or_else(|| attr.get(4))
                .map_or("", |m| m.as_str());
            match attr[1].to_ascii_lowercase().as_str() {
                "property" | "name" => key = Some(value.trim().to_ascii_lowercase()),
                "content" => content = Some(value),
                _ => {}
            }
        }
        if let (Some(key), Some(content)) = (key, content) {
            if !content.trim().is_empty() {
                tags.entry(key).or_insert_with(|| content.to_owned());
            }
        }
    }
    let pick = |keys: &[&str], max: usize| {
        keys.iter()
            .filter_map(|key| tags.get(*key))
            .map(|value| clean_text(value, max))
            .find(|value| !value.is_empty())
    };
    let title = pick(&["og:title", "twitter:title"], MAX_TITLE_CHARS).or_else(|| {
        title_re
            .captures(&head)
            .map(|captures| clean_text(&captures[1], MAX_TITLE_CHARS))
            .filter(|title| !title.is_empty())
    });
    let image = [
        "og:image:secure_url",
        "og:image",
        "og:image:url",
        "twitter:image",
        "twitter:image:src",
    ]
    .iter()
    .filter_map(|key| tags.get(*key))
    .map(|value| decode_entities(value).trim().to_owned())
    .find(|value| !value.is_empty() && value.len() <= MAX_URL_CHARS);
    HeadMeta {
        title,
        description: pick(
            &["og:description", "twitter:description", "description"],
            MAX_DESCRIPTION_CHARS,
        ),
        site_name: pick(&["og:site_name", "application-name"], MAX_SITE_NAME_CHARS),
        image,
    }
}

/// Decoded, whitespace-collapsed text of at most `max` characters, ending in
/// an ellipsis when cut.
fn clean_text(raw: &str, max: usize) -> String {
    let decoded = decode_entities(raw);
    let collapsed = decoded.split_whitespace().collect::<Vec<_>>().join(" ");
    if collapsed.chars().count() <= max {
        return collapsed;
    }
    let mut cut: String = collapsed.chars().take(max - 1).collect();
    cut.truncate(cut.trim_end().len());
    cut.push('…');
    cut
}

fn named_entity(name: &str) -> Option<char> {
    Some(match name {
        "amp" => '&',
        "lt" => '<',
        "gt" => '>',
        "quot" => '"',
        "apos" => '\'',
        "nbsp" => ' ',
        "ndash" => '–',
        "mdash" => '—',
        "hellip" => '…',
        "lsquo" => '‘',
        "rsquo" => '’',
        "ldquo" => '“',
        "rdquo" => '”',
        "laquo" => '«',
        "raquo" => '»',
        "middot" => '·',
        "bull" => '•',
        "copy" => '©',
        "reg" => '®',
        "trade" => '™',
        "euro" => '€',
        "pound" => '£',
        "deg" => '°',
        _ => return None,
    })
}

/// Decodes numeric and common named HTML character references; anything
/// unknown stays as written.
fn decode_entities(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let mut rest = raw;
    while let Some(start) = rest.find('&') {
        out.push_str(&rest[..start]);
        rest = &rest[start..];
        let decoded = rest[1..]
            .find(';')
            .filter(|end| *end <= 10)
            .and_then(|end| {
                let name = &rest[1..=end];
                let ch = if let Some(hex) =
                    name.strip_prefix("#x").or_else(|| name.strip_prefix("#X"))
                {
                    u32::from_str_radix(hex, 16).ok().and_then(char::from_u32)
                } else if let Some(dec) = name.strip_prefix('#') {
                    dec.parse::<u32>().ok().and_then(char::from_u32)
                } else {
                    named_entity(name)
                };
                ch.filter(|ch| *ch != '\0').map(|ch| (ch, end + 2))
            });
        match decoded {
            Some((ch, len)) => {
                out.push(ch);
                rest = &rest[len..];
            }
            None => {
                out.push('&');
                rest = &rest[1..];
            }
        }
    }
    out.push_str(rest);
    out
}

#[cfg(test)]
mod tests;
