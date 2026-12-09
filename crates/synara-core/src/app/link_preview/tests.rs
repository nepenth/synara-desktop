use super::*;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use wiremock::matchers::{method, path};
use wiremock::{Mock, MockServer, ResponseTemplate};

/// Tests serve pages from 127.0.0.1, so they allow exactly that address on
/// top of the production policy.
fn allow_test_loopback(ip: IpAddr) -> bool {
    ip == IpAddr::V4(Ipv4Addr::LOCALHOST) || is_public_ip(ip)
}

const TEST_APP_VERSION: &str = "9.8.7";

fn test_previewer() -> LinkPreviewer {
    LinkPreviewer::with_policy(allow_test_loopback, user_agent(TEST_APP_VERSION))
        .expect("test client builds")
}

fn ip(value: &str) -> IpAddr {
    value.parse().expect("test address parses")
}

const PNG: &[u8] = b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR";

fn html(body: &str) -> ResponseTemplate {
    ResponseTemplate::new(200).set_body_raw(body.as_bytes().to_vec(), "text/html; charset=utf-8")
}

fn redirect(to: &str) -> ResponseTemplate {
    ResponseTemplate::new(302).insert_header("location", to)
}

const PAGE: &str = r#"<!doctype html><html><head>
<title>Fallback title</title>
<meta property="og:title" content="Rust &amp; You &#8212; a &quot;guide&quot;">
<meta property="og:description" content="  Learn   it&#x21; ">
<meta property="og:site_name" content="Example">
<meta property="og:image" content="/img.png">
</head><body><meta property="og:title" content="from the body"></body></html>"#;

#[test]
fn private_and_special_addresses_are_refused() {
    for blocked in [
        "0.0.0.0",
        "127.0.0.1",
        "127.255.255.254",
        "10.1.2.3",
        "172.16.0.1",
        "172.31.255.255",
        "192.168.1.1",
        "169.254.169.254",
        "169.254.1.1",
        "100.64.0.1",
        "100.127.255.255",
        "224.0.0.1",
        "239.255.255.250",
        "255.255.255.255",
        "240.0.0.1",
        "192.0.2.1",
        "198.18.0.1",
        "::",
        "::1",
        "fc00::1",
        "fd00:ec2::254",
        "fe80::1",
        "fec0::1",
        "ff02::1",
        "2001:db8::1",
        "::ffff:127.0.0.1",
        "::ffff:10.0.0.1",
        "::ffff:169.254.169.254",
        "::ffff:192.168.0.1",
        "::127.0.0.1",
        "::ffff:0:7f00:1",
        "::ffff:0:a9fe:a9fe",
        "64:ff9b::a00:1",
        "2002:7f00:1::",
        "2002:c0a8:101::1",
        "2001::1",
        "2001:2::1",
        "2001:20::1",
        "3fff::1",
        "100::1",
        "64:ff9b:1::808:808",
        "4000::1",
        "5f00::1",
    ] {
        assert!(!is_public_ip(ip(blocked)), "{blocked} should be refused");
    }
    for allowed in [
        "1.1.1.1",
        "8.8.8.8",
        "93.184.215.14",
        "100.63.255.255",
        "100.128.0.1",
        "172.15.255.255",
        "172.32.0.1",
        "2606:4700:4700::1111",
        "2a00:1450:4009:81f::200e",
        "::ffff:8.8.8.8",
        "::ffff:0:808:808",
        "64:ff9b::808:808",
        "2002:808:808::1",
    ] {
        assert!(is_public_ip(ip(allowed)), "{allowed} should be allowed");
    }
}

