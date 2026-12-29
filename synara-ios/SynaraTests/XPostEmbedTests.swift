import WebKit
import XCTest
@testable import Synara

/// Official first-party X post embeds: mirrors desktop `xEmbed.test.ts` and
/// `desktop_navigation::allowed_x_embed_navigation_matches_only_tweet_html_with_single_numeric_id`.
final class XPostEmbedTests: XCTestCase {
    func testStatusLinksFromXAndTwitterGiveThePostID() {
        XCTAssertEqual(XPostEmbed.statusID("https://x.com/example/status/1700000000000000001"), "1700000000000000001")
        XCTAssertEqual(XPostEmbed.statusID("https://twitter.com/example/status/20?s=20"), "20")
        XCTAssertEqual(XPostEmbed.statusID("https://mobile.x.com/example/status/20/video/1"), "20")
        XCTAssertEqual(XPostEmbed.statusID("https://x.com/i/web/status/20"), "20")
        XCTAssertEqual(XPostEmbed.statusID("https://www.twitter.com/example/statuses/20"), "20")
        XCTAssertNil(XPostEmbed.statusID("https://x.com/example"))
        XCTAssertNil(XPostEmbed.statusID("https://x.com.evil.example/a/status/20"))
        XCTAssertNil(XPostEmbed.statusID("https://x.com/a/status/20abc"))
        XCTAssertNil(XPostEmbed.statusID("https://user@x.com/a/status/20"))
        XCTAssertNil(XPostEmbed.statusID("ftp://x.com/a/status/20"))
    }

    func testTheFirstLinkOfAMessageIsTheOneThatEmbeds() {
        XCTAssertEqual(
            XPostEmbed.firstStatusLink(in: "look https://x.com/example/status/20 and https://example.org"),
            "https://x.com/example/status/20"
        )
        XCTAssertNil(XPostEmbed.firstStatusLink(in: "first https://example.org then https://x.com/a/status/20"))
        XCTAssertNil(XPostEmbed.firstStatusLink(in: "no links"))
    }

    func testEmbedURLBuildsValidatedOfficialTweetHTMLURL() {
        XCTAssertEqual(
            XPostEmbed.embedURL(id: "20", embedID: "synara-x-1", theme: .dark)?.absoluteString,
            "https://platform.twitter.com/embed/Tweet.html?dnt=true&embedId=synara-x-1&hideThread=true&id=20&lang=en&theme=dark"
        )
        XCTAssertEqual(
            XPostEmbed.embedURL(
                for: "https://x.com/example/status/1700000000000000001?s=20",
                embedID: "synara-x-2",
                theme: .light,
                lang: "en-US"
            )?.absoluteString,
            "https://platform.twitter.com/embed/Tweet.html?dnt=true&embedId=synara-x-2&hideThread=true&id=1700000000000000001&lang=en-US&theme=light"
        )
        XCTAssertNil(XPostEmbed.embedURL(id: "", embedID: "synara-x-1", theme: .dark))
        XCTAssertNil(XPostEmbed.embedURL(id: "20abc", embedID: "synara-x-1", theme: .dark))
        XCTAssertNil(XPostEmbed.embedURL(id: String(repeating: "1", count: 21), embedID: "synara-x-1", theme: .dark))
        XCTAssertNil(XPostEmbed.embedURL(id: "２０", embedID: "synara-x-1", theme: .dark))
        XCTAssertNil(XPostEmbed.embedURL(id: "20", embedID: "bad_id!", theme: .dark))
        XCTAssertNil(XPostEmbed.embedURL(id: "20", embedID: String(repeating: "a", count: 65), theme: .dark))
        XCTAssertNil(XPostEmbed.embedURL(id: "20", embedID: "synara-x-1", theme: .dark, lang: "english"))
        XCTAssertNil(XPostEmbed.embedURL(for: "https://example.org/status/20", embedID: "synara-x-1", theme: .dark))
    }

