import AVFoundation
import AVKit
import SwiftUI
import UIKit
import WebKit

/// A Klipy or GIPHY link played in place, loaded straight from the provider
/// as its terms require. If it fails to load, `onFailure` lets the row show
/// the link instead.
struct InlineGifView: View {
    let link: InlineGifLink
    let onFailure: () -> Void
    @State private var aspectRatio: CGFloat?

    private let maxSide: CGFloat = 280

    var body: some View {
        RemoteAnimatedImage(
            url: link.resolvedURL,
            contentMode: .scaleAspectFit,
            onLoad: { image in
                if image.size.height > 0 {
                    aspectRatio = image.size.width / image.size.height
                }
            },
            onFailure: onFailure
        ) {
            ZStack {
                SynaraColor.secondarySurface
                ProgressView()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(Text("GIF"))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("InlineGif")
    }

    private var size: CGSize {
        guard let aspectRatio, aspectRatio > 0 else {
            return CGSize(width: 220, height: 160)
        }
        let width = min(maxSide, maxSide * aspectRatio)
        return CGSize(width: width, height: width / aspectRatio)
    }
}

private enum XEmbedLoadState {
    case loading
    case ready
    case unavailable
}

/// Official first-party X post embed rendered via X's `platform.twitter.com/embed/Tweet.html`
/// document inside a lightweight non-persistent `WKWebView` (`UIViewRepresentable`, safe inside
/// `UIHostingConfiguration` collection view cells).
struct XPostEmbedView: View {
    let url: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @State private var embedID = "synara-x-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
    @State private var height: CGFloat?
    @State private var loadState: XEmbedLoadState = .loading

    private var theme: XPostEmbed.Theme {
        colorScheme == .dark ? .dark : .light
    }

    private var loadKey: String {
        "\(url)|\(theme.rawValue)"
    }

    private var embedURL: URL? {
        XPostEmbed.embedURL(for: url, embedID: embedID, theme: theme)
    }

    private var resolvedHeight: CGFloat {
        loadState == .ready ? (height ?? XPostEmbed.defaultHeight) : 1
    }

    var body: some View {
        Group {
            if loadState == .unavailable || embedURL == nil {
                Color.clear
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            } else if let embedURL {
                XPostEmbedWebView(
                    url: embedURL,
                    embedID: embedID,
                    onEvent: handleEvent,
                    onOpenExternalURL: { target in
                        openURL(target)
                    }
                )
                .id(loadKey)
                .frame(maxWidth: 460, minHeight: resolvedHeight, maxHeight: resolvedHeight)
                .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous))
                .opacity(loadState == .ready ? 1 : 0)
                .accessibilityLabel(Text("Post on X"))
                .accessibilityIdentifier("XPostCard")
            }
        }
        .onChange(of: loadKey) { _ in
            height = nil
            loadState = .loading
            embedID = "synara-x-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        }
        .task(id: loadKey) {
            try? await Task.sleep(nanoseconds: XPostEmbed.loadTimeoutSeconds * 1_000_000_000)
            guard Task.isCancelled == false, loadState == .loading else {
                return
            }
            loadState = .unavailable
        }
    }

    private func handleEvent(_ event: XPostEmbed.EmbedEvent) {
        switch event {
        case let .resize(nextHeight):
            height = nextHeight
            loadState = .ready
        case .rendered:
            loadState = .ready
        case .noResults:
            loadState = .unavailable
        }
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?

    init(_ delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

private struct XPostEmbedWebView: UIViewRepresentable {
    let url: URL
    let embedID: String
    let onEvent: (XPostEmbed.EmbedEvent) -> Void
    let onOpenExternalURL: (URL) -> Void

    private static let messageHandlerName = "synaraXEmbed"

    func makeCoordinator() -> Coordinator {
        Coordinator(embedID: embedID, onEvent: onEvent, onOpenExternalURL: onOpenExternalURL)
    }

    func makeUIView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        let userScript = WKUserScript(
            source: Self.bridgeScript(embedID: embedID),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        controller.addUserScript(userScript)
        controller.add(WeakScriptMessageHandler(context.coordinator), name: Self.messageHandlerName)

        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = [.all]
        config.allowsPictureInPictureMediaPlayback = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear

        context.coordinator.loadedURL = url
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.embedID = embedID
        context.coordinator.onEvent = onEvent
        context.coordinator.onOpenExternalURL = onOpenExternalURL
        if context.coordinator.loadedURL != url {
            context.coordinator.loadedURL = url
            webView.load(URLRequest(url: url))
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: messageHandlerName)
    }

    private static func bridgeScript(embedID: String) -> String {
        """
        (function() {
          var embedId = \(quotedJSString(embedID));
          var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(messageHandlerName);
          if (!handler) return;
          window.addEventListener("message", function(event) {
            if (event.origin !== "https://platform.twitter.com" || event.source !== window) return;
            var data = event.data;
            if (typeof data === "string") {
              try { data = JSON.parse(data); } catch (_) { return; }
            }
            if (data && typeof data === "object" && data["twttr.embed"]) {
              handler.postMessage(data);
            }
          });
          var lastHeight = 0;
          function reportHeight() {
            var app = document.getElementById("app");
            var h = Math.ceil(Math.max(
              app ? app.scrollHeight : 0,
              app ? app.getBoundingClientRect().height : 0,
              document.documentElement.scrollHeight || 0
            ));
            if (h > 40 && h !== lastHeight) {
              lastHeight = h;
              handler.postMessage({ synaraResize: h, id: embedId });
            }
          }
          function attachObserver() {
            reportHeight();
            if (window.ResizeObserver) {
              var observer = new ResizeObserver(reportHeight);
              window.__synaraXResizeObserver = observer;
              observer.observe(document.documentElement);
              var app = document.getElementById("app");
              if (app) observer.observe(app);
            }
          }
          if (document.readyState === "loading") {
            document.addEventListener("DOMContentLoaded", attachObserver, { once: true });
          } else {
            attachObserver();
          }
        })();
        """
    }

    private static func quotedJSString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let array = String(data: data, encoding: .utf8),
              array.count >= 2
        else {
            return "\"\""
        }
        return String(array.dropFirst().dropLast())
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var embedID: String
        var onEvent: (XPostEmbed.EmbedEvent) -> Void
        var onOpenExternalURL: (URL) -> Void
        var loadedURL: URL?

        init(
            embedID: String,
            onEvent: @escaping (XPostEmbed.EmbedEvent) -> Void,
            onOpenExternalURL: @escaping (URL) -> Void
        ) {
            self.embedID = embedID
            self.onEvent = onEvent
            self.onOpenExternalURL = onOpenExternalURL
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard message.name == XPostEmbedWebView.messageHandlerName,
                  XPostEmbed.isAllowedScriptMessageOrigin(
                      scheme: message.frameInfo.securityOrigin.`protocol`,
                      host: message.frameInfo.securityOrigin.host,
                      isMainFrame: message.frameInfo.isMainFrame,
                      requestURL: message.frameInfo.request.url
                  ),
                  let event = XPostEmbed.parseEmbedEvent(message.body, expectedEmbedID: embedID)
            else {
                return
            }
            Task { @MainActor [weak self] in
                self?.onEvent(event)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let target = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            if navigationAction.navigationType == .linkActivated {
                if XPostEmbed.isSafeExternalLink(target) {
                    Task { @MainActor [weak self] in
                        self?.onOpenExternalURL(target)
                    }
                }
                decisionHandler(.cancel)
                return
            }
            if navigationAction.targetFrame?.isMainFrame == true,
               XPostEmbed.isAllowedEmbedNavigation(target)
            {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            if navigationResponse.isForMainFrame {
                let statusCode = (navigationResponse.response as? HTTPURLResponse)?.statusCode
                if XPostEmbed.isAllowedEmbedResponse(
                    url: navigationResponse.response.url,
                    statusCode: statusCode
                ) == false {
                    Task { @MainActor [weak self] in
                        self?.onEvent(.noResults)
                    }
                    decisionHandler(.cancel)
                    return
                }
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            if let committedURL = webView.url,
               XPostEmbed.isAllowedEmbedNavigation(committedURL) == false
            {
                webView.stopLoading()
                Task { @MainActor [weak self] in
                    self?.onEvent(.noResults)
                }
            }
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.navigationType == .linkActivated,
               let target = navigationAction.request.url,
               XPostEmbed.isSafeExternalLink(target)
            {
                Task { @MainActor [weak self] in
                    self?.onOpenExternalURL(target)
                }
            }
            return nil
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handleLoadFailure(error)
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            handleLoadFailure(error)
        }

        private func handleLoadFailure(_ error: Error) {
            if XPostEmbed.isIgnoredNavigationError(error as NSError) {
                return
            }
            Task { @MainActor [weak self] in
                self?.onEvent(.noResults)
            }
        }
    }
}

/// The Facebook video card for a public video, reel, or share link; nothing
/// while it loads or when unavailable, so the link in the message stands alone.
struct FacebookVideoEmbedView: View {
    let url: String
    @State private var video: FacebookVideo?
    @State private var retryCount = 0

    var body: some View {
        ZStack {
            if let video {
                FacebookVideoCard(video: video) {
                    guard retryCount == 0 else { return }
                    retryCount += 1
                }
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .accessibilityHidden(video == nil)
        .task(id: url) {
            video = nil
            retryCount = 0
            let loaded = await FacebookVideoStore.shared.video(for: url)
            if Task.isCancelled == false {
                video = loaded
            }
        }
        .task(id: "\(url)|retry|\(retryCount)") {
            guard retryCount > 0 else { return }
            let refreshed = await FacebookVideoStore.shared.video(for: url, force: true)
            if Task.isCancelled == false, let refreshed {
                video = refreshed
            }
        }
    }
}

/// The preview card for a message's first link (Settings → Link previews),
/// fetched by Core on this device; when `automatic` is false (untrusted rooms
/// under the default "Trusted rooms" setting), nothing is fetched until the
/// reader taps "Show preview".
struct LinkPreviewEmbedView: View {
    let url: URL
    var automatic: Bool = true
    @Environment(\.appEnvironment) private var environment
    @State private var revealedURL: URL?
    @State private var preview: LinkPreview?
    @State private var isLoading = false
    @State private var didAttemptLoad = false

    private var shouldFetch: Bool {
        automatic || revealedURL == url
    }

    var body: some View {
        ZStack(alignment: .leading) {
            if let preview {
                LinkPreviewCard(preview: preview)
            } else if shouldFetch == false {
                let host = LinkPreviewStore.hostName(for: url)
                Button {
                    revealedURL = url
                } label: {
                    HStack(spacing: SynaraSpacing.small) {
                        Image(systemName: "link")
                            .font(.system(size: 12, weight: .medium))
                        Text("Show preview · \(host)")
                            .font(SynaraTypography.messageMeta)
                            .lineLimit(1)
                    }
                    .foregroundStyle(SynaraColor.secondaryText)
                    .padding(.horizontal, SynaraSpacing.small)
                    .padding(.vertical, SynaraSpacing.xSmall)
                    .frame(minHeight: SynaraHitTarget.minimum)
                    .synaraAccessibleSurfaceFill(
                        SynaraColor.mutedControl.opacity(0.45),
                        opaqueFill: SynaraColor.surface
                    )
                    .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.control, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Show link preview for \(host)"))
                .accessibilityIdentifier("LinkPreviewRevealButton")
            } else if revealedURL == url && isLoading {
                HStack(spacing: SynaraSpacing.small) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading preview…")
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                }
                .padding(.horizontal, SynaraSpacing.small)
                .padding(.vertical, SynaraSpacing.xSmall)
                .frame(minHeight: SynaraHitTarget.minimum)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("LinkPreviewLoadingIndicator")
            } else if revealedURL == url && didAttemptLoad {
                Text("Preview unavailable")
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .padding(.horizontal, SynaraSpacing.small)
                    .padding(.vertical, SynaraSpacing.xSmall)
                    .accessibilityIdentifier("LinkPreviewUnavailableText")
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .accessibilityHidden(preview == nil && shouldFetch && revealedURL != url)
        .task(id: "\(url.absoluteString)|\(shouldFetch)") {
            preview = nil
            didAttemptLoad = false
            guard shouldFetch else {
                isLoading = false
                return
            }
            isLoading = true
            let loaded = await LinkPreviewStore.shared.preview(for: url, using: environment.linkPreviews)
            if Task.isCancelled == false {
                preview = loaded
                isLoading = false
                didAttemptLoad = true
            }
        }
    }
}

/// A flat card on a quiet inset, like the restyled agent cards: the host (and
/// the page's own site name after it), title and description beside the
/// page's image.
struct LinkPreviewCard: View {
    let preview: LinkPreview
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            openURL(preview.url)
        } label: {
            HStack(alignment: .top, spacing: SynaraSpacing.small) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: preview.source)
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .lineLimit(1)
                    Text(verbatim: preview.title)
                        .font(SynaraTypography.emphasis)
                        .foregroundStyle(SynaraColor.primaryText)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    if let description = preview.description {
                        Text(verbatim: description)
                            .font(SynaraTypography.messageMeta)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                if let image = preview.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.control, style: .continuous))
                        .accessibilityHidden(true)
                }
            }
            .padding(SynaraSpacing.small)
            .frame(maxWidth: 460, minHeight: SynaraHitTarget.minimum, alignment: .leading)
            .synaraAccessibleSurfaceFill(
                SynaraColor.mutedControl.opacity(0.45),
                opaqueFill: SynaraColor.surface
            )
            .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Link preview: \(preview.title), \(preview.source)"))
        .accessibilityHint(Text("Opens the link in your browser"))
        .accessibilityIdentifier("LinkPreviewCard")
    }
}

struct FacebookVideoCard: View {
    let video: FacebookVideo
    var onPlaybackFailed: (() -> Void)? = nil
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            if video.authorName != nil || video.avatarURL != nil {
                HStack(spacing: SynaraSpacing.small) {
                    if let avatarURL = video.avatarURL.flatMap(URL.init(string:)) {
                        RemoteAnimatedImage(url: avatarURL) {
                            Circle().fill(SynaraColor.secondarySurface)
                        }
                        .frame(width: 32, height: 32)
                        .clipShape(Circle())
                        .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        if let authorName = video.authorName {
                            Text(verbatim: authorName)
                                .font(SynaraTypography.emphasis)
                                .foregroundStyle(SynaraColor.primaryText)
                                .lineLimit(1)
                        }
                        Text("Facebook")
                            .font(SynaraTypography.messageMeta)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }

            if video.text.isEmpty == false {
                Text(verbatim: video.text)
                    .font(SynaraTypography.messageBody)
                    .foregroundStyle(SynaraColor.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            FacebookVideoPlayerView(
                src: video.videoSrc,
                poster: video.posterURL,
                onPlaybackFailed: onPlaybackFailed
            )
            .aspectRatio(CGFloat(video.resolvedAspectRatio ?? 16.0 / 9.0), contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: 360)

            if let validatedURL = FacebookVideoEmbed.normalizedURL(video.canonicalURL),
               let source = URL(string: validatedURL)
            {
                Button {
                    openURL(source)
                } label: {
                    Text("View on Facebook")
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.accentText)
                        .frame(minHeight: SynaraHitTarget.minimum, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Opens the video in your browser"))
                .accessibilityIdentifier("FacebookVideoSourceLink")
            }
        }
        .padding(SynaraSpacing.medium)
        .frame(maxWidth: 460, alignment: .leading)
        .synaraCard(fill: SynaraColor.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(
            video.authorName.map { "Video by \($0) on Facebook" } ?? "Video on Facebook"
        ))
        .accessibilityIdentifier("FacebookVideoCard")
    }
}

private struct FacebookVideoPlayerView: View {
    let src: String
    let poster: String?
    var onPlaybackFailed: (() -> Void)? = nil

    var body: some View {
        InlineVideoPlayerView(
            src: src,
            poster: poster,
            playAccessibilityLabel: String(localized: "Play video from Facebook"),
            videoAccessibilityLabel: String(localized: "Video from Facebook"),
            playButtonIdentifier: "FacebookPlayVideo",
            validateURL: { FacebookVideoEmbed.isFbCDN($0) },
            onPlaybackFailed: onPlaybackFailed
        )
    }
}

/// Formats playback timestamps (`M:SS` or `H:MM:SS`) for inline video controls.
enum InlineVideoTimeFormatting {
    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else {
            return "0:00"
        }
        let totalSeconds = Int(seconds.rounded(.down))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let remainder = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainder)
        }
        return String(format: "%d:%02d", minutes, remainder)
    }
}

/// Ensures at most one inline timeline video plays at a time so tapping a new
/// video pauses any previously active one without retaining it.
@MainActor
final class InlineVideoPlaybackCoordinator {
    static let shared = InlineVideoPlaybackCoordinator()

    private weak var activeController: InlineVideoPlayerController?

    init() {}

    var activeControllerID: ObjectIdentifier? {
        activeController.map(ObjectIdentifier.init)
    }

    func activate(_ controller: InlineVideoPlayerController) {
        if let current = activeController, current !== controller {
            current.pauseFromCoordinator()
        }
        activeController = controller
    }

    func deactivate(_ controller: InlineVideoPlayerController) {
        if activeController === controller {
            activeController = nil
        }
    }
}

/// Manages `AVPlayer` lifecycle, KVO/time observers, audio session activation,
/// and failure callbacks for inline timeline videos rendered via `AVPlayerLayer`
/// (avoiding `AVKit.VideoPlayer`, which wraps `AVPlayerViewController` and is
/// unsupported inside `UIHostingConfiguration` collection view cells).
@MainActor
final class InlineVideoPlayerController: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var isMuted = false
    @Published private(set) var didFinish = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var isPresentingFullscreen = false

    private let coordinator: InlineVideoPlaybackCoordinator
    private let configureAudioSession: () -> Void
    private var isScrubbing = false
    private var itemStatusObservation: NSKeyValueObservation?
    private var itemDurationObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var timeObserver: Any?
    private weak var timeObserverOwner: AVPlayer?

    init(
        coordinator: InlineVideoPlaybackCoordinator = .shared,
        configureAudioSession: @escaping () -> Void = InlineVideoPlayerController.defaultConfigureAudioSession
    ) {
        self.coordinator = coordinator
        self.configureAudioSession = configureAudioSession
    }

    deinit {
        itemStatusObservation?.invalidate()
        itemDurationObservation?.invalidate()
        timeControlObservation?.invalidate()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        if let timeObserver, let owner = timeObserverOwner {
            owner.removeTimeObserver(timeObserver)
        }
    }

    static func defaultConfigureAudioSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true, options: [])
        #endif
    }

    func start(url: URL, onFailure: (() -> Void)? = nil) {
        teardown(force: true)

        // No cookies travel with third-party embedded media requests.
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: [HTTPCookie]()])
        let item = AVPlayerItem(asset: asset)
        let nextPlayer = AVPlayer(playerItem: item)
        nextPlayer.isMuted = isMuted
        nextPlayer.actionAtItemEnd = .pause

        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self, weak nextPlayer] observed, _ in
            guard observed.status == .failed else { return }
            Task { @MainActor [weak self, weak nextPlayer] in
                guard let self, let nextPlayer, self.player === nextPlayer else { return }
                self.teardown(force: true)
                onFailure?()
            }
        }

        itemDurationObservation = item.observe(\.duration, options: [.initial, .new]) { [weak self, weak nextPlayer] observed, _ in
            let seconds = observed.duration.seconds
            guard seconds.isFinite, seconds > 0 else { return }
            Task { @MainActor [weak self, weak nextPlayer] in
                guard let self, let nextPlayer, self.player === nextPlayer else { return }
                self.duration = seconds
            }
        }

        timeControlObservation = nextPlayer.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self, weak nextPlayer] observed, _ in
            let status = observed.timeControlStatus
            Task { @MainActor [weak self, weak nextPlayer] in
                guard let self, let nextPlayer, self.player === nextPlayer else { return }
                self.isPlaying = (status == .playing)
                self.isBuffering = (status == .waitingToPlayAtSpecifiedRate)
                if status == .playing {
                    self.didFinish = false
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak nextPlayer] _ in
            Task { @MainActor [weak self, weak nextPlayer] in
                guard let self, let nextPlayer, self.player === nextPlayer else { return }
                self.didFinish = true
                self.isPlaying = false
                self.isBuffering = false
                if self.duration > 0 {
                    self.currentTime = self.duration
                }
            }
        }

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverOwner = nextPlayer
        timeObserver = nextPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak nextPlayer] time in
            let seconds = time.seconds
            guard seconds.isFinite, seconds >= 0 else { return }
            Task { @MainActor [weak self, weak nextPlayer] in
                guard let self, let nextPlayer, self.player === nextPlayer, self.isScrubbing == false else {
                    return
                }
                self.currentTime = seconds
            }
        }

        player = nextPlayer
        if isMuted == false {
            configureAudioSession()
        }
        coordinator.activate(self)
        nextPlayer.play()
    }

    func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if didFinish {
                didFinish = false
                currentTime = 0
                player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            if isMuted == false {
                configureAudioSession()
            }
            coordinator.activate(self)
            player.play()
            isPlaying = true
        }
    }

    func toggleMute() {
        isMuted.toggle()
        player?.isMuted = isMuted
        if isMuted == false, isPlaying {
            configureAudioSession()
        }
    }

    func beginScrubbing() {
        isScrubbing = true
    }

    func scrub(to seconds: Double) {
        let clamped = max(0, duration > 0 ? min(seconds, duration) : seconds)
        currentTime = clamped
    }

    func endScrubbing(at seconds: Double) {
        let clamped = max(0, duration > 0 ? min(seconds, duration) : seconds)
        currentTime = clamped
        if duration > 0, clamped < duration - 0.1 {
            didFinish = false
        }
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isScrubbing = false
            }
        }
        if player == nil {
            isScrubbing = false
        }
    }

    func pauseFromCoordinator() {
        player?.pause()
        isPlaying = false
        isBuffering = false
    }

    func teardown(force: Bool = false) {
        if force == false, isPresentingFullscreen {
            return
        }
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        itemDurationObservation?.invalidate()
        itemDurationObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let timeObserver, let owner = timeObserverOwner {
            owner.removeTimeObserver(timeObserver)
            self.timeObserver = nil
            self.timeObserverOwner = nil
        }
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        coordinator.deactivate(self)
        isPlaying = false
        isBuffering = false
        didFinish = false
        isScrubbing = false
        currentTime = 0
        duration = 0
        isPresentingFullscreen = false
    }
}