#[test]
fn only_http_urls_without_credentials_or_private_literals_pass() {
    let ok = |value: &str| checked_url(&Url::parse(value).unwrap(), is_public_ip);
    assert!(ok("https://example.org/a?b=c"));
    assert!(ok("http://example.org/"));
    assert!(ok("https://8.8.8.8/"));
    assert!(ok("https://[2606:4700:4700::1111]/"));
    for refused in [
        "file:///etc/passwd",
        "data:text/html,<title>x</title>",
        "ftp://example.org/",
        "javascript:alert(1)",
        "https://user:pass@example.org/",
        "https://user@example.org/",
        "http://127.0.0.1/",
        "http://0x7f.1/",
        "http://2130706433/",
        "http://10.0.0.1:8080/",
        "http://169.254.169.254/latest/meta-data/",
        "http://[::1]/",
        "http://[::ffff:127.0.0.1]/",
        "http://[fd00::1]/",
        "http://[fe80::1]/",
        "http://localhost/",
        "http://LocalHost./",
        "http://printer.localhost/",
        "http://printer.local/",
        "http://printer.local./",
        "http://router.lan/",
        "http://nas.home.arpa/",
        "http://metadata.google.internal/",
        "http://intranet/",
        "http://intranet./",
    ] {
        assert!(!ok(refused), "{refused} should be refused");
    }
    assert!(ok("https://local.example.org/"));
    assert!(ok("https://example.lanes/"));
    assert!(!ok(&format!(
        "https://example.org/{}",
        "a".repeat(MAX_URL_CHARS)
    )));
}

#[tokio::test]
async fn the_resolver_refuses_names_that_resolve_to_loopback() {
    use reqwest::dns::Resolve;
    let resolver = GuardedResolver {
        allow: is_public_ip,
    };
    let name: reqwest::dns::Name = "localhost".parse().unwrap();
    assert!(resolver.resolve(name).await.is_err());
    let permissive = GuardedResolver { allow: |_| true };
    let name: reqwest::dns::Name = "localhost".parse().unwrap();
    let addrs: Vec<_> = permissive.resolve(name).await.unwrap().collect();
    assert!(addrs.iter().all(|addr| addr.ip().is_loopback()));
}

#[tokio::test]
async fn the_production_policy_never_connects_to_a_local_server() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .respond_with(html(PAGE))
        .expect(0)
        .mount(&server)
        .await;
    let previewer = LinkPreviewer::new(user_agent(TEST_APP_VERSION)).unwrap();
    // A literal loopback address and a name that resolves to it.
    assert_eq!(previewer.preview(&format!("{}/", server.uri())).await, None);
    let port = server.address().port();
    assert_eq!(
        previewer
            .preview(&format!("http://localhost:{port}/"))
            .await,
        None
    );
}

#[tokio::test]
async fn reads_open_graph_from_the_head_and_serves_the_image() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/page"))
        .respond_with(html(PAGE))
        .expect(1)
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path("/img.png"))
        .respond_with(ResponseTemplate::new(200).set_body_raw(PNG.to_vec(), "image/png"))
        .mount(&server)
        .await;
    let previewer = test_previewer();
    let url = format!("{}/page", server.uri());
    let preview = previewer.preview(&url).await.expect("preview");
    assert_eq!(preview.url, url);
    assert_eq!(preview.title, "Rust & You — a \"guide\"");
    assert_eq!(preview.description.as_deref(), Some("Learn it!"));
    assert_eq!(preview.site_name.as_deref(), Some("Example"));
    let handle = preview.image_handle_id.clone().expect("image handle");
    let (bytes, content_type) = previewer.image(&handle).expect("stored image");
    assert_eq!(bytes.as_slice(), PNG);
    assert_eq!(content_type, "image/png");
    assert!(previewer.image("../etc").is_none());
    assert!(
        test_previewer().image(&handle).is_none(),
        "handles are per previewer"
    );

    // Cached for the session: the page is requested once.
    assert_eq!(previewer.preview(&url).await, Some(preview));
    let requests = server.received_requests().await.unwrap();
    let page = requests.iter().find(|r| r.url.path() == "/page").unwrap();
    assert_eq!(
        page.headers.get("user-agent").unwrap().to_str().unwrap(),
        PREVIEW_USER_AGENT
    );
}

#[tokio::test]
async fn failures_are_cached_for_a_while() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .respond_with(ResponseTemplate::new(404))
        .expect(1)
        .mount(&server)
        .await;
    let previewer = test_previewer();
    let url = format!("{}/missing", server.uri());
    assert_eq!(previewer.preview(&url).await, None);
    assert_eq!(previewer.preview(&url).await, None);
}

