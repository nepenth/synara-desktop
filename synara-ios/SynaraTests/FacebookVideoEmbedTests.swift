import AVFoundation
import XCTest
@testable import Synara

/// Facebook video and reel embeds: matches desktop `facebookEmbed.test.ts` and
/// `desktop_facebook_embed.rs`.
final class FacebookVideoEmbedTests: XCTestCase {
    private let samplePluginHTML = """
    <!DOCTYPE html><html><body>
    <div><img class="_1p6f _3fnw img" src="https://scontent-lga3-2.xx.fbcdn.net/v/poster.jpg?oh=1&amp;oe=2" alt="" height="889" width="500" /></div>
    <div><img class="_2qgu img" src="https://scontent-lga3-2.xx.fbcdn.net/v/avatar.jpg?oh=3&amp;oe=4" alt="" aria-label="STAR AI" role="img" /><a title="STAR AI" target="_blank" href="/watch/123/?ref=embed_video">STAR AI</a></div>
    <div class="_5pbx userContent"><div class="text_exposed_root"><p>Christmas Eve on the porch. <span class="_5mfr"><span class="_6qdm">🎄</span></span></p><p>It&#039;s &quot;Silent Night&quot; &amp; snow.</p><span class="text_exposed_hide">...</span><div class="text_exposed_show"><p>Second part <span class="_6qdm">😅</span></p></div></div></div>
    <script>{"video_id":"1454507203502087","aspect_ratio":0.5625,"hd_src":"https:\\/\\/video-lga3-2.xx.fbcdn.net\\/o1\\/v\\/clip_720.mp4?oh=1&oe=2","sd_src":"https:\\/\\/video-lga3-2.xx.fbcdn.net\\/o1\\/v\\/clip_360.mp4?oh=1&oe=2","original_height":1920,"original_width":1080}</script>
    </body></html>
    """

    func testClassifiesSupportedFacebookVideoReelAndShareURLs() {
        XCTAssertEqual(
            FacebookVideoEmbed.classify("https://www.facebook.com/share/v/1CYBXkV3oe/"),
            .share("https://www.facebook.com/share/v/1CYBXkV3oe/")
        )
        XCTAssertEqual(
            FacebookVideoEmbed.classify("https://m.facebook.com/share/r/abc_123-XYZ/?mibextid=1"),
            .share("https://www.facebook.com/share/r/abc_123-XYZ/")
        )
        XCTAssertEqual(
            FacebookVideoEmbed.classify("https://fb.watch/abc123XYZ/"),
            .share("https://fb.watch/abc123XYZ/")
        )
        XCTAssertEqual(
            FacebookVideoEmbed.classify("https://www.facebook.com/reel/1454507203502087/?rdid=abc"),
            .canonical(id: "1454507203502087", url: "https://www.facebook.com/reel/1454507203502087/")
        )
        XCTAssertEqual(
            FacebookVideoEmbed.classify("https://www.facebook.com/reel/%31%32%33"),
            .canonical(id: "123", url: "https://www.facebook.com/reel/123/")
        )
        XCTAssertEqual(
            FacebookVideoEmbed.classify("https://www.facebook.com/watch/?v=1454507203502087&ref=sharing"),
            .canonical(id: "1454507203502087", url: "https://www.facebook.com/watch/?v=1454507203502087")
        )
        XCTAssertEqual(
            FacebookVideoEmbed.classify("https://facebook.com/some.page/videos/my-clip/9876543210/"),
            .canonical(id: "9876543210", url: "https://www.facebook.com/some.page/videos/9876543210/")
        )
        XCTAssertEqual(
            FacebookVideoEmbed.classify("https://www.facebook.com/video.php?v=55555"),
            .canonical(id: "55555", url: "https://www.facebook.com/watch/?v=55555")
        )

        // Non-video, non-ASCII digits, non-default port, or unsafe URLs are rejected.
        XCTAssertNil(FacebookVideoEmbed.classify("https://www.facebook.com/somepage"))
        XCTAssertNil(FacebookVideoEmbed.classify("https://www.facebook.com/groups/12345"))
        XCTAssertNil(FacebookVideoEmbed.classify("https://www.facebook.com/share/p/1CYBXkV3oe/"))
        XCTAssertNil(FacebookVideoEmbed.classify("https://facebook.com.evil.example/reel/123"))
        XCTAssertNil(FacebookVideoEmbed.classify("https://user:pass@www.facebook.com/reel/123"))
        XCTAssertNil(FacebookVideoEmbed.classify("ftp://www.facebook.com/reel/123"))
        XCTAssertNil(FacebookVideoEmbed.classify("https://www.facebook.com:4443/reel/123"))
        XCTAssertNil(FacebookVideoEmbed.classify("https://www.facebook.com/reel/١٢٣"))
    }