    func testAllowedEmbedNavigationMatchesOnlyTweetHTMLWithSingleNumericID() throws {
        let valid = try XCTUnwrap(URL(string: "https://platform.twitter.com/embed/Tweet.html?dnt=true&embedId=synara-x-1&hideThread=true&id=20&lang=en&theme=dark"))
        XCTAssertTrue(XPostEmbed.isAllowedEmbedNavigation(valid))
        let maxDigits = try XCTUnwrap(URL(string: "https://platform.twitter.com/embed/Tweet.html?id=\(String(repeating: "1", count: 20))"))
        XCTAssertTrue(XPostEmbed.isAllowedEmbedNavigation(maxDigits))

        let rejected = [
            "http://platform.twitter.com/embed/Tweet.html?id=20",
            "https://platform.twitter.com:443/embed/Tweet.html?id=20",
            "https://platform.twitter.com:8443/embed/Tweet.html?id=20",
            "https://user@platform.twitter.com/embed/Tweet.html?id=20",
            "https://user:pass@platform.twitter.com/embed/Tweet.html?id=20",
            "https://platform.twitter.com.evil.example/embed/Tweet.html?id=20",
            "https://platform.twitter.com/widgets.js?id=20",
            "https://platform.twitter.com/embed/Timeline.html?id=20",
            "https://platform.twitter.com/embed/Tweet.html/extra?id=20",
            "https://platform.twitter.com/embed/Tweet.html",
            "https://platform.twitter.com/embed/Tweet.html?id=",
            "https://platform.twitter.com/embed/Tweet.html?id=20abc",
            "https://platform.twitter.com/embed/Tweet.html?id=20&id=21",
            "https://platform.twitter.com/embed/Tweet.html?id=\(String(repeating: "1", count: 21))",
            "https://x.com/jack/status/20",
        ]
        for raw in rejected {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertFalse(XPostEmbed.isAllowedEmbedNavigation(url), "should reject \(raw)")
        }
    }

    func testSafeExternalLinkAllowsPublicWebAndBlocksUnsafeTargets() throws {
        XCTAssertTrue(XPostEmbed.isSafeExternalLink(try XCTUnwrap(URL(string: "https://x.com/jack/status/20"))))
        XCTAssertTrue(XPostEmbed.isSafeExternalLink(try XCTUnwrap(URL(string: "http://example.org/page"))))

        let blocked = [
            "javascript:alert(1)",
            "file:///etc/passwd",
            "https://user:pass@example.org/",
            "https://localhost/test",
            "http://127.0.0.1:8080/",
            "https://10.0.0.1/",
            "https://192.168.1.1/",
            "https://[::1]/",
            "https://[fe90::1]/",
            "https://[febf::1]/",
            "https://2130706433/",
            "https://myhost.local/",
        ]
        for raw in blocked {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertFalse(XPostEmbed.isSafeExternalLink(url), "should block \(raw)")
        }
    }

    func testParseEmbedEventHandlesTwttrMessagesJSONStringsAndFallbackResize() {
        XCTAssertEqual(
            XPostEmbed.parseEmbedEvent(
                ["twttr.embed": ["id": "synara-x-1", "method": "twttr.private.resize", "params": [["height": 342.2]]]],
                expectedEmbedID: "synara-x-1"
            ),
            .resize(height: 343)
        )
        XCTAssertEqual(
            XPostEmbed.parseEmbedEvent(
                #"{"twttr.embed":{"id":"synara-x-1","method":"twttr.private.resize","params":[{"height":10}]}}"#,
                expectedEmbedID: "synara-x-1"
            ),
            .resize(height: XPostEmbed.minHeight)
        )
        XCTAssertEqual(
            XPostEmbed.parseEmbedEvent(
                ["twttr.embed": ["id": "synara-x-1", "method": "twttr.private.resize", "params": [["height": 5000]]]],
                expectedEmbedID: "synara-x-1"
            ),
            .resize(height: XPostEmbed.maxHeight)
        )
        XCTAssertEqual(
            XPostEmbed.parseEmbedEvent(
                ["twttr.embed": ["id": "synara-x-1", "method": "twttr.private.rendered"]],
                expectedEmbedID: "synara-x-1"
            ),
            .rendered
        )
        XCTAssertEqual(
            XPostEmbed.parseEmbedEvent(
                ["twttr.embed": ["id": "synara-x-1", "method": "twttr.private.no_results"]],
                expectedEmbedID: "synara-x-1"
            ),
            .noResults
        )
        XCTAssertEqual(
            XPostEmbed.parseEmbedEvent(
                ["id": "synara-x-1", "synaraResize": 410],
                expectedEmbedID: "synara-x-1"
            ),
            .resize(height: 410)
        )

        // Mismatched embedID, invalid heights, unknown methods, bad JSON
        XCTAssertNil(XPostEmbed.parseEmbedEvent(["twttr.embed": ["id": "other", "method": "twttr.private.rendered"]], expectedEmbedID: "synara-x-1"))
        XCTAssertNil(XPostEmbed.parseEmbedEvent(["id": "other", "synaraResize": 300], expectedEmbedID: "synara-x-1"))
        XCTAssertNil(XPostEmbed.parseEmbedEvent(["twttr.embed": ["id": "synara-x-1", "method": "twttr.private.resize", "params": [["height": 0]]]], expectedEmbedID: "synara-x-1"))
        XCTAssertNil(XPostEmbed.parseEmbedEvent(["twttr.embed": ["id": "synara-x-1", "method": "twttr.private.resize", "params": [["height": "400"]]]], expectedEmbedID: "synara-x-1"))
        XCTAssertNil(XPostEmbed.parseEmbedEvent(["twttr.embed": ["id": "synara-x-1", "method": "twttr.private.unknown"]], expectedEmbedID: "synara-x-1"))
        XCTAssertNil(XPostEmbed.parseEmbedEvent("not json", expectedEmbedID: "synara-x-1"))
        XCTAssertNil(XPostEmbed.parseEmbedEvent(["id": "bad_id", "synaraResize": 300], expectedEmbedID: "bad_id"))
    }

