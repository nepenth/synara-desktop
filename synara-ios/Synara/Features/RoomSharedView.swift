import ImageIO
import SwiftUI
import UIKit

/// Loads a room's links and attachments batch by batch. Core reads a bounded
/// stretch of history per call, so the model keeps asking until the range is
/// covered or its batch budget is spent, then waits to be told to keep looking.
@MainActor
final class RoomSharedListModel: ObservableObject {
    enum Phase: Equatable {
        /// Nothing read yet.
        case loading
        /// Some history read; more is being read.
        case lookingFurther
        /// The batch budget is spent and the range is not covered yet.
        case paused
        /// The whole range is read.
        case complete
        case failed(RoomSharedError)
    }

    @Published private(set) var items: [RoomSharedItem] = []
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var scannedTo: Date?
    @Published private(set) var range: RoomSharedRange = .default

    private var service: RoomSharedServicing?
    private var roomID = ""
    private var now: () -> Date = Date.init
    private var nextToken: String?
    private var fromTimestamp: UInt64 = 0
    private var batchesLeft = 0
    private var generation = 0
    private var task: Task<Void, Never>?

    /// Starts the first load. Later calls (the view reappearing) do nothing.
    func start(roomID: String, service: RoomSharedServicing, now: @escaping () -> Date = Date.init) {
        guard self.service == nil else { return }
        self.service = service
        self.roomID = roomID
        self.now = now
        restart()
    }

    func select(_ range: RoomSharedRange) {
        guard range != self.range else { return }
        self.range = range
        restart()
    }

    /// Reads the range again from the newest message and waits for the list
    /// to settle, so pull-to-refresh spins until there is something to show.
    func refresh() async {
        restart()
        await task?.value
    }

    func keepLooking() {
        guard phase == .paused else { return }
        batchesLeft = RoomSharedPresentation.autoBatches
        phase = .lookingFurther
        run()
    }

    /// Carries on from where the failed batch stopped.
    func retry() {
        guard case .failed = phase else { return }
        batchesLeft = max(batchesLeft, 1)
        phase = items.isEmpty && nextToken == nil ? .loading : .lookingFurther
        run()
    }

    func stop() {
        task?.cancel()
    }

    private func restart() {
        guard service != nil else { return }
        generation += 1
        items = []
        scannedTo = nil
        nextToken = nil
        fromTimestamp = range.fromTimestamp(now: now())
        batchesLeft = RoomSharedPresentation.autoBatches
        phase = .loading
        run()
    }

    private func run() {
        task?.cancel()
        guard let service else { return }
        let generation = self.generation
        let roomID = self.roomID
        let fromTimestamp = self.fromTimestamp
        task = Task { [weak self] in
            while true {
                guard let self, self.generation == generation, Task.isCancelled == false else { return }
                let result = await service.loadBatch(
                    roomID: roomID,
                    fromTimestamp: fromTimestamp,
                    nextToken: self.nextToken
                )
                guard self.generation == generation, Task.isCancelled == false else { return }
                switch result {
                case .failure(let error):
                    self.phase = .failed(error)
                    return
                case .success(let batch):
                    self.items = RoomSharedPresentation.merging(self.items, with: batch.items)
                    if let scanned = batch.scannedTo {
                        self.scannedTo = min(self.scannedTo ?? scanned, scanned)
                    }
                    self.nextToken = batch.nextToken
                    self.batchesLeft -= 1
                    if batch.nextToken == nil {
                        self.phase = .complete
                        return
                    }
                    if self.batchesLeft <= 0 {
                        self.phase = .paused
                        return
                    }
                    self.phase = .lookingFurther
                }
            }
        }
    }
}

/// Everything shared in one room: web links and attachments over a chosen
/// period, each with who posted it, when, the text around it and a way back
/// to the message.
struct RoomSharedView: View {
    let roomID: String
    let onOpenMessage: (String) -> Void

