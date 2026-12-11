import Network
import UIKit
import XCTest
@testable import Synara

/// Link preview gating and first-link rules, as desktop's
/// `nativeLinkUnfurl.test.ts`.
final class LinkPreviewsTests: XCTestCase {
    private func row(
        _ body: String?,
        enabled: Bool = true,
        approval: Bool = false,
        gif: Bool = false,
        xPost: Bool = false
    ) -> LinkPreviewPolicy.Row {
        LinkPreviewPolicy.Row(
            body: body,
            isEnabled: enabled,
            isAgentApproval: approval,
            hasInlineGif: gif,
            hasXPost: xPost
        )
    }

    func testOnlyTheFirstLinkGetsAPreview() {
        let body = "read https://example.org/a then https://example.org/b"
        XCTAssertEqual(LinkPreviewPolicy.previewURL(for: row(body))?.absoluteString, "https://example.org/a")
        XCTAssertNil(LinkPreviewPolicy.previewURL(for: row("no links here")))
        XCTAssertNil(LinkPreviewPolicy.previewURL(for: row("")))
    }

    func testTheSettingGatesThePreview() {
        XCTAssertNil(LinkPreviewPolicy.previewURL(for: row("https://example.org/a", enabled: false)))
    }

    func testOtherCardsAndMediaSkipThePreview() {
        let body = "https://example.org/a"
        XCTAssertNil(LinkPreviewPolicy.previewURL(for: row(nil)), "media, agent cards and placeholders have no body")
        XCTAssertNil(LinkPreviewPolicy.previewURL(for: row(body, approval: true)))
        XCTAssertNil(LinkPreviewPolicy.previewURL(for: row(body, gif: true)))
        XCTAssertNil(LinkPreviewPolicy.previewURL(for: row(body, xPost: true)))
    }

    func testTheSettingDefaultsToTrustedRoomsAndMigratesLegacyBool() {
        XCTAssertEqual(RichLinkSettings.registeredDefaults[RichLinkSettings.linkPreviewsKey], true)
        let store = InMemorySettingsStore()
        XCTAssertEqual(LinkPreviewMode.resolve(from: store), .trusted)
        // Legacy boolean opt-out migrates to .never without losing the choice.
        store.set(false, for: RichLinkSettings.linkPreviewsKey)
        XCTAssertEqual(LinkPreviewMode.resolve(from: store), .never)
        // Explicit string mode takes precedence.
        store.setString(LinkPreviewMode.always.rawValue, for: RichLinkSettings.linkPreviewsModeKey)
        XCTAssertEqual(LinkPreviewMode.resolve(from: store), .always)

        XCTAssertTrue(LinkPreviewPolicy.loadsAutomatically(mode: .trusted, isDirect: true, joinRule: "public"))
        XCTAssertTrue(LinkPreviewPolicy.loadsAutomatically(mode: .trusted, isDirect: false, joinRule: "invite"))
        XCTAssertTrue(LinkPreviewPolicy.loadsAutomatically(mode: .trusted, isDirect: false, joinRule: "private"))
        XCTAssertFalse(LinkPreviewPolicy.loadsAutomatically(mode: .trusted, isDirect: false, joinRule: "public"))
        XCTAssertFalse(LinkPreviewPolicy.loadsAutomatically(mode: .trusted, isDirect: false, joinRule: "knock"))
        XCTAssertFalse(LinkPreviewPolicy.loadsAutomatically(mode: .trusted, isDirect: false, joinRule: nil))
        XCTAssertTrue(LinkPreviewPolicy.loadsAutomatically(mode: .always, isDirect: false, joinRule: "public"))
        XCTAssertFalse(LinkPreviewPolicy.loadsAutomatically(mode: .never, isDirect: true, joinRule: "invite"))
    }