/// Holds a weak reference to the live `UIView` hosting `AVPlayerLayer` so
/// fullscreen playback presents from the exact `UIWindow` containing this cell.
private final class PlayerHostViewBox {
    weak var view: UIView?
}

/// `AVPlayerViewController` subclass that notifies when dismissed by any gesture
/// or button so the inline controller can resume lifecycle ownership.
private final class FullscreenPlayerViewController: AVPlayerViewController {
    var onDismiss: (() -> Void)?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            let callback = onDismiss
            onDismiss = nil
            callback?()
        }
    }
}

/// Shared inline video player for timeline rich-link cards (Facebook videos/reels
/// and X videos). Uses `AVPlayerLayer` inside `UIViewRepresentable` so it renders
/// cleanly inside `UIHostingConfiguration` cells, with lightweight playback
/// controls and native fullscreen handoff to `AVPlayerViewController`.
private struct InlineVideoPlayerView: View {
    let src: String
    let poster: String?
    let playAccessibilityLabel: String
    let videoAccessibilityLabel: String
    let playButtonIdentifier: String
    let validateURL: (String) -> Bool
    var onPlaybackFailed: (() -> Void)? = nil

    @StateObject private var controller = InlineVideoPlayerController()
    @State private var showControls = true
    @State private var hideControlsTask: Task<Void, Never>?
    @State private var hostViewBox = PlayerHostViewBox()

