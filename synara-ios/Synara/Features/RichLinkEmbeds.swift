import AVFoundation
import AVKit
import SwiftUI
import UIKit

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

/// The X card for an x.com or twitter.com status link; nothing while it
/// loads or when X has no post, so the link in the message stands alone.
struct XPostEmbedView: View {
    let url: String
    @State private var post: XPost?

    var body: some View {
        // A zero-size stand-in, so the load task has a view to run on.
        ZStack {
            if let post {
                XPostCard(post: post)
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .accessibilityHidden(post == nil)
        .task(id: url) {
            post = nil
            let loaded = await XPostStore.shared.post(for: url)
            if Task.isCancelled == false {
                post = loaded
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

struct XPostCard: View {
    let post: XPost
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            HStack(spacing: SynaraSpacing.small) {
                RemoteAnimatedImage(url: post.avatarURL.flatMap(URL.init(string:))) {
                    Circle().fill(SynaraColor.secondarySurface)
                }
                .frame(width: 32, height: 32)
                .clipShape(Circle())
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(post.authorName)
                        .font(SynaraTypography.emphasis)
                        .foregroundStyle(SynaraColor.primaryText)
                        .lineLimit(1)
                    Text(verbatim: "@\(post.authorHandle)")
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)

            if post.text.isEmpty == false {
                Text(verbatim: post.text)
                    .font(SynaraTypography.messageBody)
                    .foregroundStyle(SynaraColor.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            let media = post.cardMedia
            if media.count == 1, let item = media.first {
                XPostMediaView(media: item, index: 1, count: 1)
                    .aspectRatio(CGFloat(item.aspectRatio ?? 16.0 / 9.0), contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 360)
            } else if media.count > 1 {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)],
                    spacing: 4
                ) {
                    ForEach(Array(media.enumerated()), id: \.element) { index, item in
                        XPostMediaView(media: item, index: index + 1, count: media.count)
                            .frame(height: 120)
                    }
                }
            }

            if let source = URL(string: post.url) {
                Button {
                    openURL(source)
                } label: {
                    Text("View on X")
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.accentText)
                        .frame(minHeight: SynaraHitTarget.minimum, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Opens the post in your browser"))
                .accessibilityIdentifier("XPostSourceLink")
            }
        }
        .padding(SynaraSpacing.medium)
        .frame(maxWidth: 460, alignment: .leading)
        .synaraCard(fill: SynaraColor.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Post by \(post.authorName) on X"))
        .accessibilityIdentifier("XPostCard")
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

/// A photo, or a video or GIF that plays inline once tapped.
private struct XPostMediaView: View {
    let media: XPostMedia
    let index: Int
    let count: Int
    @State private var gifPlayer: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?

    var body: some View {
        ZStack {
            Color.black
            switch media {
            case let .photo(url, _, _):
                RemoteAnimatedImage(url: URL(string: url), contentMode: .scaleAspectFill) {
                    SynaraColor.secondarySurface
                }
                .accessibilityElement()
                .accessibilityLabel(Text(count > 1 ? "Photo \(index) of \(count)" : "Photo"))
                .accessibilityAddTraits(.isImage)
            case let .video(src, poster, _, _):
                InlineVideoPlayerView(
                    src: src,
                    poster: poster,
                    playAccessibilityLabel: String(localized: "Play video from the post"),
                    videoAccessibilityLabel: String(localized: "Video from the post"),
                    playButtonIdentifier: "XPostPlayVideo",
                    validateURL: { RemoteContentURL.safeHost($0) == XPostEmbed.videoHost }
                )
            case let .gif(src, poster, _, _):
                playableGif(src: src, poster: poster)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous))
        .onChange(of: media) { _ in
            teardownGif()
        }
        .onDisappear {
            teardownGif()
        }
    }

    @ViewBuilder
    private func playableGif(src: String, poster: String?) -> some View {
        if let gifPlayer {
            LoopingVideoView(player: gifPlayer)
                .accessibilityElement()
                .accessibilityLabel(Text("GIF from the post"))
                .accessibilityAddTraits(.startsMediaSession)
        } else {
            Button {
                startGif(src: src)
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
            .accessibilityLabel(Text("Play GIF from the post"))
            .accessibilityAddTraits(.startsMediaSession)
            .accessibilityIdentifier("XPostPlayGif")
        }
    }

    private func startGif(src: String) {
        guard let url = URL(string: src), RemoteContentURL.safeHost(src) == XPostEmbed.videoHost else {
            return
        }
        // No cookies travel with X media requests.
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: [HTTPCookie]()])
        let item = AVPlayerItem(asset: asset)
        // X's GIFs are short MP4s: they loop silently, as a GIF would.
        let queue = AVQueuePlayer()
        queue.isMuted = true
        looper = AVPlayerLooper(player: queue, templateItem: item)
        gifPlayer = queue
        queue.play()
    }

    private func teardownGif() {
        gifPlayer?.pause()
        looper?.disableLooping()
        looper = nil
        gifPlayer?.removeAllItems()
        gifPlayer = nil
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

/// A player layer without controls, for X's looping GIFs.
private struct LoopingVideoView: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
    }
}