    func testOnlyPublicWebLinksArePreviewed() throws {
        let previewable = { (value: String) -> Bool in
            LinkPreviewPolicy.isPreviewable(try XCTUnwrap(URL(string: value)))
        }
        XCTAssertTrue(try previewable("https://example.org/a?b=c"))
        XCTAssertTrue(try previewable("http://example.org/"))
        XCTAssertTrue(try previewable("https://8.8.8.8/"))
        XCTAssertTrue(try previewable("https://[2606:4700:4700::1111]/"))
        for refused in [
            "mailto:someone@example.org",
            "file:///etc/passwd",
            "ftp://example.org/",
            "https://user:pass@example.org/",
            "http://localhost/",
            "http://printer.local/",
            "http://router.lan/",
            "http://127.0.0.1/",
            "http://10.0.0.1/",
            "http://172.16.0.1/",
            "http://192.168.1.1/",
            "http://169.254.169.254/latest/meta-data/",
            "http://100.64.0.1/",
            "http://0.0.0.0/",
            "http://2130706433/",
            "http://0x7f.1/",
            "http://[::1]/",
            "http://[::ffff:127.0.0.1]/",
            "http://[fd00::1]/",
            "http://[fe80::1]/",
            "http://[ff02::1]/",
            "http://[2001:2::1]/",
            "http://[2001:20::1]/",
            "http://[3fff::1]/",
            "http://[100::1]/",
            "http://[4000::1]/",
            "http://[64:ff9b::10.0.0.1]/",
            "http://[2002:7f00:1::]/",
        ] {
            XCTAssertFalse(try previewable(refused), refused)
        }
    }

    func testTheCardAlwaysNamesTheHost() throws {
        let url = try XCTUnwrap(URL(string: "https://www.Example.org/a"))
        XCTAssertEqual(LinkPreviewStore.hostName(for: url), "example.org")
        let named = LinkPreviewStore.makePreview(LinkPreviewContent(url: url, title: "T", siteName: "Example"))
        XCTAssertEqual(named.source, "example.org · Example")
        // A page cannot pass itself off as another site: the host comes first.
        let spoof = try XCTUnwrap(URL(string: "https://evil.example/login"))
        let claimed = LinkPreviewStore.makePreview(LinkPreviewContent(url: spoof, title: "Sign in", siteName: "Apple"))
        XCTAssertEqual(claimed.source, "evil.example · Apple")
        let unnamed = LinkPreviewStore.makePreview(
            LinkPreviewContent(url: url, title: "T", description: "", siteName: " ")
        )
        XCTAssertEqual(unnamed.source, "example.org")
        XCTAssertNil(unnamed.description)
        XCTAssertNil(unnamed.image)
        let same = LinkPreviewStore.makePreview(LinkPreviewContent(url: url, title: "T", siteName: "Example.org"))
        XCTAssertEqual(same.source, "example.org")
    }