    func testIgnoredNavigationErrorsAndResponseAndMessageOriginChecks() throws {
        XCTAssertTrue(XPostEmbed.isIgnoredNavigationError(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
        XCTAssertTrue(XPostEmbed.isIgnoredNavigationError(NSError(domain: "WebKitErrorDomain", code: 102)))
        XCTAssertFalse(XPostEmbed.isIgnoredNavigationError(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)))

        let validURL = try XCTUnwrap(URL(string: "https://platform.twitter.com/embed/Tweet.html?id=20"))
        let wrongURL = try XCTUnwrap(URL(string: "https://example.org/embed/Tweet.html?id=20"))
        XCTAssertTrue(XPostEmbed.isAllowedEmbedResponse(url: validURL, statusCode: 200))
        XCTAssertTrue(XPostEmbed.isAllowedEmbedResponse(url: validURL, statusCode: nil))
        XCTAssertFalse(XPostEmbed.isAllowedEmbedResponse(url: validURL, statusCode: 403))
        XCTAssertFalse(XPostEmbed.isAllowedEmbedResponse(url: validURL, statusCode: 404))
        XCTAssertFalse(XPostEmbed.isAllowedEmbedResponse(url: validURL, statusCode: 500))
        XCTAssertFalse(XPostEmbed.isAllowedEmbedResponse(url: wrongURL, statusCode: 200))
        XCTAssertFalse(XPostEmbed.isAllowedEmbedResponse(url: nil, statusCode: 200))

        XCTAssertTrue(XPostEmbed.isAllowedScriptMessageOrigin(
            scheme: "https",
            host: "platform.twitter.com",
            isMainFrame: true,
            requestURL: validURL
        ))
        XCTAssertFalse(XPostEmbed.isAllowedScriptMessageOrigin(
            scheme: "https",
            host: "platform.twitter.com",
            isMainFrame: false,
            requestURL: validURL
        ))
        XCTAssertFalse(XPostEmbed.isAllowedScriptMessageOrigin(
            scheme: "http",
            host: "platform.twitter.com",
            isMainFrame: true,
            requestURL: validURL
        ))
        XCTAssertFalse(XPostEmbed.isAllowedScriptMessageOrigin(
            scheme: "https",
            host: "evil.example",
            isMainFrame: true,
            requestURL: validURL
        ))
        XCTAssertFalse(XPostEmbed.isAllowedScriptMessageOrigin(
            scheme: "https",
            host: "platform.twitter.com",
            isMainFrame: true,
            requestURL: wrongURL
        ))
    }

    @MainActor
    func testWebViewConfigurationAllowsInlineTapPlaybackAndMobileViewport() {
        let controller = WKUserContentController()
        let config = XPostEmbed.makeWebViewConfiguration(userContentController: controller)
        XCTAssertTrue(config.userContentController === controller)
        XCTAssertFalse(config.websiteDataStore.isPersistent)
        XCTAssertTrue(config.allowsInlineMediaPlayback)
        XCTAssertEqual(config.mediaTypesRequiringUserActionForPlayback, [])
        XCTAssertTrue(config.allowsPictureInPictureMediaPlayback)
        XCTAssertEqual(config.defaultWebpagePreferences.preferredContentMode, .mobile)
        XCTAssertTrue(config.preferences.isElementFullscreenEnabled)
    }

    func testBridgeScriptInjectsViewportStylesAndAvoidsDocumentElementHeightRatchet() {
        let script = XPostEmbed.bridgeScript(fallbackEmbedID: "synara-x-1")
        XCTAssertTrue(script.contains("width=device-width"))
        XCTAssertTrue(script.contains("initial-scale=1.0"))
        XCTAssertTrue(script.contains("shrink-to-fit=no"))
        XCTAssertFalse(script.contains("viewport-fit=cover"))
        XCTAssertTrue(script.contains("synara-x-embed-style"))
        XCTAssertTrue(script.contains("overflow-x: hidden"))
        XCTAssertTrue(script.contains("height: auto !important"))
        XCTAssertTrue(script.contains("min-height: 0 !important"))
        XCTAssertTrue(script.contains("app.firstElementChild"))
        XCTAssertTrue(script.contains("MutationObserver"))
        XCTAssertTrue(script.contains(#"messageHandlers[handlerName]"#))
        XCTAssertTrue(script.contains(#"var handlerName = "synaraXEmbed";"#))
        XCTAssertTrue(script.contains("URLSearchParams"))
        XCTAssertFalse(script.contains("document.documentElement.scrollHeight"))
        XCTAssertFalse(script.contains("app.getBoundingClientRect().height"))
        XCTAssertFalse(script.contains("observer.observe(document.documentElement)"))
        XCTAssertTrue(
            script.contains(#"event.origin !== "https://platform.twitter.com" || event.source !== window"#)
        )
    }

    func testBridgeScriptSafelyQuotesHandlerNameAndSpecialEmbedIDCharacters() {
        let script = XPostEmbed.bridgeScript(
            fallbackEmbedID: #"a"b</script>"# + "\u{2028}\u{2029}",
            messageHandlerName: #"bad"]alert(1)//"#
        )
        XCTAssertFalse(script.contains("</script>"))
        XCTAssertFalse(script.contains("\u{2028}"))
        XCTAssertFalse(script.contains("\u{2029}"))
        XCTAssertTrue(script.contains(#"<\/script>"#))
        XCTAssertTrue(script.contains(#"\u2028"#))
        XCTAssertTrue(script.contains(#"\u2029"#))
        XCTAssertTrue(script.contains(#"bad\"]alert(1)"#))
        XCTAssertFalse(script.contains(#"messageHandlers["bad"]"#))
    }

    @MainActor
    func testBridgeScriptSetsMobileViewportAndShrinksHeightInLiveWKWebView() async throws {
        final class LiveTestDelegate: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
            var onLoadFinished: (() -> Void)?
            var onEvent: ((XPostEmbed.EmbedEvent) -> Void)?
            private let expectedEmbedID: String

            init(expectedEmbedID: String) {
                self.expectedEmbedID = expectedEmbedID
            }

            func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
                let callback = onLoadFinished
                onLoadFinished = nil
                callback?()
            }

            func userContentController(
                _ userContentController: WKUserContentController,
                didReceive message: WKScriptMessage
            ) {
                guard let event = XPostEmbed.parseEmbedEvent(
                    message.body,
                    expectedEmbedID: expectedEmbedID
                ) else {
                    return
                }
                onEvent?(event)
            }
        }

        let embedID = "synara-x-live"
        let delegate = LiveTestDelegate(expectedEmbedID: embedID)
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: XPostEmbed.bridgeScript(fallbackEmbedID: embedID),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        controller.add(delegate, name: XPostEmbed.scriptMessageHandlerName)

        let config = XPostEmbed.makeWebViewConfiguration(userContentController: controller)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 315, height: 280), configuration: config)
        webView.navigationDelegate = delegate
        defer {
            controller.removeScriptMessageHandler(forName: XPostEmbed.scriptMessageHandlerName)
            webView.navigationDelegate = nil
        }

        let loaded = expectation(description: "stub Tweet.html finished loading")
        delegate.onLoadFinished = { loaded.fulfill() }

        let baseURL = try XCTUnwrap(
            URL(string: "https://platform.twitter.com/embed/Tweet.html?id=20&embedId=\(embedID)")
        )
        webView.loadHTMLString(
            #"<!doctype html><html><head><meta charset="utf-8"/></head><body><div id="app"></div></body></html>"#,
            baseURL: baseURL
        )
        await fulfillment(of: [loaded], timeout: 10)

        let innerWidth = try await webView.evaluateJavaScript("window.innerWidth") as? NSNumber
        XCTAssertEqual(innerWidth?.doubleValue, 315)

        let grew = expectation(description: "reported initial 600px child height")
        var observedHeights: [CGFloat] = []
        delegate.onEvent = { event in
            if case let .resize(height) = event {
                observedHeights.append(height)
                if height == 600 {
                    grew.fulfill()
                }
            }
        }
        _ = try await webView.evaluateJavaScript(
            #"document.getElementById("app").innerHTML = '<div id="tweet-root" style="height:600px;width:100%;"></div>';"#
        )
        await fulfillment(of: [grew], timeout: 10)

        // Simulate SwiftUI stretching the WKWebView frame to 600pt, then shrinking content to 240px.
        webView.frame = CGRect(x: 0, y: 0, width: 315, height: 600)
        webView.layoutIfNeeded()

        let shrank = expectation(description: "reported shrunk 240px child height")
        delegate.onEvent = { event in
            if case let .resize(height) = event {
                observedHeights.append(height)
                if height == 240 {
                    shrank.fulfill()
                }
            }
        }
        _ = try await webView.evaluateJavaScript(
            #"document.getElementById("tweet-root").style.height = "240px";"#
        )
        await fulfillment(of: [shrank], timeout: 10)

        XCTAssertTrue(observedHeights.contains(600))
        XCTAssertEqual(observedHeights.last, 240)
    }
}