    @Environment(\.appEnvironment) private var environment
    @Environment(\.openURL) private var openURL
    @StateObject private var model = RoomSharedListModel()
    @State private var kind: RoomSharedKind = .all
    @State private var query = ""

    var body: some View {
        List {
            Section {
                kindChips
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            switch model.phase {
            case .loading:
                Section {
                    SynaraSkeletonList(rowCount: 6, showsAvatar: false)
                        .listRowSeparator(.hidden)
                }
                .accessibilityIdentifier("RoomSharedLoading")
            case .failed(let error) where model.items.isEmpty:
                Section {
                    statusRow(
                        text: error.errorDescription ?? String(localized: "Try again."),
                        action: (String(localized: "Retry"), { model.retry() })
                    )
                }
            default:
                if shown.isEmpty == false {
                    Section {
                        ForEach(shown) { item in
                            RoomSharedRow(
                                item: item,
                                onOpenMessage: { onOpenMessage(item.eventID) },
                                onOpenLink: open
                            )
                            // Every row's rule starts at the row's edge,
                            // with or without a picture.
                            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                        }
                    }
                }
                Section {
                    statusSection
                }
            }
        }
        .listStyle(.insetGrouped)
        .roomSharedCompactSections()
        .navigationTitle("Links & Files")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("RoomSharedScreen")
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text("Site, file name, text or person")
        )
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                rangeMenu
            }
        }
        .refreshable { await model.refresh() }
        .task {
            model.start(roomID: roomID, service: environment.roomShared)
        }
        .onDisappear { model.stop() }
    }

    private var ofKind: [RoomSharedItem] {
        model.items.filter(kind.includes)
    }

    private var shown: [RoomSharedItem] {
        RoomSharedPresentation.filtering(ofKind, query: query)
    }

    private var isFiltering: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private var kindChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SynaraSpacing.small) {
                ForEach(RoomSharedKind.allCases) { option in
                    let count = model.items.filter(option.includes).count
                    SynaraFilterChip(
                        title: count > 0 ? "\(option.title) \(count)" : option.title,
                        isSelected: kind == option
                    ) {
                        kind = option
                    }
                    .accessibilityIdentifier("RoomSharedKind-\(option.rawValue)")
                }
            }
            .padding(.vertical, SynaraSpacing.xSmall)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show")
    }

    private var rangeMenu: some View {
        Menu {
            Picker(
                "Posted in the last",
                selection: Binding(get: { model.range }, set: { model.select($0) })
            ) {
                ForEach(RoomSharedRange.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
        } label: {
            // The chosen period itself with a pop-up picker chevron so it reads as a selector.
            HStack(spacing: SynaraSpacing.xSmall) {
                Text(model.range.title)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel("Posted in the last \(model.range.title)")
        .accessibilityIdentifier("RoomSharedRangeMenu")
    }

    @ViewBuilder
    private var statusSection: some View {
        let checkedTo = model.scannedTo.map(RoomSharedText.day)
        switch model.phase {
        case .loading:
            EmptyView()
        case .lookingFurther:
            statusRow(
                text: checkedTo.map { String(localized: "Looking further back… checked to \($0).") }
                    ?? String(localized: "Looking further back…"),
                showsProgress: true
            )
        case .paused:
            statusRow(
                text: checkedTo.map { String(localized: "Checked back to \($0).") }
                    ?? String(localized: "There is more history to check."),
                action: (String(localized: "Keep looking"), { model.keepLooking() })
            )
        case .failed(let error):
            statusRow(
                text: error.errorDescription ?? String(localized: "Try again."),
                action: (String(localized: "Retry"), { model.retry() })
            )
        case .complete:
            statusRow(text: completeText)
        }
    }

    private var completeText: String {
        if ofKind.isEmpty {
            return RoomSharedText.nothing(of: kind, in: model.range)
        }
        if shown.isEmpty, isFiltering {
            return String(localized: "Nothing here matches your search.")
        }
        return model.range == .all
            ? String(localized: "That is everything shared in this room.")
            : String(localized: "That is everything from \(RoomSharedText.period(model.range)).")
    }

    private func statusRow(
        text: String,
        showsProgress: Bool = false,
        action: (title: String, run: () -> Void)? = nil
    ) -> some View {
        HStack(spacing: SynaraSpacing.medium) {
            if showsProgress {
                ProgressView()
                    .controlSize(.small)
            }
            Text(text)
                .font(SynaraTypography.supporting)
                .foregroundStyle(SynaraColor.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let action {
                Button(action.title, action: action.run)
                    .font(SynaraTypography.supporting.weight(.semibold))
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("RoomSharedStatusAction")
            }
        }
        .accessibilityIdentifier("RoomSharedStatus")
    }

    private func open(_ link: String) {
        guard RoomSharedPresentation.isWebLink(link), let url = URL(string: link) else { return }
        openURL(url)
    }
}

private extension View {
    /// Keeps the kind chips close to the search field and the rows.
    @ViewBuilder
    func roomSharedCompactSections() -> some View {
        if #available(iOS 17.0, *) {
            listSectionSpacing(.compact)
                .contentMargins(.top, SynaraSpacing.small, for: .scrollContent)
        } else {
            self
        }
    }
}

/// Wording that depends on the chosen period or kind.
enum RoomSharedText {
    /// "the last 30 days", "the last year".
    static func period(_ range: RoomSharedRange) -> String {
        switch range {
        case .week: return String(localized: "the last 7 days")
        case .month: return String(localized: "the last 30 days")
        case .quarter: return String(localized: "the last 3 months")
        case .year: return String(localized: "the last year")
        case .all: return String(localized: "all time")
        }
    }

    static func nothing(of kind: RoomSharedKind, in range: RoomSharedRange) -> String {
        if range == .all {
            switch kind {
            case .all: return String(localized: "No links or files have been shared in this room.")
            case .links: return String(localized: "No links have been shared in this room.")
            case .media: return String(localized: "No photos or videos have been shared in this room.")
            case .files: return String(localized: "No files have been shared in this room.")
            }
        }
        let period = period(range)
        switch kind {
        case .all: return String(localized: "No links or files were shared in \(period).")
        case .links: return String(localized: "No links were shared in \(period).")
        case .media: return String(localized: "No photos or videos were shared in \(period).")
        case .files: return String(localized: "No files were shared in \(period).")
        }
    }

    /// "Mar 4, 2025".
    static func day(_ date: Date) -> String {
        SynaraTimeFormatting.formatters().monthDayYear.format(date)
    }
}

private struct RoomSharedRow: View {
    let item: RoomSharedItem
    let onOpenMessage: () -> Void
    let onOpenLink: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            Button(action: onOpenMessage) {
                HStack(alignment: .top, spacing: SynaraSpacing.medium) {
                    if let attachment = item.attachment {
                        RoomSharedPreview(attachment: attachment)
                    }
                    VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                        HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.small) {
                            Text(item.senderName)
                                .font(SynaraTypography.supporting.weight(.semibold))
                                .foregroundStyle(SynaraColor.primaryText)
                                .lineLimit(1)
                            Text(SynaraTimeFormatting.dateTime(item.timestamp))
                                .font(SynaraTypography.messageMeta)
                                .foregroundStyle(SynaraColor.tertiaryText)
                                .lineLimit(1)
                                .layoutPriority(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(SynaraColor.tertiaryText)
                                .accessibilityHidden(true)
                        }
                        if let attachment = item.attachment {
                            Text(attachment.displayName)
                                .font(SynaraTypography.body)
                                .foregroundStyle(SynaraColor.primaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(RoomSharedPresentation.attachmentMeta(attachment))
                                .font(SynaraTypography.messageMeta)
                                .foregroundStyle(SynaraColor.secondaryText)
                                .lineLimit(1)
                        }
                        if item.context.isEmpty == false {
                            Text(item.context)
                                .font(SynaraTypography.supporting)
                                .foregroundStyle(SynaraColor.secondaryText)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Jumps to the message")
            .accessibilityIdentifier("RoomSharedJump-\(item.eventID)")

            ForEach(item.links, id: \.self) { link in
                Button {
                    onOpenLink(link)
                } label: {
                    RoomSharedLinkLabel(link: link)
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Opens the link")
                .accessibilityIdentifier("RoomSharedLink-\(item.eventID)")
            }
        }
        .padding(.vertical, SynaraSpacing.xSmall)
        .contextMenu {
            Button(action: onOpenMessage) {
                Label("Jump to Message", systemImage: "text.bubble")
            }
            ForEach(item.links, id: \.self) { link in
                Button {
                    UIPasteboard.general.string = link
                } label: {
                    Label(
                        item.links.count == 1
                            ? String(localized: "Copy Link")
                            : String(localized: "Copy \(RoomSharedPresentation.linkParts(link).host) Link"),
                        systemImage: "doc.on.doc"
                    )
                }
            }
        }
    }
}

/// A link shown site first: the site in the accent colour, the rest quieter.
private struct RoomSharedLinkLabel: View {
    let link: String

    var body: some View {
        let parts = RoomSharedPresentation.linkParts(link)
        HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.small) {
            Image(systemName: "link")
                .font(.caption.weight(.semibold))
                .foregroundStyle(SynaraColor.accentText)
                .accessibilityHidden(true)
            (
                Text(parts.host)
                    .fontWeight(.semibold)
                    .foregroundColor(SynaraColor.accentText)
                    + Text(parts.rest)
                    .foregroundColor(SynaraColor.secondaryText)
            )
            .font(SynaraTypography.supporting)
            .lineLimit(2)
            .truncationMode(.middle)
            .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// A small picture of an image or video, or an icon for what the file is.
private struct RoomSharedPreview: View {
    let attachment: RoomSharedAttachment

    @Environment(\.appEnvironment) private var environment
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    static let side: CGFloat = 44

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SynaraRadius.control, style: .continuous)
        ZStack {
            shape.fill(SynaraColor.mutedControl)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: Self.side, height: Self.side)
                if attachment.kind == .video {
                    Image(systemName: "play.fill")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                }
            } else {
                Image(systemName: attachment.systemImage)
                    .font(.system(size: 19))
                    .foregroundStyle(SynaraColor.secondaryText)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .clipShape(shape)
        .accessibilityHidden(true)
        .task(id: attachment.loadablePreviewHandle) {
            await load()
        }
    }

    @MainActor
    private func load() async {
        image = nil
        guard let handle = attachment.loadablePreviewHandle,
              let url = URL(string: "\(SharedCoreTimelineMedia.urlScheme)://\(handle)")
        else {
            return
        }
        let resource = MediaResource(
            id: handle,
            filename: attachment.displayName,
            authenticatedURL: url,
            requiresAuthentication: true
        )
        let pixels = Int(Self.side * max(displayScale, 1))
        guard let data = await environment.mediaLoader.loadThumbnailData(
            for: resource,
            width: UInt64(pixels),
            height: UInt64(pixels)
        ) else {
            return
        }
        let decoded = await Task.detached(priority: .utility) {
            RoomSharedPreviewDecoder.thumbnail(from: data, maxPixels: pixels)
        }.value
        guard Task.isCancelled == false else { return }
        image = decoded
    }
}

enum RoomSharedPreviewDecoder {
    /// Refuses canvases too large to be a sensible chat image.
    static let maxSourcePixels = 64_000_000

    /// A downsampled, orientation-corrected picture no larger than
    /// `maxPixels` on its long side, or nil when the data is not an image.
    static func thumbnail(from data: Data, maxPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0,
              width.multipliedReportingOverflow(by: height).overflow == false,
              width * height <= maxSourcePixels
        else {
            return nil
        }
        // The row crops to a square, so the short side must fill it.
        let aspect = Double(max(width, height)) / Double(min(width, height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((Double(max(1, maxPixels)) * min(aspect, 4)).rounded(.up)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: image)
    }
}