    func testFirstVideoLinkSelectsOnlyTheFirstLink() {
        XCTAssertEqual(
            FacebookVideoEmbed.firstVideoLink(in: "watch https://www.facebook.com/share/v/1CYBXkV3oe/ please"),
            "https://www.facebook.com/share/v/1CYBXkV3oe/"
        )
        XCTAssertNil(
            FacebookVideoEmbed.firstVideoLink(in: "first https://example.org then https://www.facebook.com/share/v/1CYBXkV3oe/")
        )
    }

    func testParsesPluginHTMLAndPrefersHDStream() throws {
        let video = try XCTUnwrap(FacebookVideoEmbed.parsePluginHTML(
            samplePluginHTML,
            canonicalID: "1454507203502087",
            canonicalURL: "https://www.facebook.com/reel/1454507203502087/"
        ))
        XCTAssertEqual(video.id, "1454507203502087")
        XCTAssertEqual(video.url, "https://www.facebook.com/reel/1454507203502087/")
        XCTAssertEqual(video.canonicalURL, "https://www.facebook.com/reel/1454507203502087/")
        XCTAssertEqual(video.authorName, "STAR AI")
        XCTAssertEqual(video.avatarURL, "https://scontent-lga3-2.xx.fbcdn.net/v/avatar.jpg?oh=3&oe=4")
        XCTAssertEqual(video.posterURL, "https://scontent-lga3-2.xx.fbcdn.net/v/poster.jpg?oh=1&oe=2")
        XCTAssertEqual(video.videoSrc, "https://video-lga3-2.xx.fbcdn.net/o1/v/clip_720.mp4?oh=1&oe=2")
        XCTAssertEqual(video.width, 1080)
        XCTAssertEqual(video.height, 1920)
        XCTAssertEqual(video.text, "Christmas Eve on the porch. 🎄\nIt's \"Silent Night\" & snow.\nSecond part 😅")
    }

    func testDropsChromePostersClampsExtremeAspectAndSupportsUserContentFallback() throws {
        let html = """
        <img class="_1p6f" src="https://static.xx.fbcdn.net/rsrc.php/v3/y1/r/placeholder.gif" />
        <div class="_5pbx userContent" data-ft="&#123;&quot;tn&quot;:&quot;K&quot;&#125;"><p>Short caption &amp; info</p></div>
        <script>{"sd_src":"https:\\/\\/video.xx.fbcdn.net\\/sd.mp4","hd_src":"https:\\/\\/video.xx.fbcdn.net\\/hd.mp4","original_width":1,"original_height":16384}</script>
        """
        let video = try XCTUnwrap(FacebookVideoEmbed.parsePluginHTML(
            html,
            canonicalID: "42",
            canonicalURL: "https://www.facebook.com/watch/?v=42"
        ))
        XCTAssertEqual(video.videoSrc, "https://video.xx.fbcdn.net/hd.mp4")
        XCTAssertNil(video.posterURL)
        XCTAssertNil(video.width)
        XCTAssertNil(video.height)
        XCTAssertNil(video.resolvedAspectRatio)
        XCTAssertEqual(video.text, "Short caption & info")
    }

    func testFallsBackToSDAndRejectsOffCDNStreams() throws {
        let sdOnly = #"<script>{"hd_src":null,"sd_src":"https:\/\/video.xx.fbcdn.net\/sd.mp4","aspect_ratio":1.777}</script>"#
        let video = try XCTUnwrap(FacebookVideoEmbed.parsePluginHTML(
            sdOnly,
            canonicalID: "42",
            canonicalURL: "https://www.facebook.com/watch/?v=42"
        ))
        XCTAssertEqual(video.videoSrc, "https://video.xx.fbcdn.net/sd.mp4")
        XCTAssertEqual(video.resolvedAspectRatio, 1.777)

        let offCDN = #"<script>{"hd_src":"https:\/\/evil.example\/a.mp4","sd_src":"https:\/\/fbcdn.net.evil.example\/b.mp4"}</script>"#
        XCTAssertNil(FacebookVideoEmbed.parsePluginHTML(
            offCDN,
            canonicalID: "42",
            canonicalURL: "https://www.facebook.com/watch/?v=42"
        ))
    }

