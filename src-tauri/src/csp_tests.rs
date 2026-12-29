//! CSP unit tests: verify production CSP restricts network, media, and frame
//! sources to the app, Tauri IPC, the local media protocol, the built-in
//! GIF/Facebook CDNs, and X's official embed frame.

fn csp(key: &str) -> String {
    let config: serde_json::Value =
        serde_json::from_str(include_str!("../tauri.conf.json")).expect("tauri.conf.json");
    config["app"]["security"][key]
        .as_str()
        .unwrap_or_else(|| panic!("app.security.{key}"))
        .to_owned()
}

fn directive(policy: &str, name: &str) -> Vec<String> {
    policy
        .split(';')
        .map(str::trim)
        .find_map(|part| part.strip_prefix(name).map(str::trim))
        .unwrap_or_else(|| panic!("{name} directive"))
        .split_whitespace()
        .map(str::to_owned)
        .collect()
}

#[test]
fn production_csp_loads_media_only_through_the_app() {
    let policy = csp("csp");
    // Images and media come from the bundle, blobs and synara-media: (served
    // as http://synara-media.localhost on Windows); the only remote ones are
    // the built-in GIF providers' CDNs, which forbid re-hosting, and Facebook's
    // CDN for opt-in video cards. X posts render in X's official embed frame
    // (`frame-src`).
    assert_eq!(
        directive(&policy, "img-src"),
        [
            "'self'",
            "data:",
            "blob:",
            "synara-media:",
            "http://synara-media.localhost",
            "https://static.klipy.com",
            "https://static1.klipy.com",
            "https://static2.klipy.com",
            "https://*.giphy.com",
            "https://*.fbcdn.net"
        ]
    );
    assert_eq!(
        directive(&policy, "media-src"),
        [
            "'self'",
            "data:",
            "blob:",
            "synara-media:",
            "http://synara-media.localhost",
            "https://*.fbcdn.net"
        ]
    );
    assert_eq!(
        directive(&policy, "frame-src"),
        ["https://platform.twitter.com"]
    );
    assert_eq!(directive(&policy, "form-action"), ["'none'"]);
    assert_eq!(directive(&policy, "object-src"), ["'none'"]);
    assert_eq!(
        directive(&policy, "script-src"),
        ["'self'", "'wasm-unsafe-eval'"]
    );
}

#[test]
fn production_csp_forbids_blanket_https_and_loopback_matrix_paths() {
    let connect = directive(&csp("csp"), "connect-src");
    // Homeserver discovery runs in Rust Core via Tauri IPC; the webview only
    // reaches its own bundle, IPC, synara-media, and the built-in GIF search APIs.
    assert_eq!(
        connect,
        [
            "'self'",
            "blob:",
            "ipc:",
            "http://ipc.localhost",
            "synara-media:",
            "http://synara-media.localhost",
            "https://api.klipy.com",
            "https://api.giphy.com"
        ]
    );
    assert!(!connect
        .iter()
        .any(|source| source == "https:" || source == "http:" || source.starts_with("ws")));
    assert!(!connect.iter().any(|source| {
        source.contains("localhost:")
            || source.contains("127.0.0.1")
            || source.contains("[::1]")
            || source.contains("/.well-known/")
    }));
}

#[test]
fn dev_csp_alone_allows_the_vite_dev_server() {
    let dev = directive(&csp("devCsp"), "connect-src");
    assert!(dev.iter().any(|source| source == "ws://localhost:*"));
    assert!(dev.iter().any(|source| source == "http://localhost:*"));
    let production = directive(&csp("csp"), "connect-src");
    assert!(!production
        .iter()
        .any(|source| source == "http://localhost:*"));
    assert_eq!(
        directive(&csp("devCsp"), "frame-src"),
        ["https://platform.twitter.com"]
    );
}