#[tokio::test]
async fn redirects_are_followed_up_to_three_times_and_rechecked() {
    let server = MockServer::start().await;
    let base = server.uri();
    for (from, to) in [
        ("/r1", "/r2"),
        ("/r2", "/r3"),
        ("/r3", "/page"),
        ("/r0", "/r1"),
    ] {
        Mock::given(method("GET"))
            .and(path(from))
            .respond_with(redirect(&format!("{base}{to}")))
            .mount(&server)
            .await;
    }
    Mock::given(method("GET"))
        .and(path("/page"))
        .respond_with(html("<head><title>Landed</title></head>"))
        .mount(&server)
        .await;
    for (target, private) in [
        ("/to-private", "http://10.0.0.1/"),
        ("/to-metadata", "http://169.254.169.254/latest/meta-data/"),
        ("/to-mapped", "http://[::ffff:127.0.0.2]/"),
        ("/to-ula", "http://[fd00::1]/"),
        ("/to-file", "file:///etc/passwd"),
        ("/to-mdns", "http://printer.local/"),
        ("/to-single-label", "http://intranet/"),
    ] {
        Mock::given(method("GET"))
            .and(path(target))
            .respond_with(redirect(private))
            .mount(&server)
            .await;
    }
    let previewer = test_previewer();
    let three = previewer.preview(&format!("{base}/r1")).await.unwrap();
    assert_eq!(three.title, "Landed");
    assert_eq!(previewer.preview(&format!("{base}/r0")).await, None);
    for target in [
        "/to-private",
        "/to-metadata",
        "/to-mapped",
        "/to-ula",
        "/to-file",
        "/to-mdns",
        "/to-single-label",
    ] {
        let refused = previewer
            .get(
                Url::parse(&format!("{base}{target}")).unwrap(),
                "text/html",
                is_html,
                MAX_HTML_BYTES,
                true,
            )
            .await;
        assert_eq!(refused.err(), Some(FetchError::Refused), "{target}");
    }
}

#[tokio::test]
async fn non_html_pages_are_refused() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .respond_with(
            ResponseTemplate::new(200)
                .set_body_raw(b"<title>json</title>".to_vec(), "application/json"),
        )
        .mount(&server)
        .await;
    let previewer = test_previewer();
    let result = previewer
        .get(
            Url::parse(&server.uri()).unwrap(),
            "text/html",
            is_html,
            MAX_HTML_BYTES,
            true,
        )
        .await;
    assert_eq!(result.err(), Some(FetchError::WrongType));
    assert_eq!(previewer.preview(&server.uri()).await, None);
}

#[tokio::test]
async fn an_html_body_over_one_mebibyte_is_refused() {
    let server = MockServer::start().await;
    let big = format!("<head><title>Big</title>{}", "x".repeat(MAX_HTML_BYTES + 1));
    Mock::given(method("GET"))
        .respond_with(html(&big))
        .mount(&server)
        .await;
    let previewer = test_previewer();
    assert_eq!(previewer.preview(&server.uri()).await, None);
}

/// Serves `head` and then an endless stream of filler without a length, and
/// counts the bytes it managed to send before the client hung up.
async fn endless_html_server(head: &'static str) -> (String, tokio::task::JoinHandle<usize>) {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let task = tokio::spawn(async move {
        let (mut socket, _) = listener.accept().await.unwrap();
        let mut request = [0u8; 4096];
        let _ = socket.read(&mut request).await;
        let header = "HTTP/1.1 200 OK\r\ncontent-type: text/html\r\nconnection: close\r\n\r\n";
        let mut sent = 0;
        if socket.write_all(header.as_bytes()).await.is_err()
            || socket.write_all(head.as_bytes()).await.is_err()
        {
            return sent;
        }
        let filler = vec![b'x'; 64 * 1024];
        while sent < 64 * 1024 * 1024 {
            if socket.write_all(&filler).await.is_err() {
                break;
            }
            sent += filler.len();
        }
        sent
    });
    (format!("http://{addr}/"), task)
}

#[tokio::test]
async fn a_streamed_body_stops_at_the_cap_or_at_the_end_of_the_head() {
    let (url, server) = endless_html_server("<head><title>Endless</title>").await;
    let previewer = test_previewer();
    assert_eq!(previewer.preview(&url).await, None);
    assert!(
        server.await.unwrap() < 16 * 1024 * 1024,
        "read stopped early"
    );

    let (url, server) = endless_html_server("<head><title>Short head</title></head>").await;
    let preview = previewer.preview(&url).await.unwrap();
    assert_eq!(preview.title, "Short head");
    assert!(
        server.await.unwrap() < 16 * 1024 * 1024,
        "read stopped at </head>"
    );
}