    func testFetchResolvesShareRedirectStripsTrackersAndRejectsBadResponses() async throws {
        let pluginData = Data(samplePluginHTML.utf8)
        let session = StubURLProtocol.session { request in
            let url = request.url?.absoluteString ?? ""
            if url == "https://www.facebook.com/share/v/1CYBXkV3oe/" {
                return (
                    302,
                    ["Location": "https://www.facebook.com/reel/1454507203502087/?rdid=abc&share_url=foo"],
                    Data()
                )
            }
            if url.hasPrefix("https://www.facebook.com/plugins/video.php?") {
                return (200, ["Content-Type": "text/html; charset=\"utf-8\""], pluginData)
            }
            return (404, [:], Data())
        }

        let video = await FacebookVideoEmbed.fetch(
            "http://m.facebook.com/share/v/1CYBXkV3oe/?fbclid=TRACK",
            session: session
        )
        XCTAssertEqual(video?.id, "1454507203502087")
        XCTAssertEqual(video?.url, "https://www.facebook.com/reel/1454507203502087/")
        XCTAssertEqual(video?.canonicalURL, "https://www.facebook.com/reel/1454507203502087/")
        XCTAssertEqual(video?.videoSrc, "https://video-lga3-2.xx.fbcdn.net/o1/v/clip_720.mp4?oh=1&oe=2")
        XCTAssertEqual(StubURLProtocol.requests.count, 2)
        XCTAssertEqual(
            StubURLProtocol.requests.first?.value(forHTTPHeaderField: "User-Agent"),
            FacebookVideoEmbed.previewUserAgent
        )

        // Redirecting off Facebook fails closed without fetching a second host.
        let evilRedirect = StubURLProtocol.session { _ in
            (302, ["Location": "https://evil.example/reel/1454507203502087/"], Data())
        }
        let rejected = await FacebookVideoEmbed.fetch("https://www.facebook.com/share/v/1CYBXkV3oe/", session: evilRedirect)
        XCTAssertNil(rejected)
        XCTAssertEqual(StubURLProtocol.requests.count, 1)

        // Non-HTML plugin response is rejected.
        let nonHTML = StubURLProtocol.session { _ in
            (200, ["Content-Type": "application/json"], pluginData)
        }
        let wrongType = await FacebookVideoEmbed.fetch("https://www.facebook.com/reel/1454507203502087/", session: nonHTML)
        XCTAssertNil(wrongType)
    }

    func testStoreSupportsForceRefreshAndNeverCachesRawTrackerURLs() async {
        actor Counter {
            var count = 0
            func next() -> Int {
                count += 1
                return count
            }
        }
        let counter = Counter()
        let store = FacebookVideoStore { key in
            let n = await counter.next()
            return FacebookVideo(
                id: "1454507203502087",
                url: key,
                canonicalURL: "https://www.facebook.com/reel/1454507203502087/",
                authorName: "STAR AI",
                avatarURL: nil,
                text: "v\(n)",
                videoSrc: "https://video.xx.fbcdn.net/v\(n).mp4",
                posterURL: nil,
                width: 1080,
                height: 1920,
                aspectRatio: 0.5625
            )
        }

        let first = await store.video(for: "http://m.facebook.com/share/v/1CYBXkV3oe/?fbclid=TRACK")
        let cached = await store.video(for: "https://www.facebook.com/share/v/1CYBXkV3oe/")
        let refreshed = await store.video(for: "https://www.facebook.com/share/v/1CYBXkV3oe/", force: true)
        let afterRefresh = await store.video(for: "https://www.facebook.com/share/v/1CYBXkV3oe/")

        XCTAssertEqual(first?.videoSrc, "https://video.xx.fbcdn.net/v1.mp4")
        XCTAssertEqual(cached?.videoSrc, "https://video.xx.fbcdn.net/v1.mp4")
        XCTAssertEqual(refreshed?.videoSrc, "https://video.xx.fbcdn.net/v2.mp4")
        XCTAssertEqual(afterRefresh?.videoSrc, "https://video.xx.fbcdn.net/v2.mp4")
    }