    func testImagesAreThumbnailedAndNonImagesDropped() throws {
        let png = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 400)).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
        }
        let thumbnail = try XCTUnwrap(LinkPreviewStore.thumbnail(from: png))
        let longest = max(thumbnail.size.width * thumbnail.scale, thumbnail.size.height * thumbnail.scale)
        XCTAssertLessThanOrEqual(longest, CGFloat(LinkPreviewStore.maxImagePixels))
        XCTAssertNil(LinkPreviewStore.thumbnail(from: Data("<svg onload=alert(1)/>".utf8)))
        XCTAssertEqual(LinkPreviewStore.maxSourcePixels, 16_000_000)
        XCTAssertNil(LinkPreviewStore.thumbnail(from: Data()))
    }

    func testTheStoreAsksCoreOnlyForPreviewableLinks() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/a"))
        let local = try XCTUnwrap(URL(string: "http://192.168.1.1/"))
        let fetcher = CountingLinkPreviewFetcher(previews: [
            url: LinkPreviewContent(url: url, title: "Example page", description: "About it", siteName: "Example"),
            local: LinkPreviewContent(url: local, title: "Router"),
        ])
        let store = LinkPreviewStore()
        let loaded = await store.preview(for: url, using: fetcher)
        XCTAssertEqual(loaded?.title, "Example page")
        XCTAssertEqual(loaded?.description, "About it")
        XCTAssertEqual(loaded?.siteName, "Example")
        // Kept for the session: scrolling back does not ask Core again.
        _ = await store.preview(for: url, using: fetcher)
        let refused = await store.preview(for: local, using: fetcher)
        XCTAssertNil(refused)
        XCTAssertEqual(fetcher.requested, [url])
    }

    func testFailedPreviewsAreLeftToCore() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/missing"))
        let fetcher = CountingLinkPreviewFetcher(previews: [:])
        let store = LinkPreviewStore()
        let first = await store.preview(for: url, using: fetcher)
        let second = await store.preview(for: url, using: fetcher)
        XCTAssertNil(first)
        XCTAssertNil(second)
        XCTAssertEqual(fetcher.requested, [url, url], "Core remembers failures, so the app does not")
    }

    func testFormattedMessagesPreviewTheirFirstLinkTarget() {
        let html = #"Read <a href="https://example.org/post">the post</a> and https://example.org/other"#
        var formatted = row("Read the post and https://example.org/other")
        formatted.html = html
        XCTAssertEqual(LinkPreviewPolicy.previewURL(for: formatted)?.absoluteString, "https://example.org/post")
        // Non-web hrefs are passed over, as desktop does.
        formatted.html = #"<a href="mailto:a@example.org">mail</a> <a href="https://example.org/b">b</a>"#
        XCTAssertEqual(LinkPreviewPolicy.previewURL(for: formatted)?.absoluteString, "https://example.org/b")
        // No web link in the HTML: the plain body's first link.
        formatted.html = "<b>Read</b> the post and https://example.org/other"
        XCTAssertEqual(LinkPreviewPolicy.previewURL(for: formatted)?.absoluteString, "https://example.org/other")
        // The formatted body's first link decides, even when it is local.
        formatted.html = #"<a href="http://192.168.1.1/">router</a> <a href="https://example.org/b">b</a>"#
        XCTAssertNil(LinkPreviewPolicy.previewURL(for: formatted))
    }

    func testMentionsAndPermalinksAreNeverPreviewed() {
        var mention = row("alice: hi")
        mention.html = #"<a href="https://matrix.to/#/@alice:matrix.example.org">alice</a>: hi"#
        XCTAssertNil(LinkPreviewPolicy.previewURL(for: mention))
        // A real link after the mention still gets its preview.
        mention.html = #"<a href="https://matrix.to/#/@alice:matrix.example.org">alice</a>: see <a href="https://example.org/x">x</a>"#
        XCTAssertEqual(LinkPreviewPolicy.previewURL(for: mention)?.absoluteString, "https://example.org/x")
        XCTAssertNil(LinkPreviewPolicy.previewURL(for: row("https://matrix.to/#/!room:example.org")))
    }

    func testAMentionsUserIDInThePlainBodyIsNotPreviewed() {
        // The formatted body holds the mention; the plain body spells the
        // user ID out. Its server name got a card ("Synapse is running").
        var mention = row("Why am I taking strays from @alice:matrix.example.org")
        mention.html = #"Why am I taking strays from <a href="https://matrix.to/#/@alice:matrix.example.org">Alice</a>"#
        XCTAssertNil(LinkPreviewPolicy.previewURL(for: mention))
        XCTAssertNil(LinkPreviewPolicy.previewURL(for: row("ask @alice:matrix.example.org or #general:example.org")))
        XCTAssertEqual(
            LinkPreviewPolicy.previewURL(for: row("@alice:matrix.example.org see https://example.com/x"))?.absoluteString,
            "https://example.com/x"
        )
    }

    func testFormattedMessagesPreviewTheirFirstPlainTextLink() {
        let body = "See https://example.org/first, and https://example.org/second."
        XCTAssertEqual(LinkPreviewPolicy.previewURL(for: row(body))?.absoluteString, "https://example.org/first")
        XCTAssertNil(LinkPreviewPolicy.previewURL(for: row("go to http://192.168.1.1/admin then https://example.org/")))
    }
}

/// Hands out fixed previews and records which links Core was asked for.
private final class CountingLinkPreviewFetcher: LinkPreviewFetching {
    private let previews: [URL: LinkPreviewContent]
    private let lock = NSLock()
    private var asked: [URL] = []

    init(previews: [URL: LinkPreviewContent]) {
        self.previews = previews
    }

    var requested: [URL] {
        lock.withLock { asked }
    }

    func preview(for url: URL) async -> LinkPreviewContent? {
        lock.withLock { asked.append(url) }
        return previews[url]
    }
}