#[tokio::test]
async fn images_must_be_small_raster_images() {
    let server = MockServer::start().await;
    let base = server.uri();
    let page = |image: &str| {
        html(&format!(
            r#"<head><title>T</title><meta property="og:image" content="{image}"></head>"#
        ))
    };
    Mock::given(method("GET"))
        .and(path("/big"))
        .respond_with(page("/big.png"))
        .mount(&server)
        .await;
    let mut big = PNG.to_vec();
    big.resize(MAX_IMAGE_BYTES + 1, 0);
    Mock::given(method("GET"))
        .and(path("/big.png"))
        .respond_with(ResponseTemplate::new(200).set_body_raw(big, "image/png"))
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path("/svg"))
        .respond_with(page("/a.svg"))
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path("/a.svg"))
        .respond_with(
            ResponseTemplate::new(200)
                .set_body_raw(b"<svg onload=alert(1)/>".to_vec(), "image/svg+xml"),
        )
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path("/html-image"))
        .respond_with(page("/not-an-image"))
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path("/not-an-image"))
        .respond_with(ResponseTemplate::new(200).set_body_raw(PNG.to_vec(), "text/html"))
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path("/private-image"))
        .respond_with(page("http://192.168.1.1/a.png"))
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path("/mdns-image"))
        .respond_with(page("http://camera.local/a.png"))
        .mount(&server)
        .await;
    let previewer = test_previewer();
    for page in [
        "/big",
        "/svg",
        "/html-image",
        "/private-image",
        "/mdns-image",
    ] {
        let preview = previewer.preview(&format!("{base}{page}")).await.unwrap();
        assert_eq!(preview.title, "T", "{page}");
        assert_eq!(preview.image_handle_id, None, "{page}");
    }
    let image = previewer
        .get(
            Url::parse(&format!("{base}/big.png")).unwrap(),
            "image/*",
            is_image,
            MAX_IMAGE_BYTES,
            false,
        )
        .await;
    assert_eq!(image.err(), Some(FetchError::TooLarge));
}

#[test]
fn parsing_falls_back_from_open_graph_to_twitter_to_title() {
    let twitter = parse_head(
        r#"<head><title>Doc</title>
        <meta name="twitter:title" content='Bird &lt;title&gt;'>
        <meta name="twitter:description" content="Tweet">
        <meta name="twitter:image" content="https://example.org/t.jpg">
        <meta name="description" content="Plain"></head>"#,
    );
    assert_eq!(twitter.title.as_deref(), Some("Bird <title>"));
    assert_eq!(twitter.description.as_deref(), Some("Tweet"));
    assert_eq!(twitter.image.as_deref(), Some("https://example.org/t.jpg"));

    let plain = parse_head(
        "<HTML><HEAD><TITLE>\n  Only &#169; a   title\n</TITLE>\
         <META NAME=description CONTENT=\"Plain &amp; simple\"></HEAD>",
    );
    assert_eq!(plain.title.as_deref(), Some("Only © a title"));
    assert_eq!(plain.description.as_deref(), Some("Plain & simple"));
    assert_eq!(plain.site_name, None);
    assert_eq!(plain.image, None);

    assert_eq!(
        parse_head("<head></head><body><title>x</title></body>").title,
        None
    );
}

#[test]
fn parsing_ignores_the_body_scripts_and_comments() {
    let meta = parse_head(
        r#"<head><!-- <meta property="og:title" content="comment"> -->
        <script>document.write('<meta property="og:title" content="script">')</script>
        <meta property="og:title" content="">
        <meta property="og:title" content="Real">
        </head><body><meta property="og:description" content="body"></body>"#,
    );
    assert_eq!(meta.title.as_deref(), Some("Real"));
    assert_eq!(meta.description, None);
}

#[test]
fn text_is_decoded_collapsed_and_capped() {
    assert_eq!(
        decode_entities("a &amp; b &lt;&gt; &#39;&#x41;&#X42; &bogus; & &#0;"),
        "a & b <> 'AB &bogus; & &#0;"
    );
    assert_eq!(clean_text(" a \n\t b ", 10), "a b");
    let long = clean_text(&"word ".repeat(200), MAX_TITLE_CHARS);
    assert_eq!(long.chars().count(), MAX_TITLE_CHARS);
    assert!(long.ends_with('…'));
    let accented = clean_text(&"é".repeat(600), MAX_DESCRIPTION_CHARS);
    assert_eq!(accented.chars().count(), MAX_DESCRIPTION_CHARS);
}