    private var controlsVisible: Bool {
        showControls || controller.isPlaying == false || controller.didFinish
    }

    var body: some View {
        ZStack {
            Color.black
            if let player = controller.player {
                InlineVideoPlayerLayerView(player: player, hostViewBox: hostViewBox)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        toggleControlsVisibility()
                    }
                    .accessibilityLabel(Text(verbatim: videoAccessibilityLabel))

                if controller.isBuffering {
                    ProgressView()
                        .tint(.white)
                        .padding(10)
                        .background(Color.black.opacity(0.45), in: Circle())
                        .allowsHitTesting(false)
                }

                if controlsVisible {
                    controlsOverlay(player: player)
                        .transition(.opacity)
                }
            } else {
                Button {
                    startPlayback()
                } label: {
                    ZStack {
                        if let poster, let posterURL = URL(string: poster) {
                            RemoteAnimatedImage(url: posterURL, contentMode: .scaleAspectFill) {
                                Color.black
                            }
                        }
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 44, weight: .regular))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color.white, Color.black.opacity(0.55))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: playAccessibilityLabel))
                .accessibilityAddTraits(.startsMediaSession)
                .accessibilityIdentifier(playButtonIdentifier)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous))
        .onChange(of: src) { _ in
            cancelAutoHide()
            controller.teardown(force: true)
        }
        .onChange(of: controller.isPlaying) { playing in
            if playing {
                scheduleAutoHide()
            } else {
                cancelAutoHide()
                showControls = true
            }
        }
        .onDisappear {
            cancelAutoHide()
            controller.teardown()
        }
    }

    private func controlsOverlay(player: AVPlayer) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                if controller.duration > 0 {
                    Slider(
                        value: Binding(
                            get: { min(controller.currentTime, controller.duration) },
                            set: { controller.scrub(to: $0) }
                        ),
                        in: 0 ... controller.duration,
                        onEditingChanged: { editing in
                            if editing {
                                cancelAutoHide()
                                controller.beginScrubbing()
                            } else {
                                controller.endScrubbing(at: controller.currentTime)
                                if controller.isPlaying {
                                    scheduleAutoHide()
                                }
                            }
                        }
                    )
                    .tint(.white)
                    .accessibilityLabel(Text("Video timeline"))
                }

                HStack(spacing: SynaraSpacing.xSmall) {
                    Button {
                        controller.togglePlayPause()
                        if controller.isPlaying {
                            scheduleAutoHide()
                        }
                    } label: {
                        Image(systemName: playPauseSymbolName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .frame(minWidth: SynaraHitTarget.minimum, minHeight: SynaraHitTarget.minimum)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: playPauseAccessibilityLabel))

                    if controller.duration > 0 {
                        Text(
                            verbatim: "\(InlineVideoTimeFormatting.format(controller.currentTime)) / \(InlineVideoTimeFormatting.format(controller.duration))"
                        )
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.9))
                        .lineLimit(1)
                    }

                    Spacer(minLength: 0)

                    Button {
                        controller.toggleMute()
                        if controller.isPlaying {
                            scheduleAutoHide()
                        }
                    } label: {
                        Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .frame(minWidth: SynaraHitTarget.minimum, minHeight: SynaraHitTarget.minimum)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(controller.isMuted ? "Unmute video" : "Mute video"))

                    Button {
                        presentFullscreen(player: player)
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .frame(minWidth: SynaraHitTarget.minimum, minHeight: SynaraHitTarget.minimum)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Enter full screen"))
                }
            }
            .padding(.horizontal, SynaraSpacing.small)
            .padding(.top, SynaraSpacing.small)
            .padding(.bottom, 6)
            .background(
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.72)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
    }

    private var playPauseSymbolName: String {
        if controller.didFinish {
            return "arrow.counterclockwise"
        }
        return controller.isPlaying ? "pause.fill" : "play.fill"
    }

    private var playPauseAccessibilityLabel: String {
        if controller.didFinish {
            return String(localized: "Replay video")
        }
        return controller.isPlaying
            ? String(localized: "Pause video")
            : String(localized: "Play video")
    }

    private func startPlayback() {
        guard let url = URL(string: src), validateURL(src) else {
            return
        }
        showControls = true
        controller.start(url: url, onFailure: onPlaybackFailed)
        scheduleAutoHide()
    }

    private func toggleControlsVisibility() {
        if showControls {
            cancelAutoHide()
            withAnimation(.easeOut(duration: 0.18)) {
                showControls = false
            }
        } else {
            withAnimation(.easeIn(duration: 0.15)) {
                showControls = true
            }
            if controller.isPlaying {
                scheduleAutoHide()
            }
        }
    }

    private func scheduleAutoHide() {
        cancelAutoHide()
        hideControlsTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard Task.isCancelled == false, controller.isPlaying, controller.didFinish == false else {
                return
            }
            withAnimation(.easeOut(duration: 0.2)) {
                showControls = false
            }
        }
    }

    private func cancelAutoHide() {
        hideControlsTask?.cancel()
        hideControlsTask = nil
    }

    private func presentFullscreen(player: AVPlayer) {
        guard let presenter = Self.topViewController(from: hostViewBox.view) else {
            return
        }
        cancelAutoHide()
        let activeController = controller
        activeController.isPresentingFullscreen = true
        let playerVC = FullscreenPlayerViewController()
        playerVC.player = player
        playerVC.allowsPictureInPicturePlayback = true
        playerVC.onDismiss = { [weak activeController] in
            Task { @MainActor in
                activeController?.isPresentingFullscreen = false
            }
        }
        presenter.present(playerVC, animated: true)
    }

    private static func topViewController(from view: UIView?) -> UIViewController? {
        let root: UIViewController?
        if let windowRoot = view?.window?.rootViewController {
            root = windowRoot
        } else {
            let activeScene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
            root = activeScene?.windows.first(where: \.isKeyWindow)?.rootViewController
                ?? activeScene?.windows.first?.rootViewController
        }
        var current = root
        while let presented = current?.presentedViewController {
            current = presented
        }
        return current
    }
}

/// `UIViewRepresentable` backed directly by `AVPlayerLayer`, safe inside
/// `UIHostingConfiguration` cells where `UIViewControllerRepresentable` is
/// disallowed by UIKit.
private struct InlineVideoPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    let hostViewBox: PlayerHostViewBox

    final class PlayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        hostViewBox.view = view
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
        if hostViewBox.view !== view {
            hostViewBox.view = view
        }
    }
}
