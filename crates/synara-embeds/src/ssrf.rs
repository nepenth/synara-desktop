//! Shared SSRF guards and HTTP client builder for social embed fetches.
//!
//! Mirrors the public-address policy in `synara_core::app::link_preview` so
//! embed requests refuse non-public IP literals, private/LAN DNS answers,
//! IPv4-embedded IPv6 bypasses, proxies, cookies, and Referer headers.

use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};
use std::time::Duration;

/// Generic preview User-Agent naming neither the app nor its version.
/// Matches `synara_core::app::link_preview::PREVIEW_USER_AGENT`.
pub const EMBED_USER_AGENT: &str = "Mozilla/5.0 (compatible; link preview)";

/// Default per-request and connect timeout for social embed fetches.
pub const EMBED_REQUEST_TIMEOUT: Duration = Duration::from_secs(10);

/// Default response body cap for social embed HTML/JSON payloads.
pub const EMBED_MAX_BODY_BYTES: usize = 1024 * 1024;

/// True when `ip` is globally routable on the public Internet.
pub fn is_public_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => is_public_ipv4(v4),
        IpAddr::V6(v6) => is_public_ipv6(v6),
    }
}

fn is_public_ipv4(ip: Ipv4Addr) -> bool {
    let [a, b, c, _] = ip.octets();
    !(a == 0 // "this network"
        || a == 10
        || (a == 100 && (64..128).contains(&b)) // CGNAT
        || a == 127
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
    // IPv4-translated ::ffff:0:a.b.c.d (SIIT)
    if s[..4] == [0; 4] && s[4] == 0xffff && s[5] == 0 {
        return is_public_ipv4(embedded_ipv4(ip, 6));
    }
    // Well-known NAT64 64:ff9b::/96
    if s[..6] == [0x64, 0xff9b, 0, 0, 0, 0] {
        return is_public_ipv4(embedded_ipv4(ip, 6));
    }
    // 6to4 2002::/16
    if s[0] == 0x2002 {
        return is_public_ipv4(embedded_ipv4(ip, 1));
    }
    // Allowlist IANA Global Unicast (2000::/3) only.
    if (s[0] & 0xe000) != 0x2000 {
        return false;
    }
    // Exclude RFC 6890 / RFC 9637 special-purpose prefixes inside 2000::/3.
    if s[0] == 0x2001 && ((s[1] & 0xfe00) == 0 || s[1] == 0x0db8) {
        return false;
    }
    if s[0] == 0x3fff && (s[1] & 0xf000) == 0 {
        return false;
    }
    true
}

/// Resolves hostnames and refuses the entire answer if any IP is non-public.
pub(crate) struct GuardedResolver;

impl reqwest::dns::Resolve for GuardedResolver {
    fn resolve(&self, name: reqwest::dns::Name) -> reqwest::dns::Resolving {
        let host = name.as_str().to_owned();
        Box::pin(async move {
            let addrs: Vec<SocketAddr> =
                tokio::net::lookup_host((host.as_str(), 0)).await?.collect();
            if addrs.is_empty() || addrs.iter().any(|addr| !is_public_ip(addr.ip())) {
                return Err("embed host resolves to a non-public address".into());
            }
            Ok(Box::new(addrs.into_iter()) as reqwest::dns::Addrs)
        })
    }
}

/// Validates that `raw` is an HTTP(S) URL and that any IP-literal host is
/// globally routable. Hostname URLs are still enforced at connect time by
/// [`GuardedResolver`].
pub(crate) fn validate_embed_request_url(raw: &str) -> Option<reqwest::Url> {
    let url = reqwest::Url::parse(raw).ok()?;
    if !matches!(url.scheme(), "http" | "https") {
        return None;
    }
    match url.host()? {
        url::Host::Ipv4(v4) => is_public_ip(IpAddr::V4(v4)).then_some(url),
        url::Host::Ipv6(v6) => is_public_ip(IpAddr::V6(v6)).then_some(url),
        url::Host::Domain(_) => Some(url),
    }
}

/// Builds a redirect-free, proxy-free, cookie-free HTTP client pinned to
/// public IP addresses via [`GuardedResolver`].
pub(crate) fn build_embed_http_client() -> Option<reqwest::Client> {
    reqwest::Client::builder()
        .timeout(EMBED_REQUEST_TIMEOUT)
        .connect_timeout(EMBED_REQUEST_TIMEOUT)
        .redirect(reqwest::redirect::Policy::none())
        .referer(false)
        .no_proxy()
        .dns_resolver(GuardedResolver)
        .build()
        .ok()
}

/// Percent-decodes an ASCII URL path segment, rejecting slashes, backslashes,
/// NUL, or invalid UTF-8 / percent escapes.
pub(crate) fn decode_path_segment(segment: &str) -> Option<String> {
    let bytes = segment.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        let byte = if bytes[i] == b'%' {
            let hi = *bytes.get(i + 1)?;
            let lo = *bytes.get(i + 2)?;
            let val = (hex_val(hi)? << 4) | hex_val(lo)?;
            i += 3;
            val
        } else {
            i += 1;
            bytes[i - 1]
        };
        if byte == 0 || byte == b'/' || byte == b'\\' {
            return None;
        }
        out.push(byte);
    }
    String::from_utf8(out).ok()
}

fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn refuses_non_public_and_embedded_ipv4_addresses() {
        for blocked in [
            "127.0.0.1",
            "10.0.0.1",
            "172.16.0.1",
            "192.168.1.1",
            "169.254.169.254",
            "100.64.0.1",
            "0.0.0.0",
            "224.0.0.1",
            "::1",
            "::",
            "::ffff:127.0.0.1",
            "::ffff:169.254.169.254",
            "::ffff:0:127.0.0.1",
            "64:ff9b::10.0.0.1",
            "2002:7f00:0001::",
            "fc00::1",
            "fe80::1",
            "2001:db8::1",
            "3fff::1",
        ] {
            let ip: IpAddr = blocked.parse().unwrap();
            assert!(!is_public_ip(ip), "{blocked} must be refused");
        }
        for allowed in [
            "93.184.216.34",
            "1.1.1.1",
            "2606:2800:220:1:248:1893:25c8:1946",
        ] {
            let ip: IpAddr = allowed.parse().unwrap();
            assert!(is_public_ip(ip), "{allowed} must be allowed");
        }
    }

    #[test]
    fn validate_embed_request_url_rejects_non_public_ip_literals_and_non_http_schemes() {
        for blocked in [
            "http://127.0.0.1/",
            "https://127.0.0.1/path",
            "http://10.0.0.1/",
            "http://169.254.169.254/latest/meta-data/",
            "http://[::1]/",
            "http://[::ffff:127.0.0.1]/",
            "http://[64:ff9b::10.0.0.1]/",
            "file:///etc/passwd",
            "ftp://example.com/",
        ] {
            assert!(
                validate_embed_request_url(blocked).is_none(),
                "{blocked} must be rejected"
            );
        }
        assert!(validate_embed_request_url("https://example.com/embed").is_some());
        assert!(validate_embed_request_url("https://93.184.216.34/embed").is_some());
    }

    #[test]
    fn decode_path_segment_handles_ascii_digits_and_rejects_separators() {
        assert_eq!(decode_path_segment("%31%32%33").as_deref(), Some("123"));
        assert!(decode_path_segment("%2f").is_none());
        assert!(decode_path_segment("%5C").is_none());
        assert!(decode_path_segment("%00").is_none());
        assert!(decode_path_segment("%ZZ").is_none());
        assert!(decode_path_segment("%3").is_none());
    }
}