#[test]
fn only_text_html_and_images_are_accepted() {
    assert!(is_html("text/html"));
    assert!(is_html("Text/HTML; charset=utf-8"));
    assert!(!is_html("application/json"));
    assert!(!is_html("text/plain"));
    assert!(!is_html(""));
    assert!(is_image("image/jpeg"));
    assert!(!is_image("text/html"));
}

#[test]
fn the_preview_serializes_in_camel_case_without_empty_fields() {
    let preview = LinkPreview {
        url: "https://example.org/".into(),
        title: "T".into(),
        description: None,
        site_name: Some("S".into()),
        image_handle_id: None,
    };
    assert_eq!(
        serde_json::to_value(preview).unwrap(),
        serde_json::json!({"url": "https://example.org/", "title": "T", "siteName": "S"})
    );
}

/// Answers every connection with a small page after `delay`, and reports the
/// most connections it ever had open at once.
async fn slow_page_server(delay: Duration) -> (String, Arc<std::sync::atomic::AtomicUsize>) {
    use std::sync::atomic::{AtomicUsize, Ordering};
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let open = Arc::new(AtomicUsize::new(0));
    let peak = Arc::new(AtomicUsize::new(0));
    let reported = peak.clone();
    tokio::spawn(async move {
        loop {
            let Ok((mut socket, _)) = listener.accept().await else {
                return;
            };
            let (open, peak) = (open.clone(), peak.clone());
            tokio::spawn(async move {
                let now = open.fetch_add(1, Ordering::SeqCst) + 1;
                peak.fetch_max(now, Ordering::SeqCst);
                let mut request = [0u8; 4096];
                let _ = socket.read(&mut request).await;
                tokio::time::sleep(delay).await;
                let body = "<head><title>Slow</title></head>";
                let response = format!(
                    "HTTP/1.1 200 OK\r\ncontent-type: text/html\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
                    body.len()
                );
                // Close the count before answering: once the client has the
                // response it may start the next fetch, which must not see
                // this one still open.
                open.fetch_sub(1, Ordering::SeqCst);
                let _ = socket.write_all(response.as_bytes()).await;
                let _ = socket.shutdown().await;
            });
        }
    });
    (format!("http://{addr}"), reported)
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn one_site_fetches_two_previews_at_a_time() {
    use std::sync::atomic::Ordering;
    let (base, peak) = slow_page_server(Duration::from_millis(300)).await;
    let previewer = Arc::new(test_previewer());
    let started = Instant::now();
    let tasks: Vec<_> = (0..6)
        .map(|index| {
            let previewer = previewer.clone();
            let url = format!("{base}/page{index}");
            tokio::spawn(async move { previewer.preview(&url).await })
        })
        .collect();
    for task in tasks {
        assert_eq!(task.await.unwrap().unwrap().title, "Slow");
    }
    assert_eq!(peak.load(Ordering::SeqCst), MAX_CONCURRENT_FETCHES_PER_SITE);
    assert!(
        started.elapsed() >= Duration::from_millis(900),
        "three waves of two"
    );
    assert!(previewer.site_turns.lock().unwrap().is_empty());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn at_most_six_previews_fetch_at_once_across_sites() {
    use std::sync::atomic::Ordering;
    let mut sites = Vec::new();
    for _ in 0..5 {
        sites.push(slow_page_server(Duration::from_millis(300)).await);
    }
    let previewer = Arc::new(test_previewer());
    let tasks: Vec<_> = sites
        .iter()
        .flat_map(|(base, _)| [format!("{base}/a"), format!("{base}/b")])
        .map(|url| {
            let previewer = previewer.clone();
            tokio::spawn(async move {
                let permits = previewer.fetches.available_permits();
                (previewer.preview(&url).await, permits)
            })
        })
        .collect();
    for task in tasks {
        assert_eq!(task.await.unwrap().0.unwrap().title, "Slow");
    }
    let open: usize = sites
        .iter()
        .map(|(_, peak)| peak.load(Ordering::SeqCst))
        .sum();
    assert!(open <= 10);
    for (_, peak) in &sites {
        assert!(peak.load(Ordering::SeqCst) <= MAX_CONCURRENT_FETCHES_PER_SITE);
    }
    assert_eq!(
        previewer.fetches.available_permits(),
        MAX_CONCURRENT_FETCHES
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn many_slow_links_to_one_site_do_not_delay_another_site() {
    // The tarpit answers after the whole-preview timeout.
    let (tarpit, _) = slow_page_server(Duration::from_secs(5)).await;
    let (other, _) = slow_page_server(Duration::from_millis(50)).await;
    let previewer = Arc::new(
        LinkPreviewer::with_limits(
            allow_test_loopback,
            user_agent(TEST_APP_VERSION),
            Duration::from_millis(800),
            MAX_CONCURRENT_FETCHES,
        )
        .unwrap(),
    );
    let stuck: Vec<_> = (0..12)
        .map(|index| {
            let previewer = previewer.clone();
            let url = format!("{tarpit}/slow{index}");
            tokio::spawn(async move { previewer.preview(&url).await })
        })
        .collect();
    tokio::time::sleep(Duration::from_millis(100)).await;
    // Twelve links are queued for the tarpit; the other site is not behind them.
    let started = Instant::now();
    let preview = previewer.preview(&format!("{other}/page")).await;
    assert_eq!(preview.unwrap().title, "Slow");
    assert!(
        started.elapsed() < Duration::from_millis(500),
        "waited {:?} behind another site's links",
        started.elapsed()
    );
    // Once the tarpit has run out of time, the links still waiting for it
    // are dropped without a request: 12 links cost one timeout, not six.
    let started = Instant::now();
    for task in stuck {
        assert_eq!(task.await.unwrap(), None);
    }
    assert!(
        started.elapsed() < Duration::from_millis(1500),
        "the queue took {:?}",
        started.elapsed()
    );
    let started = Instant::now();
    assert_eq!(previewer.preview(&format!("{tarpit}/again")).await, None);
    assert!(started.elapsed() < Duration::from_millis(100));
}

#[test]
fn links_are_grouped_by_site() {
    let site = |value: &str| site_key(&Url::parse(value).unwrap(), false).unwrap();
    assert_eq!(site("https://a.tarpit.example/x"), "tarpit.example");
    assert_eq!(site("https://b.c.Tarpit.Example./y"), "tarpit.example");
    assert_eq!(site("https://tarpit.example:8443/"), "tarpit.example");
    assert_eq!(site("https://news.bbc.co.uk/"), "bbc.co.uk");
    assert_eq!(site("https://shop.example.com.au/"), "example.com.au");
    assert_eq!(site("https://example.de/"), "example.de");
    assert_eq!(site("http://8.8.8.8:8080/"), "8.8.8.8");
    assert_eq!(site("http://[2606:4700::1111]/"), "[2606:4700::1111]");
    // Tests tell servers on one address apart by port.
    let with_port = site_key(&Url::parse("http://127.0.0.1:4000/").unwrap(), true);
    assert_eq!(with_port.as_deref(), Some("127.0.0.1:4000"));
}

#[tokio::test]
async fn requests_carry_nothing_that_identifies_the_app_or_the_reader() {
    let server = MockServer::start().await;
    let base = server.uri();
    Mock::given(method("GET"))
        .and(path("/start"))
        .respond_with(
            redirect(&format!("{base}/page")).insert_header("set-cookie", "track=1; Path=/"),
        )
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path("/page"))
        .respond_with(html(PAGE).insert_header("set-cookie", "track=2; Path=/"))
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path("/img.png"))
        .respond_with(ResponseTemplate::new(200).set_body_raw(PNG.to_vec(), "image/png"))
        .mount(&server)
        .await;
    let preview = test_previewer()
        .preview(&format!("{base}/start"))
        .await
        .unwrap();
    assert!(preview.image_handle_id.is_some());
    let requests = server.received_requests().await.unwrap();
    assert_eq!(requests.len(), 3, "the redirect, the page and its image");
    for request in &requests {
        let mut names: Vec<&str> = request.headers.keys().map(|name| name.as_str()).collect();
        names.sort_unstable();
        // No Cookie from the earlier Set-Cookie, no Referer on the redirect
        // or the image, no language, no app name or version.
        assert_eq!(
            names,
            ["accept", "accept-encoding", "host", "user-agent"],
            "{}",
            request.url
        );
        // The compression the HTTP client supports, as any client sends it.
        let encodings = request.headers["accept-encoding"].to_str().unwrap();
        assert!(
            encodings
                .split(',')
                .all(|encoding| matches!(encoding.trim(), "gzip" | "br" | "zstd" | "deflate")),
            "{encodings}"
        );
        let agent = request.headers["user-agent"].to_str().unwrap();
        assert_eq!(agent, PREVIEW_USER_AGENT);
        assert!(!agent.to_ascii_lowercase().contains("synara"));
        assert!(!agent.contains(TEST_APP_VERSION));
    }
}

#[test]
fn ports_of_other_services_are_refused_and_web_ports_are_not() {
    let ok = |value: &str| checked_url(&Url::parse(value).unwrap(), is_public_ip);
    for refused in [
        "http://example.org:25/",
        "http://example.org:22/",
        "https://example.org:465/",
        "http://example.org:6667/",
        "http://example.org:993/",
        "http://8.8.8.8:53/",
    ] {
        assert!(!ok(refused), "{refused} should be refused");
    }
    for allowed in [
        "http://example.org/",
        "http://example.org:80/",
        "https://example.org:443/",
        "https://example.org:8443/",
        "http://example.org:8080/",
        "http://example.org:3000/",
        "https://example.org:8448/",
    ] {
        assert!(ok(allowed), "{allowed} should be allowed");
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn concurrent_calls_for_one_url_share_one_fetch() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .respond_with(
            html("<head><title>Shared</title></head>").set_delay(Duration::from_millis(300)),
        )
        .expect(1)
        .mount(&server)
        .await;
    let previewer = Arc::new(test_previewer());
    let url = format!("{}/shared", server.uri());
    let tasks: Vec<_> = (0..6)
        .map(|_| {
            let (previewer, url) = (previewer.clone(), url.clone());
            tokio::spawn(async move { previewer.preview(&url).await })
        })
        .collect();
    for task in tasks {
        assert_eq!(task.await.unwrap().unwrap().title, "Shared");
    }
    assert!(previewer.in_flight.lock().unwrap().is_empty());
}

#[tokio::test]
async fn one_timeout_covers_every_redirect_hop() {
    let server = MockServer::start().await;
    let base = server.uri();
    for (from, to) in [("/h1", "/h2"), ("/h2", "/h3"), ("/h3", "/end")] {
        Mock::given(method("GET"))
            .and(path(from))
            .respond_with(redirect(&format!("{base}{to}")).set_delay(Duration::from_millis(400)))
            .mount(&server)
            .await;
    }
    Mock::given(method("GET"))
        .and(path("/end"))
        .respond_with(
            html("<head><title>Late</title></head>").set_delay(Duration::from_millis(400)),
        )
        .mount(&server)
        .await;
    // Every hop is well inside the 8 s request timeout; together they are not.
    let previewer = LinkPreviewer::with_limits(
        allow_test_loopback,
        user_agent(TEST_APP_VERSION),
        Duration::from_secs(1),
        4,
    )
    .unwrap();
    let started = Instant::now();
    assert_eq!(previewer.preview(&format!("{base}/h1")).await, None);
    assert!(started.elapsed() < Duration::from_millis(1500));
    let patient = LinkPreviewer::with_limits(
        allow_test_loopback,
        user_agent(TEST_APP_VERSION),
        Duration::from_secs(5),
        4,
    )
    .unwrap();
    assert_eq!(
        patient.preview(&format!("{base}/h1")).await.unwrap().title,
        "Late"
    );
}

#[test]
fn the_head_scan_finds_a_marker_split_across_chunks() {
    let page = b"<html><head><title>T</title></HEAD><body>rest";
    let expected = head_end(page).unwrap();
    assert_eq!(&page[expected..expected + 6], b"</HEAD");
    let scan = |chunks: Vec<&[u8]>| {
        let mut body = Vec::new();
        for chunk in chunks {
            let from = body.len().saturating_sub(HEAD_SCAN_OVERLAP);
            body.extend_from_slice(chunk);
            if let Some(end) = head_end_from(&body, from) {
                return Some(end);
            }
        }
        None
    };
    // Every two-chunk split, scanning only each new tail.
    for split in 1..page.len() {
        assert_eq!(
            scan(vec![&page[..split], &page[split..]]),
            Some(expected),
            "split at {split}"
        );
    }
    // One byte at a time.
    assert_eq!(scan(page.chunks(1).collect()), Some(expected));
    assert_eq!(head_end_from(b"<head><title>x", 3), None);
    assert_eq!(head_end_from(b"ab", 10), None);
}

#[test]
fn the_user_agent_names_neither_the_app_nor_its_version() {
    for version in ["2.7.1", " 2.7.1-beta+3 ", "2.7\r\nX-Evil: 1", ""] {
        assert_eq!(user_agent(version), PREVIEW_USER_AGENT);
    }
    assert!(!PREVIEW_USER_AGENT.to_ascii_lowercase().contains("synara"));
}

#[test]
fn only_raster_images_sniff_as_images() {
    assert_eq!(raster_image_type(PNG), Some("image/png"));
    assert_eq!(
        raster_image_type(&[0xff, 0xd8, 0xff, 0xe0]),
        Some("image/jpeg")
    );
    assert_eq!(raster_image_type(b"GIF89a...."), Some("image/gif"));
    assert_eq!(
        raster_image_type(b"RIFF\0\0\0\0WEBPVP8 "),
        Some("image/webp")
    );
    assert_eq!(raster_image_type(b"\0\0\0\x1cftypavif"), Some("image/avif"));
    assert_eq!(raster_image_type(b"<svg onload=alert(1)/>"), None);
    assert_eq!(raster_image_type(b"<?xml version=\"1.0\"?><svg/>"), None);
    assert_eq!(raster_image_type(b""), None);
}

#[test]
fn the_image_store_is_bounded_by_count_and_bytes() {
    let previewer = test_previewer();
    let first = previewer.store_image(PNG.to_vec(), "image/png");
    let handles: Vec<_> = (0..MAX_STORED_IMAGES)
        .map(|_| previewer.store_image(PNG.to_vec(), "image/png"))
        .collect();
    assert!(
        previewer.image(&first).is_none(),
        "the oldest image is dropped"
    );
    assert!(handles
        .iter()
        .all(|handle| previewer.image(handle).is_some()));

    let big = vec![0u8; MAX_IMAGE_BYTES];
    let kept: Vec<_> = (0..MAX_STORED_IMAGE_BYTES / MAX_IMAGE_BYTES + 1)
        .map(|_| previewer.store_image(big.clone(), "image/png"))
        .collect();
    let held: usize = kept
        .iter()
        .filter_map(|handle| previewer.image(handle))
        .map(|(bytes, _)| bytes.len())
        .sum();
    assert!(held <= MAX_STORED_IMAGE_BYTES);
    assert!(previewer.image(kept.last().unwrap()).is_some());
}

#[test]
fn a_taken_image_leaves_the_store() {
    let previewer = test_previewer();
    let kept = previewer.store_image(PNG.to_vec(), "image/png");
    let taken = previewer.store_image(PNG.to_vec(), "image/png");
    let (bytes, content_type) = previewer.take_image(&taken).expect("taken once");
    assert_eq!(bytes, PNG);
    assert_eq!(content_type, "image/png");
    assert!(previewer.take_image(&taken).is_none());
    assert!(previewer.image(&taken).is_none());
    assert!(previewer.image(&kept).is_some(), "other images stay");
    assert!(previewer.take_image("../etc").is_none());
    assert_eq!(previewer.images.lock().unwrap().len(), 1);
}

#[tokio::test]
async fn cancelled_fetch_cleans_up_site_turns() {
    let previewer = Arc::new(test_previewer());
    let site = "cancelled.example";
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/slow"))
        .respond_with(html(PAGE).set_delay(Duration::from_secs(10)))
        .mount(&server)
        .await;
    let url = format!("{}/slow", server.uri());
    let fetch = tokio::spawn({
        let previewer = previewer.clone();
        async move { previewer.fetch_bounded(&url).await }
    });
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert_eq!(previewer.site_turns.lock().unwrap().len(), 1);
    fetch.abort();
    let _ = fetch.await;
    assert!(
        previewer.site_turns.lock().unwrap().is_empty(),
        "aborted fetch must remove its idle site_turns entry ({site})"
    );
}

#[test]
fn site_turns_evicts_idle_entries_when_capped() {
    let previewer = test_previewer();
    for index in 0..=MAX_SITE_TURNS + 10 {
        let _ = previewer.site_turns(&format!("site-{index}.example"));
    }
    let remaining = previewer.site_turns.lock().unwrap().len();
    assert!(
        remaining <= MAX_SITE_TURNS,
        "site_turns should stay bounded at {MAX_SITE_TURNS}, got {remaining}"
    );
}
