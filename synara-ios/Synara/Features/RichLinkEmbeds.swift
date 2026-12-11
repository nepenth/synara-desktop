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
        .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.card * 1.5, style: .continuous))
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
                    HStack(spacing: 6) {
                        Image(systemName: "link")
                            .font(.system(size: 12, weight: .medium))
                        Text("Show preview · \(host)")
                            .font(SynaraTypography.messageMeta)
                            .lineLimit(1)
                    }
                    .foregroundStyle(SynaraColor.secondaryText)
                    .padding(.horizontal, SynaraSpacing.small)
                    .padding(.vertical, 6)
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
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .accessibilityHidden(preview == nil && shouldFetch)
        .task(id: "\(url.absoluteString)|\(shouldFetch)") {
            preview = nil
            guard shouldFetch else { return }
            let loaded = await LinkPreviewStore.shared.preview(for: url, using: environment.linkPreviews)
            if Task.isCancelled == false {
                preview = loaded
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
    @State private var player: AVPlayer?
    @State private var statusObservation: NSKeyValueObservation?
    @State private var starting = false

    var body: some View {
        ZStack {
            Color.black
            if let player {
                VideoPlayer(player: player)
                    .accessibilityLabel(Text("Video from Facebook"))
            } else {
                Button {
                    start()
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
                .disabled(starting)
                .accessibilityLabel(Text("Play video from Facebook"))
                .accessibilityAddTraits(.startsMediaSession)
                .accessibilityIdentifier("FacebookPlayVideo")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous))
        .onChange(of: src) { _ in
            teardown()
        }
        .onDisappear {
            teardown()
        }
    }

    private func teardown() {
        statusObservation?.invalidate()
        statusObservation = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        starting = false
    }

    private func start() {
        guard starting == false, player == nil else {
            return
        }
        guard let url = URL(string: src), FacebookVideoEmbed.isFbCDN(src) else {
            return
        }
        starting = true
        // No cookies travel with Facebook media requests.
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: [HTTPCookie]()])
        let item = AVPlayerItem(asset: asset)
        let nextPlayer = AVPlayer(playerItem: item)
        statusObservation = item.observe(\.status, options: [.new]) { observed, _ in
            guard observed.status == .failed else { return }
            DispatchQueue.main.async {
                guard self.player === nextPlayer else { return }
                self.teardown()
                self.onPlaybackFailed?()
            }
        }
        player = nextPlayer
        starting = false
        nextPlayer.play()
    }
}

/// A photo, or a video or GIF that plays inline once tapped.
private struct XPostMediaView: View {
    let media: XPostMedia
    let index: Int
    let count: Int
    @State private var player: AVPlayer?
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
                playable(src: src, poster: poster, isGif: false)
            case let .gif(src, poster, _, _):
                playable(src: src, poster: poster, isGif: true)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous))
        .onDisappear {
            player?.pause()
        }
    }

    @ViewBuilder
    private func playable(src: String, poster: String?, isGif: Bool) -> some View {
        if let player {
            if isGif {
                LoopingVideoView(player: player)
                    .accessibilityElement()
                    .accessibilityLabel(Text("GIF from the post"))
                    .accessibilityAddTraits(.startsMediaSession)
            } else {
                VideoPlayer(player: player)
                    .accessibilityLabel(Text("Video from the post"))
            }
        } else {
            Button {
                start(src: src, isGif: isGif)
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
            .accessibilityLabel(Text(isGif ? "Play GIF from the post" : "Play video from the post"))
            .accessibilityAddTraits(.startsMediaSession)
            .accessibilityIdentifier(isGif ? "XPostPlayGif" : "XPostPlayVideo")
        }
    }

    private func start(src: String, isGif: Bool) {
        guard let url = URL(string: src), RemoteContentURL.safeHost(src) == XPostEmbed.videoHost else {
            return
        }
        // No cookies travel with X media requests.
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: [HTTPCookie]()])
        let item = AVPlayerItem(asset: asset)
        if isGif {
            // X's GIFs are short MP4s: they loop silently, as a GIF would.
            let queue = AVQueuePlayer()
            queue.isMuted = true
            looper = AVPlayerLooper(player: queue, templateItem: item)
            player = queue
            queue.play()
        } else {
            let player = AVPlayer(playerItem: item)
            self.player = player
            player.play()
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