    func testInlineVideoTimeFormattingHandlesEdgeCasesAndHours() {
        XCTAssertEqual(InlineVideoTimeFormatting.format(-5), "0:00")
        XCTAssertEqual(InlineVideoTimeFormatting.format(.nan), "0:00")
        XCTAssertEqual(InlineVideoTimeFormatting.format(.infinity), "0:00")
        XCTAssertEqual(InlineVideoTimeFormatting.format(0), "0:00")
        XCTAssertEqual(InlineVideoTimeFormatting.format(9.9), "0:09")
        XCTAssertEqual(InlineVideoTimeFormatting.format(65), "1:05")
        XCTAssertEqual(InlineVideoTimeFormatting.format(3661), "1:01:01")
    }

    @MainActor
    func testInlineVideoCoordinatorPausesPreviousPlayerAndTracksLifecycle() throws {
        let coordinator = InlineVideoPlaybackCoordinator()
        var audioSessionActivations = 0
        let first = InlineVideoPlayerController(
            coordinator: coordinator,
            configureAudioSession: { audioSessionActivations += 1 }
        )
        let second = InlineVideoPlayerController(
            coordinator: coordinator,
            configureAudioSession: { audioSessionActivations += 1 }
        )
        let urlA = try XCTUnwrap(URL(string: "https://video-lga3-2.xx.fbcdn.net/o1/v/a.mp4"))
        let urlB = try XCTUnwrap(URL(string: "https://video-lga3-2.xx.fbcdn.net/o1/v/b.mp4"))

        first.start(url: urlA)
        XCTAssertNotNil(first.player)
        XCTAssertEqual(coordinator.activeControllerID, ObjectIdentifier(first))
        XCTAssertEqual(audioSessionActivations, 1)

        // Starting a second inline video pauses the first and takes ownership.
        second.start(url: urlB)
        XCTAssertEqual(coordinator.activeControllerID, ObjectIdentifier(second))
        XCTAssertFalse(first.isPlaying)
        XCTAssertEqual(audioSessionActivations, 2)

        // Deactivating the first does not clear the second's active ownership.
        first.teardown(force: true)
        XCTAssertNil(first.player)
        XCTAssertEqual(coordinator.activeControllerID, ObjectIdentifier(second))

        // Fullscreen presentation protects the active player from transient cell teardown.
        second.isPresentingFullscreen = true
        second.teardown()
        XCTAssertNotNil(second.player)
        XCTAssertEqual(coordinator.activeControllerID, ObjectIdentifier(second))

        // Forced teardown always releases the player and clears coordinator state.
        second.teardown(force: true)
        XCTAssertNil(second.player)
        XCTAssertNil(coordinator.activeControllerID)
    }

    @MainActor
    func testInlineVideoControllerMuteAndScrubClamping() throws {
        let coordinator = InlineVideoPlaybackCoordinator()
        let controller = InlineVideoPlayerController(
            coordinator: coordinator,
            configureAudioSession: {}
        )
        let url = try XCTUnwrap(URL(string: "https://video-lga3-2.xx.fbcdn.net/o1/v/a.mp4"))
        controller.start(url: url)

        XCTAssertFalse(controller.isMuted)
        controller.toggleMute()
        XCTAssertTrue(controller.isMuted)
        XCTAssertEqual(controller.player?.isMuted, true)

        controller.beginScrubbing()
        controller.scrub(to: -10)
        XCTAssertEqual(controller.currentTime, 0)
        controller.endScrubbing(at: 12)
        XCTAssertEqual(controller.currentTime, 12)

        controller.teardown(force: true)
    }

    func testRichLinkEmbedsAvoidsUIViewControllerRepresentableVideoPlayerInTimelineCells() throws {
        // Timeline rows are hosted in UIHostingConfiguration cells, where
        // SwiftUI's AVKit.VideoPlayer (a UIViewControllerRepresentable) renders
        // an invalid-view yellow/red placeholder on iOS. Inline embeds must use
        // AVPlayerLayer via UIViewRepresentable instead.
        let fileURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Synara/Features/RichLinkEmbeds.swift")
        let source = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertFalse(
            source.contains("VideoPlayer("),
            "RichLinkEmbeds.swift must not embed AVKit.VideoPlayer directly inside UIHostingConfiguration timeline cells"
        )
        XCTAssertTrue(source.contains("AVPlayerLayer.self"))
    }
}
