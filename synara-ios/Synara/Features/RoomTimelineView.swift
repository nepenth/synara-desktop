import PhotosUI
import QuickLook
import SwiftUI
import SynaraCore
import UniformTypeIdentifiers
#if canImport(UIKit)
    import UIKit
#endif

enum RoomTimelineFocusPolicy {
    static func initialMode(
        focusedEventID: String?,
        hasUnreadMessages: Bool,
        fullyReadEventID: String?,
        liveItems: [TimelineItem]
    ) -> RoomTimelineMode {
        if let focusedEventID, focusedEventID.isEmpty == false {
            return .focused(eventID: focusedEventID)
        }
        guard liveItems.isEmpty == false else {
            return .live
        }

        let receiptIndex = liveItems.lastIndex { item in
            item.hasCurrentUserReadReceipt && item.serverEventID != nil
        }
        let fullyReadIndex = fullyReadEventID.flatMap { eventID in
            liveItems.lastIndex { item in
                item.serverEventID == eventID
            }
        }

        let selectedIndex: Int?
        switch (receiptIndex, fullyReadIndex) {
        case let (receipt?, fullyRead?):
            selectedIndex = max(receipt, fullyRead)
        case let (receipt?, nil):
            selectedIndex = receipt
        case let (nil, fullyRead?):
            selectedIndex = fullyRead
        case (nil, nil):
            // An m.fully_read event outside this bounded live graph is not a
            // safe navigation target: a newer receipt may exist. Stay live.
            selectedIndex = nil
        }

        guard let selectedIndex,
              let liveTailIndex = liveItems.lastIndex(where: { $0.serverEventID != nil }),
              selectedIndex < liveTailIndex,
              let markerEventID = liveItems[selectedIndex].serverEventID
        else {
            return .live
        }
        return .unread(markerEventID: markerEventID)
    }

    /// Notification routes name an event, but the event-focused SDK timeline is
    /// a small `/context` window with no live growth whose back-pagination can
    /// report the start early (thread focus, no back gap). When the target is
    /// already inside the live window, present the live provider instead so
    /// history and new messages load exactly as they do from the room list.
    /// Returns nil when the event is outside the live window and only the
    /// event-focused provider can reach it.
    static func liveModeForEventRoute(
        focusedEventID: String,
        liveItems: [TimelineItem]
    ) -> RoomTimelineMode? {
        guard liveItems.contains(where: { $0.serverEventID == focusedEventID }) else {
            return nil
        }
        let liveTailEventID = liveItems.last(where: { $0.serverEventID != nil })?.serverEventID
        if liveTailEventID == focusedEventID {
            return .live
        }
        return .focused(eventID: focusedEventID)
    }

    /// How a routed event opens once Core has said where it lives. A thread
    /// reply is never in the room timeline (it hides in-thread events), and an
    /// event-focused open of one is a thread-only window with no back gap, so
    /// it must open the thread with the live room behind it.
    static func eventRouteDecision(
        focusedEventID: String,
        route: TimelineEventRoute,
        liveItems: [TimelineItem]
    ) -> RoomTimelineEventRouteDecision {
        switch route {
        case let .thread(rootEventID) where rootEventID != focusedEventID:
            return .thread(
                rootEventID: rootEventID,
                roomMode: liveModeForEventRoute(focusedEventID: rootEventID, liveItems: liveItems) ?? .live
            )
        case .missing:
            return .unavailable(notice: TimelineEventRouteNotice.missing)
        case .room, .unreachable, .thread:
            // An unreachable `/event` can still be served by the focused
            // provider's `/context`; Core falls back to the live room if not.
            return .room(liveMode: liveModeForEventRoute(focusedEventID: focusedEventID, liveItems: liveItems))
        }
    }
}

enum RoomTimelineEventRouteDecision: Equatable {
    /// Show the event in the room. `liveMode` presents the live provider; nil
    /// means only the event-focused provider can reach it.
    case room(liveMode: RoomTimelineMode?)
    /// Present the live room in `roomMode` and open the thread at the reply.
    case thread(rootEventID: String, roomMode: RoomTimelineMode)
    /// Present the live room and say why the message is not shown.
    case unavailable(notice: String)
}

enum RoomTimelineTitlePolicy {
    /// Notification routes may omit a title and must hydrate from the room list.
    /// An explicit route title (room-list tap, UI test) must not be replaced by a
    /// different cached room-list name.
    static func displayTitle(
        resolved: String?,
        routeTitle: String?,
        roomListName: String?
    ) -> String {
        if let routeTitle, routeTitle.isEmpty == false {
            return resolved ?? routeTitle
        }
        return resolved ?? roomListName ?? String(localized: "Room")
    }

    static func shouldAdoptRoomListName(routeTitle: String?) -> Bool {
        routeTitle == nil || routeTitle?.isEmpty == true
    }
}

enum RoomTimelinePaginationPolicy {
    /// A user scroll near the oldest row pages back. Short content that
    /// cannot scroll pages back on its own while Core still has history.
    static func shouldLoadOlderHistory(
        rowIndex: Int,
        topThreshold: Int,
        hasUserInteractedWithTimeline: Bool,
        hasPositionedInitialTimeline: Bool,
        isJumpingToLatest: Bool,
        isPaginating: Bool,
        hasReachedOldestMessages: Bool,
        isFillingShortContent: Bool = false,
        backwardPagination: TimelineBackwardPagination = .unknown
    ) -> Bool {
        guard rowIndex < topThreshold else {
            return false
        }
        guard hasPositionedInitialTimeline,
              isJumpingToLatest == false,
              isPaginating == false,
              hasReachedOldestMessages == false
        else {
            return false
        }
        if isFillingShortContent {
            return backwardPagination != .exhausted
        }
        return hasUserInteractedWithTimeline
    }

    /// "Reached the start" comes only from a page Core answered with the
    /// start of the room, and clears when Core reports more history again
    /// (it shrinks the room after a gappy sync).
    static func reachedOldestAfterUpdate(
        hasReachedOldestMessages: Bool,
        backwardPagination: TimelineBackwardPagination
    ) -> Bool {
        hasReachedOldestMessages && backwardPagination != .available
    }
}

enum RoomTimelineForwardPaginationPolicy {
    /// An event-focused window pages toward the present when the user reaches
    /// its newest row; the live provider is already there.
    static func shouldLoadNewer(
        providerIsLive: Bool,
        isPinned: Bool,
        hasPendingPlacement: Bool,
        isJumpingToLatest: Bool,
        isLoadingNewer: Bool
    ) -> Bool {
        providerIsLive == false
            && isPinned
            && hasPendingPlacement == false
            && isJumpingToLatest == false
            && isLoadingNewer == false
    }

    /// A focused window that cannot page further holds the live tail. When
    /// the user scrolled down to its bottom, the live provider takes over.
    /// Landing there from a route does not count: the live window may not
    /// hold the routed message.
    static func shouldReturnToLive(outcome: TimelineLoadOutcome, isPinned: Bool, hasUserScrolled: Bool) -> Bool {
        outcome == .empty && isPinned && hasUserScrolled
    }
}

enum RoomTimelinePositionState: Equatable {
    case preparing
    case placingInitial
    case followingLive
    case readingHistory
    case focusedEvent
}

enum RoomTimelineScrollPolicy {
    static func shouldFollowLiveAppend(
        position: RoomTimelinePositionState,
        isBottomVisible: Bool,
        focusedEventID: String?
    ) -> Bool {
        guard focusedEventID == nil else {
            return false
        }
        return isBottomVisible || position == .placingInitial || position == .followingLive
    }

    static func positionDuringUserDrag(
        current: RoomTimelinePositionState,
        translationHeight: CGFloat,
        focusedEventID: String?
    ) -> RoomTimelinePositionState {
        guard focusedEventID == nil, translationHeight > 0 else {
            return current
        }
        return .readingHistory
    }

    static func positionAfterUserDrag(
        isBottomVisible: Bool,
        focusedEventID: String?
    ) -> RoomTimelinePositionState {
        guard focusedEventID == nil else {
            return .focusedEvent
        }
        return isBottomVisible ? .followingLive : .readingHistory
    }
}

enum RoomTimelineSnapshotPolicy {
    static func shouldPreserveCurrentSnapshot(currentItemCount: Int, incomingItemCount: Int) -> Bool {
        currentItemCount > 0 && incomingItemCount == 0
    }
}

enum RoomTimelineFailurePresentationPolicy {
    static func retryMessage(
        for failure: TimelineLoadFailure,
        preservedItemCount: Int
    ) -> String? {
        preservedItemCount > 0 ? failure.userMessage : nil
    }
}

/// When the in-room "messages unavailable" row may show above the composer.
///
/// The row is part of the layout, so each time it appears or goes the
/// timeline resizes and the text being read jumps. Offline, the stream
/// alternates between the cached snapshot (a success) and a failed reload,
/// which used to flash the row in and out. So:
/// - a failure the connection explains stays out while the connection
///   chrome is not live: the top bar already says the connection is lost;
/// - any failure must last `appearanceHold` before the row shows. That is
///   longer than the connection chrome's own lost hold, so a failure caused
///   by a connection drop is suppressed before the row would ever appear.
enum RoomTimelineAvailabilityBannerPolicy {
    static let appearanceHold: TimeInterval = ConnectionStatusCopy.lostHold + 1

    /// The failure the row should show, before the appearance hold.
    static func candidate(
        failure: TimelineLoadFailure?,
        connection: MatrixSyncStatus?
    ) -> TimelineLoadFailure? {
        guard let failure else {
            return nil
        }
        if isConnectionCaused(failure.kind), isConnectionLive(connection) == false {
            return nil
        }
        return failure
    }

    static func isConnectionCaused(_ kind: TimelineLoadFailure.Kind) -> Bool {
        switch kind {
        case .temporarilyUnavailable, .viewUnavailable, .waitingToReconnect:
            return true
        case .sessionUnavailable, .roomUnavailable:
            return false
        }
    }

    private static func isConnectionLive(_ status: MatrixSyncStatus?) -> Bool {
        switch status {
        case .connected, .syncing:
            return true
        case .starting, .reconnecting, .disconnected, .restoreFailed, .failed, .stopped, nil:
            return false
        }
    }
}

/// Where the "Unread messages" divider goes: above the first message after
/// the read marker that someone else sent. The user's own messages are read
/// by definition, so the divider never sits above one of them.
enum RoomTimelineUnreadDividerPolicy {
    static func dividerEventID(
        markerEventID: String?,
        items: [TimelineItem],
        currentUserID: String
    ) -> String? {
        guard let markerEventID, markerEventID.isEmpty == false,
              let markerIndex = items.firstIndex(where: {
                  $0.eventID == markerEventID || $0.id == markerEventID
              })
        else {
            return nil
        }
        return items[(markerIndex + 1)...].first { item in
            item.senderID != currentUserID
                && item.isLocalPending == false
                && item.localEcho == nil
        }?.eventID
    }
}

/// A room screen that comes back on screen (back from a pushed thread, a tab
/// switch, Settings and back) keeps its loaded window, position and stream;
/// only a different room or routed event, or a load that never finished,
/// starts over.
enum RoomTimelineReappearPolicy {
    static func canResume(
        loadedTaskID: String?,
        taskID: String,
        isStreamActive: Bool,
        hasPresentedTimeline: Bool
    ) -> Bool {
        loadedTaskID == taskID && isStreamActive && hasPresentedTimeline
    }
}

/// A timeline that failed to load tries again by itself once the likely
/// cause is gone: the connection is live again, or the room has appeared in
/// the room list (a cold notification open before the room synced).
enum RoomTimelineAutoRetryPolicy {
    static func shouldRetry(
        afterConnection previous: MatrixSyncStatus?,
        current: MatrixSyncStatus,
        hasFailedLoad: Bool
    ) -> Bool {
        guard hasFailedLoad, let previous else {
            return false
        }
        return OutgoingSendPolicy.becameSendReady(previous: previous, current: current)
    }

    static func shouldRetry(
        afterRoomListed wasListed: Bool,
        isListed: Bool,
        hasFailedLoad: Bool
    ) -> Bool {
        hasFailedLoad && isListed && wasListed == false
    }
}

enum RoomTimelineReadAcknowledgementPolicy {
    static func shouldSchedule(
        isApplicationActive: Bool,
        allowsReadReceipts: Bool,
        isLive: Bool,
        isConfirmedPinned: Bool,
        isJumpingToLatest: Bool,
        isUserInteracting: Bool,
        eventID: String,
        lastMarkedEventID: String?
    ) -> Bool {
        isApplicationActive
            && allowsReadReceipts
            && isLive
            && isConfirmedPinned
            && isJumpingToLatest == false
            && isUserInteracting == false
            && eventID != lastMarkedEventID
    }
}

/// A debounce replacement must replace the displayed anchor and receipt
/// target together. The task that drains this queue retains that exact pair
/// across the asynchronous write, even when another observation arrives.
struct RoomTimelineReadObservation: Equatable {
    let visibleEventID: String
    let receiptEventID: String
}

struct RoomTimelineReadMarkerQueue {
    private(set) var pending: RoomTimelineReadObservation?
    private(set) var firstQueuedAt: Date?

    mutating func enqueue(_ observation: RoomTimelineReadObservation, now: Date) {
        pending = observation
        if firstQueuedAt == nil { firstQueuedAt = now }
    }

    mutating func dequeue() -> RoomTimelineReadObservation? {
        defer { clear() }
        return pending
    }

    mutating func clear() {
        pending = nil
        firstQueuedAt = nil
    }
}

enum RoomTimelineReadMarkerQueuePolicy {
    static func delayNanoseconds(
        firstQueuedAt: Date,
        now: Date,
        debounceNanoseconds: UInt64,
        maximumLatencyNanoseconds: UInt64
    ) -> UInt64 {
        let elapsed = max(0, now.timeIntervalSince(firstQueuedAt))
        let elapsedNanoseconds = UInt64(elapsed * 1_000_000_000)
        let remainingMaximum = maximumLatencyNanoseconds > elapsedNanoseconds
            ? maximumLatencyNanoseconds - elapsedNanoseconds
            : 0
        return min(debounceNanoseconds, remainingMaximum)
    }
}

enum RoomTimelineReadMarkerTaskPolicy {
    static func ownsInstalledTask(installedGeneration: UInt64, currentGeneration: UInt64) -> Bool {
        installedGeneration == currentGeneration
    }
}

enum RoomTimelineOwnAvatarPolicy {
    static func mayInstall(
        profileUserID: String?,
        expectedUserID: String,
        expectedTimelineTaskID: String,
        currentTimelineTaskID: String,
        isCancelled: Bool
    ) -> Bool {
        isCancelled == false
            && profileUserID == expectedUserID
            && expectedTimelineTaskID == currentTimelineTaskID
    }
}

enum RoomTimelineJumpLatestPolicy {
    static func shouldShow(isLive: Bool, isConfirmedPinned: Bool, hasItems: Bool, requested: Bool) -> Bool {
        // Geometry and provider identity are authoritative even if an earlier
        // command cleared the presentation request before layout settled.
        hasItems && (isLive == false || isConfirmedPinned == false)
    }

    /// Pin the current live rows only when this session is already on the live
    /// tail. Unread restore reuses the live provider while sitting on last-read;
    /// a brief inverted-table pin must not count as live-follow.
    static func shouldPinCurrentLiveWindow(
        providerIsLive: Bool,
        isLiveMode: Bool,
        isFollowingLive: Bool,
        isConfirmedPinned: Bool
    ) -> Bool {
        providerIsLive && (isConfirmedPinned || (isFollowingLive && isLiveMode))
    }

    /// A confirmed pin on the live provider follows the live tail. An unread
    /// or focused placement pins briefly before it scrolls to its row, so
    /// those positions adopt the pin only once their placement completed and
    /// no drag is in progress: the placed rows fit on screen at the live edge.
    static func shouldAdoptLiveFollowOnPin(
        position: RoomTimelinePositionState,
        hasPendingPlacement: Bool,
        isUserDragging: Bool
    ) -> Bool {
        switch position {
        case .readingHistory, .focusedEvent:
            return hasPendingPlacement == false && isUserDragging == false
        case .preparing, .placingInitial, .followingLive:
            return true
        }
    }
}

enum RoomTimelineJumpLastReadPolicy {
    /// Decide, once at open, whether a last-read frontier becomes an action.
    /// The room must have had unread activity at that moment and the marker must
    /// not already be in the initially loaded rows. Evaluating unread state
    /// continuously would be wrong: the timeline auto-advances `m.fully_read`
    /// about a second after the tail is visible, which would hide the action
    /// before the user has seen the messages between last-read and the tail.
    static func pendingMarker(
        fullyReadEventID: String?,
        initialEventIDs: [String],
        hasUnreadMessages: Bool
    ) -> String? {
        guard hasUnreadMessages, let marker = fullyReadEventID, marker.isEmpty == false else {
            return nil
        }
        return initialEventIDs.contains(marker) ? nil : marker
    }

    /// The pending marker is the single owner of visibility, mirroring the
    /// desktop presenter: it is cleared on successful placement, on an explicit
    /// Jump to Latest, or when the room changes. Rows loading later off-screen
    /// do not count as "already there".
    static func shouldShow(pendingMarkerEventID: String?, isMarkerVisible: Bool = false) -> Bool {
        guard let marker = pendingMarkerEventID, marker.isEmpty == false else {
            return false
        }
        // The marker row or the unread divider on screen is the answer already.
        return isMarkerVisible == false
    }

    enum Route: Equatable {
        /// The marker is in the live window: scroll there, stay live.
        case scrollLiveWindow
        /// Open an event-focused window beside the live provider.
        case openFocusedWindow
    }

    static func route(
        markerEventID: String,
        providerIsLive: Bool,
        loadedServerEventIDs: [String]
    ) -> Route {
        providerIsLive && loadedServerEventIDs.contains(markerEventID) ? .scrollLiveWindow : .openFocusedWindow
    }
}

enum RoomTimelineLatestCommandCompletionPolicy {
    static func shouldShowRecovery(success: Bool) -> Bool {
        success == false
    }
}

enum RoomTypingPresentation {
    static func displayName(for userID: String) -> String {
        let localPart = userID.split(separator: ":", maxSplits: 1).first.map(String.init) ?? userID
        let withoutSigil = localPart.hasPrefix("@") ? String(localPart.dropFirst()) : localPart
        return withoutSigil.isEmpty ? userID : withoutSigil
    }

    static func text(for userIDs: [String]) -> String? {
        let names = Array(Set(userIDs.map(displayName))).sorted()
        switch names.count {
        case 0:
            return nil
        case 1:
            return String(localized: "\(names[0]) is typing...")
        case 2:
            return String(localized: "\(names[0]) and \(names[1]) are typing...")
        default:
            return String(localized: "\(names[0]), \(names[1]), and \(names.count - 2) more are typing...")
        }
    }

    /// Display names where the room knows them, else the localpart; the
    /// animated dots stand in for the ellipsis.
    static func text(for userIDs: [String], displayNames: [String: String]) -> String? {
        let names = Array(Set(userIDs.map { userID in
            displayNames[userID].flatMap { $0.isEmpty ? nil : $0 } ?? displayName(for: userID)
        })).sorted()
        switch names.count {
        case 0:
            return nil
        case 1:
            return String(localized: "\(names[0]) is typing")
        case 2:
            return String(localized: "\(names[0]) and \(names[1]) are typing")
        default:
            return String(localized: "\(names[0]), \(names[1]), and \(names.count - 2) more are typing")
        }
    }
}

struct RoomTimelineView: View {
    private enum TimelineScrollTarget {
        case bottom
        case event(String, anchor: UnitPoint)
    }

    private static let olderPaginationTopThreshold = 3
    private static let olderPaginationDebounceInterval: TimeInterval = 0.5
    private static let markFullyReadDelayNanoseconds: UInt64 = 1_000_000_000
    private static let markFullyReadMaximumLatencyNanoseconds: UInt64 = 2_000_000_000
    private static let timelineBottomLayoutDelayNanoseconds: UInt64 = 16_000_000
    private static let timelineBottomAnchorID = "timeline-bottom-anchor"

    let roomID: String
    let roomTitle: String?
    let focusedEventID: String?
    @Environment(\.appEnvironment) private var environment
    @Environment(\.synaraThemeBaseHex) private var themeBaseHex
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var isReadSceneActive = false
    @State private var resolvedRoomTitle: String?
    @State private var state: TimelineViewState = .idle
    @State private var draft: String = ""
    /// Mirrors `draft` to this account's other Synara devices.
    @StateObject private var draftSync = ComposerDraftSync(service: NoDraftSync())
    /// People picked from the composer's @ suggestions for this draft.
    @State private var composerMentions: [ComposerMention] = []
    @State private var sentDraft: ComposerSentDraft?
    @State private var sentDraftSerial: UInt64 = 0
    @StateObject private var quickReactions = TimelineQuickReactionStore()
    @State private var replyTarget: ComposerRelationTarget?
    @State private var editSession: ComposerEditSession?
    @State private var sendError: String?
    @ObservedObject private var liveVoice = LiveVoiceService.shared
    @State private var liveVoiceAutoSpeakSeenIDs: Set<String> = []
    @State private var liveVoiceAutoSpeakSeeded = false
    @State private var liveVoiceAutoSpeakBaseline: Date?
    @State private var liveVoiceConfiguredAgentIDs: [String] = []
    @State private var timelineAvailability = RoomTimelineAvailabilityState()
    /// The availability failure on screen, after `RoomTimelineAvailabilityBannerPolicy`.
    @State private var displayedAvailabilityFailure: TimelineLoadFailure?
    @State private var hasAnchoredEvent = false
    @State private var uploadState: MediaUploadState = .idle
    @State private var viewerResource: MediaResource?
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var attachmentDrafts: [ComposerAttachmentDraft] = []
    @State private var attachmentSendTransaction: ComposerAttachmentSendTransaction?
    @State private var isSendingMessage = false
    @State private var agentActionMessage: String?
    @State private var roomNotesActionMessage: String?
    @State private var timelineActionMessage: String?
    /// "Saved to Later", shown briefly over the timeline.
    @State private var laterNotice: String?
    @State private var reportTarget: TimelineItem?
    @State private var redactConfirmation = TimelineRedactConfirmation<TimelineItem>()
    @State private var reportReason = ""
    @State private var forwardTarget: TimelineItem?
    @State private var reactionsTarget: TimelineReactionsSheetTarget?
    @State private var threadDisplay: ThreadDisplayMode = ThreadDisplayMode.defaultMode
    @State private var roomJoinRule: String? = nil
    @State private var expandedThreadRoots: Set<String> = []
    @State private var threadSheet: ThreadSheetTarget?
    @State private var eventRouteNotice: String?
    @State private var handledEventRouteID: String?
    @State private var inFlightTimelineActionKeys: Set<String> = []
    @State private var cryptoStatus: RoomCryptoStatus = .unknown
    @State private var cryptoActionMessage: String?
    @State private var isCryptoBannerDismissed = false
    @State private var isRoomDetailsPresented = false
    @State private var mentionProfile: MentionProfileTarget?
    @State private var shouldReturnToListAfterDetailsDismiss = false
    @State private var isTimelineSearchPresented = false
    @State private var timelineSearchQuery = ""
    @State private var lastRenderedTimelineCount = 0
    @State private var showJumpToLatest = false
    @State private var hasPositionedInitialTimeline = false
    /// The row the "Unread messages" divider sits above. Fixed when the room
    /// opens and kept until the user leaves it, even after the read receipt
    /// is sent; never one of the user's own messages. Presentation only: it
    /// must never drive post-load scroll restore (v1.2.28 open-at-live-end
    /// policy).
    @State private var unreadDividerEventID: String?
    @State private var pendingLastReadEventID: String?
    @State private var isLastReadMarkerVisible = false
    /// The marker of a Jump to Last Read in progress. Its placement failing
    /// says so and returns to the latest messages instead of offering it again.
    @State private var lastReadJumpEventID: String?
    @State private var isLoadingNewerTimeline = false
    @State private var lastNewerPaginationAt = Date.distantPast
    @State private var sendLatestRequest = 0
    @State private var sendFollowLatestTask: Task<Void, Never>?
    @State private var hasReachedOldestMessages = false
    /// The topic for the room-start block, loaded once the start is reached.
    @State private var roomStartTopic: String?
    @State private var lastOlderPaginationAt = Date.distantPast
    @State private var olderPaginationCompletions: UInt64 = 0
    @State private var paginationScrollAnchorID: String?
    @State private var isJumpingToLatest = false
    @State private var isComposerFocused = false
    @State private var isTimelineBottomVisible = false
    @State private var timelineBottomAnchorGeneration: UInt64 = 0
    @State private var lastMarkedFullyReadEventID: String?
    @State private var markFullyReadTask: Task<Void, Never>?
    @State private var markFullyReadTaskGeneration: UInt64 = 0
    @State private var readMarkerQueue = RoomTimelineReadMarkerQueue()
    @State private var timelineUpdatesTask: Task<Void, Never>?
    /// The tab whose navigation holds this screen. While it still holds the
    /// room, a disappear means covered (a pushed thread, another tab), not
    /// left, and the stream keeps running.
    @State private var hostTab: AppTab?
    /// The room (and routed event) whose timeline finished loading. A
    /// re-appear of the same route resumes it instead of reloading.
    @State private var loadedTimelineTaskID: String?
    @State private var isTimelineStreamActive = false
    @State private var observedSyncStatus: MatrixSyncStatus?
    @State private var isRoomListed = false
    @State private var cryptoUpdatesTask: Task<Void, Never>?
    @State private var timelineSession: RoomTimelineSession?
    @State private var activeTimelineMode: RoomTimelineMode = .live
    @State private var timelineProviderIsLive = false
    @State private var typingUpdatesTask: Task<Void, Never>?
    @State private var typingUserIDs: [String] = []
    @State private var timelineScrollTask: Task<Void, Never>?
    @State private var sendAnimationItemIDs: Set<String> = []
    @State private var hasUserInteractedWithTimeline = false
    @State private var isUserDraggingTimeline = false
    @State private var timelinePosition: RoomTimelinePositionState = .preparing
    @State private var timelineTraceID = String(UUID().uuidString.prefix(8))
    @State private var timelineTraceStartedAt = Date()
    @State private var stableViewportCommand: StableTimelineViewportCommand?
    @State private var stableViewportCommandID: UInt64 = 0
    @State private var ownAvatarURL: URL?
    private let timelineLogger = AppLogger()
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.synaraCanvasLayout) private var canvasLayout

    init(roomID: String, roomTitle: String?, focusedEventID: String? = nil) {
        self.roomID = roomID
        self.roomTitle = roomTitle
        self.focusedEventID = focusedEventID
    }

    private var availabilityBannerCandidate: TimelineLoadFailure? {
        RoomTimelineAvailabilityBannerPolicy.candidate(
            failure: timelineAvailability.failure,
            connection: observedSyncStatus
        )
    }

    private var displayRoomTitle: String {
        RoomTimelineTitlePolicy.displayTitle(
            resolved: resolvedRoomTitle,
            routeTitle: roomTitle,
            roomListName: environment.roomList.roomDisplayName(roomID: roomID)
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            TimelineHeader(
                title: displayRoomTitle,
                subtitle: timelineSubtitle,
                glyph: SynaraRoomGlyph.glyph(for: roomSummary),
                avatarURL: roomSummary?.avatarURL,
                cryptoLabel: cryptoStatus.observing(loadedTimelineItems).roomHeaderLabel,
                cryptoSystemImage: cryptoStatus.observing(loadedTimelineItems).roomHeaderSystemImage,
                showsBackButton: canvasLayout.showsConversationBackButton,
                liveVoiceRoomID: roomID,
                onLiveVoiceDelegate: makeLiveVoiceDelegateHandler(),
                onSearch: { isTimelineSearchPresented = true },
                onDetails: { isRoomDetailsPresented = true },
                onBack: {
                    dismissKeyboard()
                    dismiss()
                }
            )
            ConnectionStatusChrome()
            timelineContent
                .synaraTransientNotice($laterNotice, systemImage: "bookmark.fill")
            if let eventRouteNotice {
                TimelineEventRouteNoticeBanner(message: eventRouteNotice) {
                    self.eventRouteNotice = nil
                }
            }
            if let failure = displayedAvailabilityFailure {
                TimelineAvailabilityBanner(failure: failure) {
                    Task { await loadTimeline() }
                }
            }
            if let typingText = RoomTypingPresentation.text(
                for: typingUserIDs,
                displayNames: TimelineReactorDirectory(items: loadedTimelineItems).displayNames
            ) {
                RoomTypingIndicator(text: typingText)
            }
            RoomIdentityWarningBanner(roomID: roomID, crypto: environment.crypto)
            if let prompt = draftSync.prompt {
                SyncedDraftBanner(
                    truncated: prompt.truncated,
                    onUse: {
                        if let remote = draftSync.takeRemote() {
                            // Its mentions arrive as Markdown links; none of ours apply.
                            composerMentions = []
                            draft = remote.markdown
                        }
                    },
                    onKeep: {
                        draftSync.keepLocal(syncedDraftMarkdown(draft), replyToEventID: replyTarget?.eventID)
                    }
                )
            }
            LiveVoiceBarView(
                roomID: roomID,
                onDelegateTask: makeLiveVoiceDelegateHandler()
            )
            ComposerView(
                roomID: roomID,
                text: $draft,
                placeholder: composerPlaceholder,
                replyTarget: replyTarget,
                editTarget: editSession?.editTarget,
                uploadState: uploadState,
                sendError: sendError,
                onCancelRelation: clearComposerRelation,
                onSend: sendMessage,
                onMockMediaUpload: draftMockMedia,
                onFileURL: draftPickedFile,
                onCameraImage: draftCameraImage,
                onUploadFailed: { message in
                    uploadState = .failed(message)
                },
                selectedPhotos: $selectedPhotos,
                attachmentDrafts: $attachmentDrafts,
                isSending: isSendingMessage,
                onPasteImages: draftPastedImages,
                isFocusedExternally: $isComposerFocused,
                sentDraft: sentDraft,
                onSendGif: sendGif,
                mentions: $composerMentions,
                currentUserID: currentUserID,
                onSendCommandMessage: sendCommandMessage,
                onSendCommandPoll: sendCommandPoll,
                isDirectRoom: roomSummary?.kind == .directMessage,
                onSendVoiceClip: sendVoiceClip
            )
            .padding(.bottom, canvasLayout == .stacked && !isComposerFocused ? SynaraSpacing.large : 0)
        }
        .background {
            (isAgentRoom ? SynaraChrome.agentReview : SynaraChrome.chat).ignoresSafeArea()
        }
        .ignoresSafeArea(.container, edges: canvasLayout == .stacked ? .bottom : [])
        .navigationTitle(displayRoomTitle)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(canvasLayout.hidesTabBarInConversation ? .hidden : .automatic, for: .tabBar)
        // Only the agent conversation reads dark; the window, tab bar and
        // the rest of the app keep following the system appearance.
        .environment(\.colorScheme, conversationColorScheme)
        .sheet(item: $viewerResource) { resource in
            MediaViewer(resource: resource)
        }
        .onChange(of: liveVoice.state) { _ in
            syncLiveVoiceAutoSpeakState()
        }
        .onChange(of: loadedTimelineItems.count) { _ in
            processLiveVoiceAutoSpeakItems()
        }
        .onChange(of: replyTarget?.threadRootEventID) { nextRoot in
            liveVoice.setActiveThreadRoot(nextRoot, for: roomID)
        }
        .synaraMentionProfiles($mentionProfile, roomID: roomID, ownUserID: currentUserID)
        .sheet(isPresented: $isRoomDetailsPresented) {
            RoomDetailsView(
                roomID: roomID,
                fallbackTitle: displayRoomTitle,
                onLeaveRoom: {
                    shouldReturnToListAfterDetailsDismiss = true
                    isRoomDetailsPresented = false
                },
                onOpenMessage: { eventID in
                    isRoomDetailsPresented = false
                    Task { @MainActor in
                        await Task.yield()
                        environment.router.route(to: .room(id: roomID, eventID: eventID, title: displayRoomTitle))
                    }
                }
            )
        }
        .sheet(isPresented: $isTimelineSearchPresented) {
            TimelineSearchSheet(
                query: $timelineSearchQuery,
                items: loadedTimelineItems,
                onDismiss: {
                    timelineSearchQuery = ""
                    isTimelineSearchPresented = false
                },
                onOpenMessage: { eventID in
                    timelineSearchQuery = ""
                    isTimelineSearchPresented = false
                    Task { @MainActor in
                        await Task.yield()
                        focusMessage(eventID: eventID)
                    }
                }
            )
        }
        .sheet(item: $reactionsTarget) { target in
            let items = loadedTimelineItems
            TimelineReactionsSheet(
                // The live row, so reactions arriving while it is open show.
                item: items.first { $0.eventID == target.item.eventID } ?? target.item,
                initialKey: target.initialKey,
                currentUserID: currentUserID,
                roomID: roomID,
                directory: TimelineReactorDirectory(items: items),
                onDismiss: { reactionsTarget = nil }
            )
            .environment(\.appEnvironment, environment)
        }
        .sheet(item: $forwardTarget) { item in
            TimelineForwardSheet(
                sourceRoomID: roomID,
                sourceEncryption: cryptoStatus.encryption,
                sourceTransport: item.forwardTransport,
                roomList: environment.roomList,
                onForward: { targetRoomID, asQuote, confirmedEncryptionDowngrade in
                    await performForwardAction(
                        targetRoomID: targetRoomID,
                        asQuote: asQuote,
                        confirmedEncryptionDowngrade: confirmedEncryptionDowngrade,
                        to: item,
                    )
                }
            )
        }
        .timelineRedactConfirmation($redactConfirmation) { item in
            applyAction(.redact, to: item)
        }
        .alert("Report Message", isPresented: Binding(
            get: { reportTarget != nil },
            set: {
                if !$0 {
                    reportTarget = nil
                    reportReason = ""
                }
            }
        )) {
            TextField("Reason (optional)", text: Binding(
                get: { reportReason },
                set: { reportReason = String($0.prefix(512)) }
            ))
            Button("Cancel", role: .cancel) {
                reportTarget = nil
                reportReason = ""
            }
            Button("Report", role: .destructive) {
                guard let item = reportTarget else { return }
                let trimmedReason = reportReason.trimmingCharacters(in: .whitespacesAndNewlines)
                reportTarget = nil
                reportReason = ""
                applyAction(
                    .report(reason: trimmedReason.isEmpty ? nil : trimmedReason),
                    to: item,
                    successMessage: String(localized: "Message reported.")
                )
            }
        } message: {
            Text("The report is sent to your homeserver administrators.")
        }
        .alert("Message Action", isPresented: Binding(
            get: { timelineActionMessage != nil },
            set: { if !$0 { timelineActionMessage = nil } }
        )) {
            Button("Dismiss", role: .cancel) { timelineActionMessage = nil }
        } message: {
            Text(timelineActionMessage ?? "")
        }
        .alert("Agent Action", isPresented: Binding(
            get: { agentActionMessage != nil },
            set: { if !$0 { agentActionMessage = nil } }
        )) {
            Button("Dismiss", role: .cancel) {
                agentActionMessage = nil
            }
        } message: {
            Text(agentActionMessage ?? "")
        }
        .alert("Encryption", isPresented: Binding(
            get: { cryptoActionMessage != nil },
            set: { if !$0 { cryptoActionMessage = nil } }
        )) {
            Button("Dismiss", role: .cancel) {
                cryptoActionMessage = nil
            }
        } message: {
            Text(cryptoActionMessage ?? "")
        }
        .alert("Personal Notes", isPresented: Binding(
            get: { roomNotesActionMessage != nil },
            set: { if !$0 { roomNotesActionMessage = nil } }
        )) {
            Button("Dismiss", role: .cancel) { roomNotesActionMessage = nil }
        } message: {
            Text(roomNotesActionMessage ?? "")
        }
        .task {
            let matrix = environment.matrix
            await quickReactions.refresh { await matrix.recentEmoji() }
        }
        .task(id: "room-title-\(currentUserID)-\(roomID)") {
            // Notification routes carry stable room/event IDs, not room metadata.
            // Hydrate presentation from the room-list owner only when the route
            // omitted a title. An explicit title must keep the current viewport
            // identity; changing it must not replace the focused timeline.
            guard RoomTimelineTitlePolicy.shouldAdoptRoomListName(routeTitle: roomTitle) else {
                return
            }
            resolvedRoomTitle = environment.roomList.roomDisplayName(roomID: roomID)
            for await update in environment.roomList.roomUpdates() {
                guard !Task.isCancelled else { return }
                if case let .loaded(rooms) = update,
                   let name = rooms.first(where: { $0.id == roomID })?.name,
                   name != resolvedRoomTitle {
                    resolvedRoomTitle = name
                }
            }
        }
        .task(id: timelineTaskID) {
            if RoomTimelineReappearPolicy.canResume(
                loadedTaskID: loadedTimelineTaskID,
                taskID: timelineTaskID,
                isStreamActive: isTimelineStreamActive,
                hasPresentedTimeline: hasPresentedTimeline
            ) {
                resumeTimelineAfterReappear()
                return
            }
            resetTimelineState()
            let expectedTimelineTaskID = timelineTaskID
            let expectedUserID = currentUserID
            // Cold notification routes can construct this screen before the
            // root shell has restored/attached Core. Share the existing startup
            // gate instead of opening a timeline against an unprepared owner.
            if case let .signedIn(session) = environment.session.currentState {
                guard await environment.sessionReadiness.waitUntilPrepared(for: session) else { return }
            }
            guard !Task.isCancelled,
                  expectedTimelineTaskID == timelineTaskID,
                  expectedUserID == currentUserID else { return }
            let roomOpenSignpostID = PerformanceTrace.begin("RoomOpen")
            defer {
                PerformanceTrace.end("RoomOpen", id: roomOpenSignpostID)
            }
            async let initialCryptoStatus = loadCryptoStatus()
            async let ownAvatarLoad: Void = loadOwnAvatarURL(
                expectedTimelineTaskID: expectedTimelineTaskID,
                expectedUserID: expectedUserID
            )
            startTypingUpdates()
            startVerificationAutoRetry()
            await loadTimeline()
            applyOutgoingQueueToTimeline()
            _ = await initialCryptoStatus
            await ownAvatarLoad
            roomJoinRule = await environment.roomManagement.roomDetails(roomID: roomID)?.joinRule
            let openedStatus = await loadCryptoStatus()
            guard !Task.isCancelled, expectedTimelineTaskID == timelineTaskID else { return }
            // A verified session without undecryptable rows has nothing to
            // retry, so the room does not keep the session subscription.
            if !RoomCryptoObservationPolicy.needsSessionUpdates(openedStatus.observing(loadedTimelineItems)) {
                cryptoUpdatesTask?.cancel()
                cryptoUpdatesTask = nil
            }
        }
        .onAppear {
            isReadSceneActive = scenePhase == .active
            if hostTab == nil {
                hostTab = environment.router.selectedTab
            }
            threadDisplay = ThreadDisplayMode.resolve(
                environment.settings.string(for: ThreadDisplayMode.settingsKey)
            )
        }
        .sheet(item: $threadSheet) { target in
            ThreadTimelineView(
                roomID: roomID,
                rootEventID: target.rootEventID,
                roomTitle: displayRoomTitle,
                rootTitle: target.rootTitle,
                focusedEventID: target.focusedEventID
            )
            .environment(\.appEnvironment, environment)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onDisappear {
            isReadSceneActive = false
            draftSync.flushIfNeeded()
            dismissKeyboard()
            // A pushed thread or another tab covers the room without leaving
            // it: keep the stream, window and position for when it comes
            // back. Leaving the room ends the stream so Core can close it.
            if environment.router.holdsRoom(id: roomID, eventID: focusedEventID, in: hostTab) == false {
                stopTimelineUpdates(reason: "room-left")
            }
            stopTypingUpdates()
            cryptoUpdatesTask?.cancel()
            cryptoUpdatesTask = nil
            cancelTimelineScroll()
            // A disappearing view no longer proves that its previously painted
            // tail is visible. Cancel the tracked automatic acknowledgement;
            // never launch an untracked read write from teardown.
            cancelMarkFullyRead()
        }
        .onChange(of: scenePhase) { phase in
            // iOS 16 onChange closures can still capture the old environment
            // value. Store the delivered phase for callbacks and pending work.
            isReadSceneActive = phase == .active
            if phase == .active {
                // The viewport may already have painted a new tail while the
                // scene was inactive. Becoming active does not change its
                // geometry, so it need not emit another pinned callback.
                if let eventID = loadedTimelineItems.reversed().compactMap(\.serverEventID).first {
                    scheduleMarkFullyRead(eventID: eventID)
                }
                // A draft written elsewhere while the app was suspended sent
                // no update here.
                resolveSyncedDraft(fetchFresh: true)
            } else {
                cancelMarkFullyRead()
                draftSync.flushIfNeeded()
            }
        }
        .onReceive(environment.outgoingSends.queue.$items) { _ in
            applyOutgoingQueueToTimeline()
        }
        .onReceive(environment.connectionStatus.$status) { status in
            let previous = observedSyncStatus
            observedSyncStatus = status
            if RoomTimelineAutoRetryPolicy.shouldRetry(
                afterConnection: previous,
                current: status,
                hasFailedLoad: hasFailedTimelineLoad
            ) {
                retryFailedTimelineLoad(reason: "connection-live")
            }
        }
        .task(id: "room-listed-\(currentUserID)-\(roomID)") {
            isRoomListed = false
            for await update in environment.roomList.roomUpdates() {
                guard !Task.isCancelled else { return }
                guard case let .loaded(rooms) = update else { continue }
                let isListed = rooms.contains { $0.id == roomID }
                let wasListed = isRoomListed
                isRoomListed = isListed
                if RoomTimelineAutoRetryPolicy.shouldRetry(
                    afterRoomListed: wasListed,
                    isListed: isListed,
                    hasFailedLoad: hasFailedTimelineLoad
                ) {
                    retryFailedTimelineLoad(reason: "room-listed")
                }
            }
        }
        .onChange(of: draft) { value in
            environment.drafts.setDraft(value, roomID: roomID)
            // An edit borrows the composer; its text is not a draft.
            if editSession == nil {
                draftSync.noteChange(syncedDraftMarkdown(value), replyToEventID: replyTarget?.eventID)
            }
        }
        .onChange(of: editSession == nil) { ended in
            // Updates that arrived during the edit were skipped.
            if ended { resolveSyncedDraft(fetchFresh: false) }
        }
        .task(id: roomID) {
            for await changedRoomID in environment.draftSync.updates() {
                if changedRoomID == nil || changedRoomID == roomID {
                    resolveSyncedDraft(fetchFresh: false)
                }
            }
        }
        .task(id: availabilityBannerCandidate) {
            guard let candidate = availabilityBannerCandidate else {
                displayedAvailabilityFailure = nil
                return
            }
            // Already showing a failure: swap the copy in place, the row stays.
            guard displayedAvailabilityFailure == nil else {
                displayedAvailabilityFailure = candidate
                return
            }
            let hold = RoomTimelineAvailabilityBannerPolicy.appearanceHold
            try? await Task.sleep(nanoseconds: UInt64(hold * 1_000_000_000))
            guard Task.isCancelled == false else { return }
            displayedAvailabilityFailure = candidate
        }
        .onChange(of: hasReachedOldestMessages) { reached in
            guard reached else { return }
            Task { await loadRoomStartTopic() }
        }
        .onChange(of: isRoomDetailsPresented) { isPresented in
            guard isPresented == false, shouldReturnToListAfterDetailsDismiss else {
                return
            }
            shouldReturnToListAfterDetailsDismiss = false
            environment.router.popSelectedTabToRoot()
        }
        .onChange(of: selectedPhotos) { items in
            draftPickedPhotos(items)
        }
        .onChange(of: isComposerFocused) { focused in
            if focused {
                cancelTimelineScroll()
            }
        }
    }

    @ViewBuilder
    private var timelineContent: some View {
        switch state {
        case .idle, .loading:
            ScrollView {
                SynaraTimelineSkeletonList(rowCount: 8)
                    .padding(.horizontal, SynaraSpacing.medium)
                    .padding(.top, SynaraSpacing.medium)
                    .padding(.bottom, SynaraSpacing.small)
            }
            .background(isAgentRoom ? SynaraChrome.agentReview : SynaraChrome.chat)
            .accessibilityIdentifier("TimelineLoading")
        case .empty:
            ScrollView {
                TimelineRoomStartRow(info: roomStartInfo, showsSayHello: true)
                    .padding(.horizontal, timelineHorizontalPadding)
                    .padding(.top, SynaraSpacing.large)
            }
            .background(isAgentRoom ? SynaraChrome.agentReview : SynaraChrome.chat)
            .task { await loadRoomStartTopic() }
            .accessibilityIdentifier("TimelineEmpty")
        case let .failed(message):
            SynaraErrorState(title: String(localized: "Could Not Load Timeline"), message: message) {
                Task {
                    await loadTimeline()
                }
            }
        case let .loaded(items, isPaginating):
            if StableScrollAnchoringFeatureFlag.isEnabled {
                stableTimelineContent(items: items, isPaginating: isPaginating)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                            if isPaginating {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, SynaraSpacing.xSmall)
                                    .accessibilityIdentifier("TimelinePaginationIndicator")
                            }

                            if shouldShowCryptoBanner(items: items) {
                                CryptoRecoveryBanner(
                                    status: cryptoStatus.observing(items),
                                    onRetry: retryDecryption,
                                    onReviewSecurity: { environment.router.openSettings(page: .security) },
                                    onDismiss: { isCryptoBannerDismissed = true }
                                )
                            }

                            let threadReplyCounts = TimelineReplyCounter.replyCounts(for: items)
                            let replyPreviewsByEventID = TimelineReplyPreview.previewsByEventID(
                                in: items,
                                currentUserID: currentUserID
                            )
                            let reactorDirectory = TimelineReactorDirectory(items: items)
                            let knownNames = reactorDirectory.displayNames
                            let threadSummaries = TimelineThreadLocalSummary.summaries(for: items)
                            let questionReplies = SynaraAgentQuestionPresentation.ownReplies(
                                in: items,
                                currentUserID: currentUserID
                            )

                            let dayHeaders = TimelineDayHeaderPolicy.headers(for: items)
                            let userID = currentUserID
                            let isInlineThreadMode = threadDisplay == .inline
                            if hasReachedOldestMessages, isPaginating == false {
                                TimelineRoomStartRow(info: roomStartInfo)
                                    .padding(.horizontal, timelineHorizontalPadding)
                            }
                            ForEach(Array(items.enumerated()), id: \.element.eventID) { index, item in
                                if let day = dayHeaders[item.eventID] {
                                    TimelineDayHeader(day: day)
                                        .padding(.vertical, SynaraSpacing.small)
                                }
                                if shouldShowUnreadDivider(before: item, at: index, in: items) {
                                    UnreadMessagesDivider()
                                        .padding(.vertical, SynaraSpacing.small)
                                }
                                TimelineRow(
                                    roomID: roomID,
                                    item: item,
                                    currentUserID: userID,
                                    timeText: item.timestamp.timelineTime,
                                    isGroupedWithPrevious: isGroupedWithPrevious(index: index, items: items),
                                    animateSend: sendAnimationItemIDs.contains(item.id),
                                    replyPreview: TimelineRelationPresentation.replyPreview(
                                        for: item,
                                        locallyResolvedByEventID: replyPreviewsByEventID
                                    ),
                                    replyCount: TimelineRelationPresentation.replyCount(
                                        for: item,
                                        locallyCountedByRootID: threadReplyCounts
                                    ),
                                    availability: environment.eventActions.availability(
                                        for: item,
                                        currentUserID: userID,
                                        roomID: roomID
                                    ),
                                    onReply: { beginReply(item) },
                                    onReplyInThread: { replyInThread(item) },
                                    onOpenThread: { openThread(root: item) },
                                    isInlineThreadMode: isInlineThreadMode,
                                    isThreadExpanded: isThreadExpanded(item),
                                    inlineThread: inlineThread(
                                        for: item,
                                        replyCount: TimelineRelationPresentation.replyCount(
                                            for: item,
                                            locallyCountedByRootID: threadReplyCounts
                                        )
                                    ),
                                    onEdit: { beginEdit(item) },
                                    onRedact: { redactConfirmation.request(item) },
                                    onToggleReaction: { key in toggleReaction(key, on: item) },
                                    quickReactions: quickReactions,
                                    onReport: { beginReport(item) },
                                    onForward: { forwardTarget = item },
                                    onSaveToLater: saveToLaterAction(for: item),
                                    onVoiceSummary: voiceSummaryAction(for: item),
                                    onPollVote: { answerIDs in
                                        await performAction(
                                            .pollVote(answerIDs: answerIDs),
                                            to: item,
                                            successMessage: String(localized: "Vote submitted.")
                                        )
                                    },
                                    onDeclineCall: {
                                        await performAction(
                                            .declineCall,
                                            to: item,
                                            successMessage: String(localized: "Call declined.")
                                        )
                                    },
                                    onPinToNotes: { pinToNotes(item) },
                                    onOpenMedia: { resource in viewerResource = resource },
                                    onAgentAction: { action in
                                        executeAgentAction(action, sourceEventID: item.eventID)
                                    },
                                    onAgentApprovalReaction: { actionIdentifier in
                                        submitAgentApprovalDecision(actionIdentifier: actionIdentifier, sourceEventID: item.eventID)
                                    },
                                    isAgentApprovalBusy: inFlightTimelineActionKeys.contains("approval:\(item.eventID)"),
                                    onRetryFailedSend: {
                                        retryFailedMessage(item)
                                    },
                                    onDiscardFailedSend: {
                                        discardFailedMessage(item)
                                    },
                                    reactorNames: reactorDirectory.names(for: item),
                                    mentionNames: TimelineMentionPolicy.names(
                                        mentionedInHTML: TimelinePendingReconciler.formattedBody(for: item),
                                        from: knownNames
                                    ),
                                    onShowReactions: { key in showReactions(for: item, key: key) },
                                    onOpenReplyTarget: { eventID in focusMessage(eventID: eventID) },
                                    threadParticipants: threadSummaries[item.eventID]?.participants ?? [],
                                    lastReplyAt: threadSummaries[item.eventID]?.lastReplyAt,
                                    onAgentQuestionAnswer: { answer in
                                        await answerAgentQuestion(answer, sourceEventID: item.eventID)
                                    },
                                    ownQuestionReply: questionReplies[item.eventID],
                                    isTrustedLinkPreviewRoom: LinkPreviewPolicy.isTrustedRoom(
                                        isDirect: roomSummary?.kind == .directMessage,
                                        joinRule: roomJoinRule
                                    )
                                )
                                .id(item.eventID)
                                .onAppear {
                                    if isAgentRoom == false, index < Self.olderPaginationTopThreshold {
                                        loadOlderTimelineIfNeeded(anchorItem: item, index: index, items: items)
                                    }
                                }
                            }

                            Color.clear
                                .frame(height: 1)
                                .id("\(Self.timelineBottomAnchorID)-\(timelineBottomAnchorGeneration)")
                                .accessibilityHidden(true)
                                .onAppear {
                                    isTimelineBottomVisible = true
                                    if timelineProviderIsLive {
                                        resumeLivePresentationAtBottom()
                                        timelinePosition = .followingLive
                                        if isJumpingToLatest == false,
                                           let latestEventID = items.reversed().compactMap(\.serverEventID).first
                                        {
                                            scheduleMarkFullyRead(eventID: latestEventID)
                                        }
                                        showJumpToLatest = false
                                    } else {
                                        loadNewerTimelineIfNeeded()
                                    }
                                    logTimelineEvent("bottom-visible", fields: ["items": "\(items.count)"])
                                }
                                .onDisappear {
                                    isTimelineBottomVisible = false
                                    cancelMarkFullyRead()
                                    if isUserDraggingTimeline, timelineProviderIsLive {
                                        timelinePosition = .readingHistory
                                    }
                                    if items.count > 1 && timelinePosition == .readingHistory {
                                        showJumpToLatest = true
                                    }
                                    logTimelineEvent(
                                        "bottom-hidden",
                                        fields: [
                                            "items": "\(items.count)",
                                            "userInteracted": "\(hasUserInteractedWithTimeline)",
                                        ]
                                    )
                                }
                        }
                        .padding(.horizontal, timelineHorizontalPadding)
                        .padding(.top, isAgentRoom ? SynaraSpacing.medium : SynaraSpacing.small)
                        .padding(.bottom, SynaraSpacing.small)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .background(isAgentRoom ? SynaraChrome.agentReview : SynaraChrome.chat)
                    .accessibilityIdentifier("TimelineList")
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { value in
                                hasUserInteractedWithTimeline = true
                                if isUserDraggingTimeline == false {
                                    cancelMarkFullyRead()
                                }
                                isUserDraggingTimeline = true
                                timelinePosition = RoomTimelineScrollPolicy.positionDuringUserDrag(
                                    current: timelinePosition,
                                    translationHeight: value.translation.height,
                                    focusedEventID: timelineProviderFocusedEventID
                                )
                                if timelinePosition == .readingHistory,
                                   isTimelineBottomVisible == false
                                {
                                    showJumpToLatest = true
                                }
                                if items.count > 8 {
                                    cancelTimelineScroll()
                                }
                            }
                            .onEnded { _ in
                                finishTimelineUserDrag()
                            }
                    )
                    .overlay(alignment: .bottomTrailing) {
                        timelineJumpControls(
                            items: items,
                            showLatest: RoomTimelineJumpLatestPolicy.shouldShow(
                                isLive: timelineProviderIsLive,
                                isConfirmedPinned: isTimelineBottomVisible,
                                hasItems: items.last != nil,
                                requested: showJumpToLatest
                            ),
                            onJumpToLatest: { jumpToLatest(proxy: proxy, currentItems: items) }
                        )
                    }
                    .overlay(alignment: .topLeading) { timelineNavigationRecovery }
                    .onChange(of: sendLatestRequest) { _ in
                        jumpToLatest(proxy: proxy, currentItems: loadedTimelineItems)
                    }
                    .onAppear {
                        lastRenderedTimelineCount = items.count
                        if scrollToInitialPosition(items: items, proxy: proxy) == false {
                            _ = scrollToAnchoredEvent(items: items, proxy: proxy)
                        }
                    }
                    .onChange(of: state) { currentState in
                        let traceID = PerformanceTrace.begin("TimelineStateOnChange")
                        defer { PerformanceTrace.end("TimelineStateOnChange", id: traceID) }
                        guard case let .loaded(updatedItems, isPaginating) = currentState else {
                            return
                        }
                        if let anchorID = paginationScrollAnchorID, isPaginating == false {
                            paginationScrollAnchorID = nil
                            timelinePosition = .readingHistory
                            performTimelineScroll(
                                proxy: proxy,
                                target: .event(anchorID, anchor: .top),
                                animated: false,
                                reason: "pagination-anchor"
                            )
                            lastRenderedTimelineCount = updatedItems.count
                            return
                        }
                        if scrollToInitialPosition(items: updatedItems, proxy: proxy) {
                            return
                        }
                        // Explicit focused-event deep links only; never restore old read markers.
                        if scrollToAnchoredEvent(items: updatedItems, proxy: proxy) {
                            return
                        }
                        _ = scrollToLatestMessageIfNeeded(items: updatedItems, proxy: proxy)
                    }
                }
            }
        }
    }

    private func stableTimelineContent(items: [TimelineItem], isPaginating: Bool) -> some View {
        let rows = stableViewportRows(items: items, isPaginating: isPaginating)
        let routeID = stableViewportRouteID
        let generation = timelineBottomAnchorGeneration

        return StableTimelineViewport(
            routeID: routeID,
            sessionGeneration: generation,
            rows: rows,
            command: stableViewportCommand,
            isLive: timelineProviderIsLive,
            isPaginating: isPaginating,
            backgroundColor: SynaraThemeRamp.uiColor(
                isAgentRoom ? SynaraChrome.agentReviewToken : SynaraChrome.chatToken,
                baseHex: themeBaseHex,
                dark: conversationColorScheme == .dark
            ),
            rowContent: { row in
                AnyView(stableViewportRowContent(row))
            },
            onBottomPinnedChanged: { callbackRouteID, callbackGeneration, isPinned, newestEventID in
                guard callbackRouteID == stableViewportRouteID,
                      callbackGeneration == timelineBottomAnchorGeneration
                else {
                    return
                }
                handleStableBottomPinnedChanged(isPinned: isPinned, newestEventID: newestEventID)
            },
            onUserInteractionChanged: { callbackRouteID, callbackGeneration, isInteracting in
                guard callbackRouteID == stableViewportRouteID,
                      callbackGeneration == timelineBottomAnchorGeneration
                else {
                    return
                }
                handleStableUserInteractionChanged(isInteracting: isInteracting)
            },
            onPaginationThresholdReached: { callbackRouteID, callbackGeneration, anchorEventID, fillsShortContent in
                guard callbackRouteID == stableViewportRouteID,
                      callbackGeneration == timelineBottomAnchorGeneration,
                      let oldestEventID = loadedTimelineItems.first?.eventID
                else {
                    return false
                }
                return loadOlderTimeline(
                    before: oldestEventID,
                    scrollAnchorID: anchorEventID,
                    isFillingShortContent: fillsShortContent
                )
            },
            onCommandCompleted: { callbackRouteID, callbackGeneration, command, success, targetEventID in
                guard callbackRouteID == stableViewportRouteID,
                      callbackGeneration == timelineBottomAnchorGeneration
                else {
                    return
                }
                handleStableCommandCompleted(command, success: success, targetEventID: targetEventID)
            },
            lastReadMarkerEventID: pendingLastReadEventID,
            paginationCompletions: olderPaginationCompletions,
            onLastReadMarkerVisibilityChanged: { callbackRouteID, callbackGeneration, isVisible in
                guard callbackRouteID == stableViewportRouteID,
                      callbackGeneration == timelineBottomAnchorGeneration
                else {
                    return
                }
                isLastReadMarkerVisible = isVisible
            }
        )
        .id(routeID)
        .background(isAgentRoom ? SynaraChrome.agentReview : SynaraChrome.chat)
        .overlay(alignment: .topLeading) { timelineNavigationRecovery }
        .overlay(alignment: .bottomTrailing) {
            timelineJumpControls(
                items: items,
                showLatest: RoomTimelineJumpLatestPolicy.shouldShow(
                    isLive: timelineProviderIsLive,
                    isConfirmedPinned: isTimelineBottomVisible,
                    hasItems: items.isEmpty == false,
                    requested: showJumpToLatest
                ),
                onJumpToLatest: { jumpToLatestStable(currentItems: items) }
            )
        }
    }

    /// Bottom-trailing navigation stack shared by both timeline render paths:
    /// "Jump to Last Read" (when the unread frontier is off screen) sits above
    /// the "Jump to latest" control so both read as one cluster.
    @ViewBuilder
    private func timelineJumpControls(
        items: [TimelineItem],
        showLatest: Bool,
        onJumpToLatest: @escaping () -> Void
    ) -> some View {
        let showLastRead = RoomTimelineJumpLastReadPolicy.shouldShow(
            pendingMarkerEventID: pendingLastReadEventID,
            isMarkerVisible: StableScrollAnchoringFeatureFlag.isEnabled && isLastReadMarkerVisible
        )
        if showLastRead || showLatest {
            VStack(alignment: .trailing, spacing: SynaraSpacing.small) {
                if showLastRead, let marker = pendingLastReadEventID {
                    JumpToLastReadButton { jumpToLastRead(eventID: marker) }
                        .transition(.scale.combined(with: .opacity))
                }
                if showLatest {
                    JumpToLatestButton(isLoading: isJumpingToLatest, action: onJumpToLatest)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.trailing, SynaraSpacing.large)
            .padding(.bottom, SynaraSpacing.medium)
        }
    }

    /// Rows are hosted in UIKit cells (`UIHostingConfiguration`), outside this
    /// view's SwiftUI tree. Carry the app environment and theme in
    /// explicitly, as sheets do, so avatars, media and inline threads never
    /// fall back to `AppEnvironment.mock()`.
    private func stableViewportRowContent(_ row: StableTimelineViewportRow) -> some View {
        stableViewportRowBody(row)
            .environment(\.appEnvironment, environment)
            .environment(\.synaraThemeBaseHex, themeBaseHex)
    }

    @ViewBuilder
    private func stableViewportRowBody(_ row: StableTimelineViewportRow) -> some View {
        switch row.content {
        case .pagination:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(.vertical, SynaraSpacing.xSmall)
                .accessibilityIdentifier("TimelinePaginationIndicator")
        case let .cryptoBanner(status):
            CryptoRecoveryBanner(
                status: status,
                onRetry: retryDecryption,
                onReviewSecurity: { environment.router.openSettings(page: .security) },
                onDismiss: { isCryptoBannerDismissed = true }
            )
            .padding(.horizontal, timelineHorizontalPadding)
            .padding(.vertical, SynaraSpacing.xSmall)
        case let .dayHeader(day):
            TimelineDayHeader(day: day)
                .padding(.horizontal, timelineHorizontalPadding)
                .padding(.vertical, SynaraSpacing.small)
        case .unreadDivider:
            UnreadMessagesDivider()
                .padding(.horizontal, timelineHorizontalPadding)
                .padding(.vertical, SynaraSpacing.small)
        case let .event(eventRow):
            TimelineRow(
                roomID: roomID,
                item: eventRow.item,
                currentUserID: currentUserID,
                timeText: eventRow.timeText,
                isGroupedWithPrevious: eventRow.isGroupedWithPrevious,
                animateSend: eventRow.animateSend,
                replyPreview: eventRow.replyPreview,
                replyCount: eventRow.replyCount,
                availability: eventRow.availability,
                onReply: { beginReply(eventRow.item) },
                onReplyInThread: { replyInThread(eventRow.item) },
                onOpenThread: { openThread(root: eventRow.item) },
                isInlineThreadMode: eventRow.isInlineThreadMode,
                isThreadExpanded: eventRow.isThreadExpanded,
                inlineThread: inlineThread(for: eventRow.item, replyCount: eventRow.replyCount),
                onEdit: { beginEdit(eventRow.item) },
                onRedact: { redactConfirmation.request(eventRow.item) },
                onToggleReaction: { key in toggleReaction(key, on: eventRow.item) },
                quickReactions: quickReactions,
                onReport: { beginReport(eventRow.item) },
                onForward: { forwardTarget = eventRow.item },
                onSaveToLater: saveToLaterAction(for: eventRow.item),
                onVoiceSummary: voiceSummaryAction(for: eventRow.item),
                onPollVote: { answerIDs in
                    await performAction(
                        .pollVote(answerIDs: answerIDs),
                        to: eventRow.item,
                        successMessage: String(localized: "Vote submitted.")
                    )
                },
                onDeclineCall: {
                    await performAction(
                        .declineCall,
                        to: eventRow.item,
                        successMessage: String(localized: "Call declined.")
                    )
                },
                onPinToNotes: { pinToNotes(eventRow.item) },
                onOpenMedia: { resource in viewerResource = resource },
                onAgentAction: { action in
                    executeAgentAction(action, sourceEventID: eventRow.item.eventID)
                },
                onAgentApprovalReaction: { actionIdentifier in
                    submitAgentApprovalDecision(actionIdentifier: actionIdentifier, sourceEventID: eventRow.item.eventID)
                },
                onRetryFailedSend: { retryFailedMessage(eventRow.item) },
                onDiscardFailedSend: { discardFailedMessage(eventRow.item) },
                reactorNames: eventRow.reactorNames,
                mentionNames: eventRow.mentionNames,
                onShowReactions: { key in showReactions(for: eventRow.item, key: key) },
                onOpenReplyTarget: { eventID in focusMessage(eventID: eventID) },
                threadParticipants: eventRow.threadParticipants,
                lastReplyAt: eventRow.lastReplyAt,
                onAgentQuestionAnswer: { answer in
                    await answerAgentQuestion(answer, sourceEventID: eventRow.item.eventID)
                },
                ownQuestionReply: eventRow.ownQuestionReply,
                isTrustedLinkPreviewRoom: LinkPreviewPolicy.isTrustedRoom(
                    isDirect: roomSummary?.kind == .directMessage,
                    joinRule: roomJoinRule
                )
            )
            .padding(.horizontal, timelineHorizontalPadding)
            .padding(.bottom, SynaraSpacing.xSmall)
        case let .roomStart(info):
            TimelineRoomStartRow(info: info)
                .padding(.horizontal, timelineHorizontalPadding)
        }
    }

    private func stableViewportRows(items: [TimelineItem], isPaginating: Bool) -> [StableTimelineViewportRow] {
        // Read once per pass, not once per row.
        let userID = currentUserID
        let isInlineThreadMode = threadDisplay == .inline
        let replyCounts = TimelineReplyCounter.replyCounts(for: items)
        let previews = TimelineReplyPreview.previewsByEventID(in: items, currentUserID: userID)
        let reactorDirectory = TimelineReactorDirectory(items: items)
        let knownNames = reactorDirectory.displayNames
        let threadSummaries = TimelineThreadLocalSummary.summaries(for: items)
        let questionReplies = SynaraAgentQuestionPresentation.ownReplies(in: items, currentUserID: userID)
        var rows: [StableTimelineViewportRow] = []
        rows.reserveCapacity(items.count + 4)

        if isPaginating {
            rows.append(.init(id: .pagination, content: .pagination))
        } else if hasReachedOldestMessages {
            rows.append(.init(id: .roomStart, content: .roomStart(roomStartInfo)))
        }
        if shouldShowCryptoBanner(items: items) {
            rows.append(.init(id: .cryptoBanner, content: .cryptoBanner(cryptoStatus.observing(items))))
        }

        let dayHeaders = TimelineDayHeaderPolicy.headers(for: items)
        for (index, item) in items.enumerated() {
            let stableEventID = item.eventID.isEmpty ? item.id : item.eventID
            if let day = dayHeaders[item.eventID] {
                rows.append(
                    .init(id: .dayHeader(TimelineDayHeaderPolicy.key(for: day)), content: .dayHeader(day))
                )
            }
            if shouldShowUnreadDivider(before: item, at: index, in: items) {
                rows.append(.init(id: .unreadDivider(stableEventID), content: .unreadDivider))
            }
            rows.append(
                .init(
                    id: .event(stableEventID),
                    content: .event(
                        .init(
                            item: item,
                            isGroupedWithPrevious: isGroupedWithPrevious(index: index, items: items),
                            animateSend: sendAnimationItemIDs.contains(item.id),
                            replyPreview: TimelineRelationPresentation.replyPreview(
                                for: item,
                                locallyResolvedByEventID: previews
                            ),
                            replyCount: TimelineRelationPresentation.replyCount(
                                for: item,
                                locallyCountedByRootID: replyCounts
                            ),
                            availability: environment.eventActions.availability(
                                for: item,
                                currentUserID: userID,
                                roomID: roomID
                            ),
                            isInlineThreadMode: isInlineThreadMode,
                            isThreadExpanded: isThreadExpanded(item),
                            timeText: item.timestamp.timelineTime,
                            reactorNames: reactorDirectory.names(for: item),
                            mentionNames: TimelineMentionPolicy.names(
                                mentionedInHTML: TimelinePendingReconciler.formattedBody(for: item),
                                from: knownNames
                            ),
                            threadParticipants: threadSummaries[item.eventID]?.participants ?? [],
                            lastReplyAt: threadSummaries[item.eventID]?.lastReplyAt,
                            ownQuestionReply: questionReplies[item.eventID]
                        )
                    )
                )
            )
        }
        return rows
    }

    @discardableResult
    private func scrollToInitialPosition(items: [TimelineItem], proxy: ScrollViewProxy) -> Bool {
        guard hasPositionedInitialTimeline == false,
              items.last != nil
        else {
            return false
        }

        switch activeTimelineMode {
        case .live:
            hasPositionedInitialTimeline = true
            timelinePosition = .placingInitial
            placeInitialTimelineAtBottom(proxy: proxy)
            return true
        case let .unread(markerEventID):
            guard let markerIndex = items.firstIndex(where: {
                $0.eventID == markerEventID || $0.id == markerEventID
            }) else {
                return false
            }
            let targetIndex = min(markerIndex + 1, items.count - 1)
            hasPositionedInitialTimeline = true
            timelinePosition = .readingHistory
            showJumpToLatest = true
            performTimelineScroll(
                proxy: proxy,
                target: .event(items[targetIndex].eventID, anchor: .top),
                animated: false,
                reason: "initial-first-unread",
                ignoreComposerFocus: true
            )
            return true
        case .focused:
            return false
        }
    }

    private func placeInitialTimelineAtBottom(proxy: ScrollViewProxy) {
        performTimelineScroll(
            proxy: proxy,
            target: .bottom,
            animated: false,
            reason: "initial-live-end",
            ignoreComposerFocus: true
        )
    }

    @discardableResult
    private func scrollToAnchoredEvent(items: [TimelineItem], proxy: ScrollViewProxy) -> Bool {
        guard hasAnchoredEvent == false,
              let focusedEventID
        else {
            return false
        }

        guard let target = items.first(where: { item in
            item.eventID == focusedEventID || item.id == focusedEventID
        }) else {
            return false
        }

        hasAnchoredEvent = true
        hasPositionedInitialTimeline = true
        timelinePosition = .focusedEvent
        performTimelineScroll(
            proxy: proxy,
            target: .event(target.eventID, anchor: .center),
            animated: true,
            reason: "focused-event"
        )
        if let latest = items.last {
            showJumpToLatest = target.eventID != latest.eventID && target.id != latest.id
        }
        return true
    }

    @discardableResult
    private func scrollToLatestMessageIfNeeded(items: [TimelineItem], proxy: ScrollViewProxy) -> Bool {
        defer {
            lastRenderedTimelineCount = items.count
        }

        guard timelineProviderIsLive,
              lastRenderedTimelineCount > 0,
              items.count > lastRenderedTimelineCount,
              RoomTimelineScrollPolicy.shouldFollowLiveAppend(
                  position: timelinePosition,
                  isBottomVisible: isTimelineBottomVisible,
                  focusedEventID: timelineProviderFocusedEventID
              )
        else {
            return false
        }

        scrollToTimelineBottom(
            proxy: proxy,
            animated: true,
            ignoreComposerFocus: true,
            reason: "live-append"
        )
        return true
    }

    private func scrollToTimelineBottom(
        proxy: ScrollViewProxy,
        animated: Bool,
        ignoreComposerFocus: Bool = false,
        reason: String
    ) {
        performTimelineScroll(
            proxy: proxy,
            target: .bottom,
            animated: animated,
            reason: reason,
            ignoreComposerFocus: ignoreComposerFocus
        )
    }

    private func performTimelineScroll(
        proxy: ScrollViewProxy,
        target: TimelineScrollTarget,
        animated: Bool,
        reason: String,
        ignoreComposerFocus: Bool = false
    ) {
        cancelTimelineScroll(reason: "superseded")
        let targetKind: String
        switch target {
        case .bottom:
            targetKind = "bottom"
        case .event:
            targetKind = "event"
        }
        logTimelineEvent(
            "scroll-requested",
            fields: ["reason": reason, "target": targetKind, "animated": "\(animated)"]
        )
        timelineScrollTask = Task { @MainActor in
            await Task.yield()
            try? await Task.sleep(nanoseconds: Self.timelineBottomLayoutDelayNanoseconds)
            guard Task.isCancelled == false, ignoreComposerFocus || isComposerFocused == false else {
                return
            }

            let scroll = {
                switch target {
                case .bottom:
                    proxy.scrollTo(
                        "\(Self.timelineBottomAnchorID)-\(timelineBottomAnchorGeneration)",
                        anchor: .bottom
                    )
                case let .event(eventID, anchor):
                    proxy.scrollTo(eventID, anchor: anchor)
                }
            }
            if animated && accessibilityReduceMotion == false {
                withAnimation(.easeInOut(duration: 0.2)) {
                    scroll()
                }
            } else {
                scroll()
            }
            logTimelineEvent("scroll-executed", fields: ["reason": reason, "target": targetKind])
            timelineScrollTask = nil
        }
    }

    private func cancelTimelineScroll(reason: String = "cancelled") {
        if timelineScrollTask != nil {
            logTimelineEvent("scroll-cancelled", fields: ["reason": reason])
        }
        timelineScrollTask?.cancel()
        timelineScrollTask = nil
    }

    private func finishTimelineUserDrag() {
        Task { @MainActor in
            await Task.yield()
            try? await Task.sleep(nanoseconds: Self.timelineBottomLayoutDelayNanoseconds)
            isUserDraggingTimeline = false
            timelinePosition = RoomTimelineScrollPolicy.positionAfterUserDrag(
                isBottomVisible: isTimelineBottomVisible,
                focusedEventID: timelineProviderFocusedEventID
            )
            if timelinePosition == .readingHistory {
                showJumpToLatest = true
            } else if timelinePosition == .followingLive {
                showJumpToLatest = false
                if let latestEventID = loadedTimelineItems.reversed().compactMap(\.serverEventID).first {
                    scheduleMarkFullyRead(eventID: latestEventID)
                }
            }
        }
    }

    private func logTimelineEvent(_ name: String, fields: [String: String] = [:]) {
        let elapsedMilliseconds = max(0, Int(Date().timeIntervalSince(timelineTraceStartedAt) * 1000))
        let details = fields.keys.sorted().compactMap { key in
            fields[key].map { "\(key)=\($0)" }
        }.joined(separator: " ")
        let suffix = details.isEmpty ? "" : " \(details)"
        timelineLogger.info(
            "trace=\(timelineTraceID) elapsedMs=\(elapsedMilliseconds) event=\(name)\(suffix)",
            category: .timeline
        )
    }

    /// Save to Later for a message the homeserver has (nil otherwise), as
    /// desktop's "Save for later" (review-2 DS-9).
    private func saveToLaterAction(for item: TimelineItem) -> (() -> Void)? {
        guard let eventID = LaterItemIdentity.savableEventID(for: item) else {
            return nil
        }
        return { saveToLater(eventID: eventID) }
    }

    private func saveToLater(eventID: String) {
        let later = environment.later
        let roomID = roomID
        Task { @MainActor in
            switch await later.saveItem(roomID: roomID, eventID: eventID) {
            case .success:
                SynaraHaptics.trigger(.success)
                laterNotice = String(localized: "Saved to Later")
            case .failure(let error):
                timelineActionMessage = error.errorDescription
                    ?? String(localized: "Couldn't save this message to Later. Try again.")
            }
        }
    }

    private func pinToNotes(_ item: TimelineItem) {
        Task {
            let result = await environment.roomNotes.pinMessage(roomID: roomID, item: item)
            await MainActor.run {
                switch result {
                case .success:
                    roomNotesActionMessage = String(localized: "Message pinned to your private notes.")
                case .failure(let error):
                    roomNotesActionMessage = error.errorDescription ?? String(localized: "Could not pin this message.")
                }
            }
        }
    }

    private var currentUserID: String {
        if case let .signedIn(session) = environment.session.currentState {
            return session.userID
        }
        return "@local:matrix.org"
    }

    private var timelineSubtitle: String {
        guard case let .loaded(items, _) = state else {
            return String(localized: "Matrix room")
        }

        let participantCount = Set(items.map(\.senderID)).count
        guard participantCount > 0 else {
            return String(localized: "Matrix room")
        }
        if SynaraLaunchEnvironment.isUITest,
           roomID == "!project:matrix.org"
        {
            return "21 members"
        }
        return String(localized: "\(participantCount) members")
    }

    /// Agent rooms read dark; every other room follows the system.
    private var conversationColorScheme: ColorScheme {
        isAgentRoom ? .dark : colorScheme
    }

    private var isAgentRoom: Bool {
        environment.roomList.isAgentRoom(roomID: roomID)
    }

    private var roomSummary: RoomSummary? {
        environment.roomList.roomSummary(roomID: roomID)
    }

    private var timelineHorizontalPadding: CGFloat {
        SynaraSpacing.large
    }

    private var composerPlaceholder: String {
        if let editTarget = editSession?.editTarget {
            return editTarget.isLocalPending
                ? String(localized: "Edit unsent message...")
                : String(localized: "Edit message...")
        }
        if isAgentRoom {
            return String(localized: "Reply to the agent workflow...")
        }
        switch SynaraRoomGlyph.glyph(for: roomSummary) {
        case .channel:
            return String(localized: "Message #\(displayRoomTitle)")
        case .person:
            return String(localized: "Message \(displayRoomTitle)")
        }
    }

    private func isGroupedWithPrevious(index: Int, items: [TimelineItem]) -> Bool {
        guard items.indices.contains(index) else { return false }
        let previous = index > 0 ? items[index - 1] : nil
        return TimelineMessageGroupingPolicy.shouldGroup(previous: previous, current: items[index])
    }

    private var timelineTaskID: String {
        roomID + (focusedEventID ?? "")
    }

    private var stableViewportRouteID: String {
        "\(roomID)|\(timelineTraceID)"
    }

    /// Start syncing this room's draft and take a newer one written elsewhere.
    private func startDraftSync() {
        let enabled = environment.settings.bool(for: DraftSyncSettings.syncDraftsKey)
        let service = environment.draftSync
        Task { await service.setEnabled(enabled) }
        draftSync.attach(enabled ? service : NoDraftSync())
        draftSync.reset(roomID: roomID, openingText: draft)
        resolveSyncedDraft(fetchFresh: true)
    }

    /// - Parameter retryIfStale: compare once more when the composer changed
    ///   while the first comparison ran. One retry only: someone who keeps
    ///   typing is asked by the next update or the next time the room opens.
    private func resolveSyncedDraft(fetchFresh: Bool, retryIfStale: Bool = true) {
        // An edit borrows the composer; the draft is compared when it ends.
        guard editSession == nil else { return }
        let current = draft
        let resolvingRoomID = roomID
        Task { @MainActor in
            let remote = await draftSync.resolve(
                currentText: syncedDraftMarkdown(current), isFocused: false, fetchFresh: fetchFresh
            )
            guard let remote, roomID == resolvingRoomID else { return }
            // Typed or started an edit meanwhile: the comparison is stale.
            // The draft was not taken, so a later comparison offers it again.
            guard draft == current, editSession == nil else {
                if retryIfStale { resolveSyncedDraft(fetchFresh: false, retryIfStale: false) }
                return
            }
            draftSync.confirmApplied(remote)
            composerMentions = []
            draft = remote.markdown
        }
    }

    private func resetTimelineState() {
        cryptoUpdatesTask?.cancel()
        cryptoUpdatesTask = nil
        stopTimelineUpdates(reason: "room-reset")
        stopTypingUpdates()
        cancelTimelineScroll()
        sendFollowLatestTask?.cancel()
        sendFollowLatestTask = nil
        ownAvatarURL = nil
        loadedTimelineTaskID = nil
        state = .idle
        draft = environment.drafts.draft(roomID: roomID)
        startDraftSync()
        replyTarget = nil
        editSession = nil
        sendError = nil
        timelineAvailability = RoomTimelineAvailabilityState()
        hasAnchoredEvent = false
        uploadState = .idle
        viewerResource = nil
        selectedPhotos = []
        attachmentDrafts = []
        attachmentSendTransaction = nil
        isSendingMessage = false
        agentActionMessage = nil
        cryptoStatus = .unknown
        cryptoActionMessage = nil
        isCryptoBannerDismissed = false
        isRoomDetailsPresented = false
        shouldReturnToListAfterDetailsDismiss = false
        lastRenderedTimelineCount = 0
        showJumpToLatest = false
        hasPositionedInitialTimeline = false
        unreadDividerEventID = nil
        isLastReadMarkerVisible = false
        lastReadJumpEventID = nil
        isLoadingNewerTimeline = false
        lastNewerPaginationAt = .distantPast
        hasReachedOldestMessages = false
        lastOlderPaginationAt = .distantPast
        paginationScrollAnchorID = nil
        isJumpingToLatest = false
        isComposerFocused = false
        isTimelineBottomVisible = false
        timelineBottomAnchorGeneration = 0
        lastMarkedFullyReadEventID = nil
        hasUserInteractedWithTimeline = false
        isUserDraggingTimeline = false
        typingUserIDs = []
        activeTimelineMode = focusedEventID.map { .focused(eventID: $0) } ?? .live
        timelineProviderIsLive = false
        timelinePosition = focusedEventID == nil ? .preparing : .focusedEvent
        if let timelineSession {
            Task {
                await timelineSession.invalidate()
            }
        }
        timelineSession = nil
        timelineTraceID = String(UUID().uuidString.prefix(8))
        timelineTraceStartedAt = Date()
        stableViewportCommand = nil
        cancelMarkFullyRead()
        logTimelineEvent(
            "room-open",
            fields: ["mode": focusedEventID == nil ? "live-end" : "focused-event"]
        )
    }

    private func shouldShowUnreadDivider(before item: TimelineItem, at index: Int, in items: [TimelineItem]) -> Bool {
        if SynaraLaunchEnvironment.isUITest,
           roomID == "!project:matrix.org",
           index > 0,
           item.eventID.contains("$security:")
        {
            return true
        }

        guard let unreadDividerEventID else {
            return false
        }
        return item.eventID == unreadDividerEventID
    }

    /// Fixes the divider for this visit at the first message after `marker`
    /// that someone else sent. Own messages are read by definition, so the
    /// divider never sits above the user's own message.
    private func placeUnreadDivider(markerEventID: String?) {
        unreadDividerEventID = RoomTimelineUnreadDividerPolicy.dividerEventID(
            markerEventID: markerEventID,
            items: loadedTimelineItems,
            currentUserID: currentUserID
        )
    }

    private func applyTimelineOutcome(_ outcome: TimelineLoadOutcome, isPaginating: Bool = false) {
        let traceID = PerformanceTrace.begin("TimelineOutcomeApply")
        defer { PerformanceTrace.end("TimelineOutcomeApply", id: traceID) }
        let shouldRemainPaginating = isPaginating || currentTimelineIsPaginating
        switch outcome {
        case let .loaded(items):
            timelineAvailability.recordSuccess()
            guard items.isEmpty == false else {
                if case .loaded = state {
                    state = .loaded(loadedTimelineItems, isPaginating: shouldRemainPaginating)
                    logTimelineEvent("snapshot-empty-ignored", fields: ["source": "loaded"])
                } else {
                    state = .empty
                    logTimelineEvent("snapshot-empty", fields: ["source": "loaded"])
                }
                return
            }
            let currentEventIDs = Set(loadedTimelineItems.map(\.eventID))
            let newlyObservedCount = items.reduce(into: 0) { count, item in
                if currentEventIDs.contains(item.eventID) == false {
                    count += 1
                }
            }
            let newestEventAgeMilliseconds = items.last.map { item in
                max(0, Int(Date().timeIntervalSince(item.timestamp) * 1000))
            } ?? 0
            let merged = mergeTimelineItems(items, isPaginating: shouldRemainPaginating)
            state = .loaded(merged, isPaginating: shouldRemainPaginating)
            logTimelineEvent(
                "snapshot-applied",
                fields: [
                    "incoming": "\(items.count)",
                    "newEvents": "\(newlyObservedCount)",
                    "newestAgeMs": "\(newestEventAgeMilliseconds)",
                    "rendered": "\(merged.count)",
                    "paginating": "\(shouldRemainPaginating)",
                ]
            )
        case .empty:
            timelineAvailability.recordSuccess()
            if case let .loaded(currentItems, _) = state,
               RoomTimelineSnapshotPolicy.shouldPreserveCurrentSnapshot(
                   currentItemCount: currentItems.count,
                   incomingItemCount: 0
               )
            {
                state = .loaded(currentItems, isPaginating: shouldRemainPaginating)
                logTimelineEvent("snapshot-empty-ignored", fields: ["source": "empty"])
            } else if let pendingItems = localPendingItems, pendingItems.isEmpty == false {
                state = .loaded(pendingItems, isPaginating: shouldRemainPaginating)
            } else {
                state = .empty
                logTimelineEvent("snapshot-empty", fields: ["source": "empty"])
            }
        case let .failed(failure):
            if case let .loaded(currentItems, _) = state, currentItems.isEmpty == false {
                state = .loaded(currentItems, isPaginating: shouldRemainPaginating)
                timelineAvailability.recordFailure(failure, preservingRows: true)
                logTimelineEvent(
                    "snapshot-failed-preserved",
                    fields: [
                        "code": failure.diagnosticCode,
                        "rendered": "\(currentItems.count)",
                    ]
                )
            } else {
                timelineAvailability.recordFailure(failure, preservingRows: false)
                state = .failed(failure.userMessage)
                logTimelineEvent("snapshot-failed", fields: ["code": failure.diagnosticCode])
            }
        }
    }

    private var localPendingItems: [TimelineItem]? {
        let fromState: [TimelineItem]
        if case let .loaded(items, _) = state {
            fromState = TimelinePendingReconciler.pendingItems(from: items)
        } else {
            fromState = []
        }
        let combined = TimelinePendingReconciler.combining(
            localItems: fromState,
            storedPending: environment.outgoingSends.queue.timelineItems(in: roomID, threadRootEventID: nil)
        )
        return combined.isEmpty ? nil : combined
    }

    private var currentTimelineIsPaginating: Bool {
        guard case let .loaded(_, isPaginating) = state else {
            return false
        }
        return isPaginating
    }

    private func mergeTimelineItems(_ streamItems: [TimelineItem], isPaginating _: Bool) -> [TimelineItem] {
        let localItems: [TimelineItem]
        if case let .loaded(items, _) = state {
            localItems = items
        } else {
            localItems = []
        }

        let storedPending = environment.outgoingSends.queue.timelineItems(in: roomID, threadRootEventID: nil)
        environment.outgoingSends.dropConfirmed(matching: streamItems)
        return TimelinePendingReconciler.merge(
            streamItems: streamItems,
            localItems: TimelinePendingReconciler.combining(
                localItems: localItems,
                storedPending: storedPending
            ),
            currentUserID: currentUserID
        )
    }

    /// The thread chip and "Open Thread": inline mode expands or collapses the
    /// replies beneath the root; the other modes present the thread.
    private func openThread(root item: TimelineItem) {
        if threadDisplay == .inline {
            if expandedThreadRoots.contains(item.eventID) {
                expandedThreadRoots.remove(item.eventID)
            } else {
                expandedThreadRoots.insert(item.eventID)
            }
            return
        }
        presentThread(rootEventID: item.eventID, rootTitle: item.threadTitle)
    }

    /// Opens the full thread with its composer. Inline mode uses a sheet, the
    /// way desktop inline threads reply in the side panel.
    private func presentThread(rootEventID: String, rootTitle: String?, focusedEventID: String? = nil) {
        switch threadDisplay {
        case .inline, .sheet:
            threadSheet = ThreadSheetTarget(
                rootEventID: rootEventID,
                rootTitle: rootTitle,
                focusedEventID: focusedEventID
            )
        case .full:
            environment.router.route(
                to: .thread(
                    roomID: roomID,
                    rootEventID: rootEventID,
                    roomTitle: displayRoomTitle,
                    rootTitle: rootTitle,
                    focusedEventID: focusedEventID
                )
            )
        }
    }

    private func replyInThread(_ item: TimelineItem) {
        let rootEventID = item.threadRootEventID ?? item.eventID
        ThreadComposerFocusRequests.shared.request(roomID: roomID, rootEventID: rootEventID)
        presentThread(
            rootEventID: rootEventID,
            rootTitle: rootEventID == item.eventID ? item.threadTitle : nil
        )
    }

    private func isThreadExpanded(_ item: TimelineItem) -> Bool {
        threadDisplay == .inline && expandedThreadRoots.contains(item.eventID)
    }

    private func inlineThread(for item: TimelineItem, replyCount: Int) -> AnyView? {
        guard isThreadExpanded(item), replyCount > 0 else {
            return nil
        }
        return AnyView(
            InlineThreadReplies(
                roomID: roomID,
                rootEventID: item.eventID,
                replyCount: replyCount,
                onReplyInThread: { replyInThread(item) },
                onOpenThread: { presentThread(rootEventID: item.eventID, rootTitle: item.threadTitle) }
            )
        )
    }

    private func prepareTimelineUpdates() async {
        let preservesCurrentSnapshot: Bool
        if case .loaded = state {
            preservesCurrentSnapshot = true
            logTimelineEvent("initial-load-refresh-preserved")
        } else {
            preservesCurrentSnapshot = false
            state = .loading
        }
        if preservesCurrentSnapshot == false {
            showJumpToLatest = false
            hasPositionedInitialTimeline = false
            unreadDividerEventID = nil
            timelinePosition = focusedEventID == nil ? .preparing : .focusedEvent
        }
        logTimelineEvent("initial-load-started")
    }

    private func loadTimeline() async {
        await prepareTimelineUpdates()
        stopTimelineUpdates(reason: "session-open")

        let session = RoomTimelineSession(roomID: roomID, service: environment.timeline)
        let previousSession = timelineSession
        await MainActor.run {
            timelineSession = session
        }
        if let previousSession {
            await previousSession.invalidate()
        }

        let feed: RoomTimelineSessionFeed
        var routedThreadRootEventID: String?
        var routeNotice: String?
        if let focusedEventID, focusedEventID.isEmpty == false {
            guard let liveFeed = await session.open(mode: .live) else {
                return
            }
            // Ask Core where the event lives before choosing a provider.
            let route = await environment.timeline.resolveEventRoute(roomID: roomID, eventID: focusedEventID)
            switch RoomTimelineFocusPolicy.eventRouteDecision(
                focusedEventID: focusedEventID,
                route: route,
                liveItems: timelineItems(from: liveFeed.initialOutcome)
            ) {
            case let .room(liveMode?):
                logTimelineEvent("event-route-provider", fields: ["provider": "live"])
                feed = liveFeed.presenting(mode: liveMode)
            case .room(.none):
                guard let focusedFeed = await session.open(mode: .focused(eventID: focusedEventID)) else {
                    return
                }
                feed = focusedFeed
            case let .thread(rootEventID, roomMode):
                logTimelineEvent("event-route-provider", fields: ["provider": "live", "route": "thread"])
                feed = liveFeed.presenting(mode: roomMode)
                routedThreadRootEventID = rootEventID
            case let .unavailable(notice):
                logTimelineEvent("event-route-provider", fields: ["provider": "live", "route": "unavailable"])
                feed = liveFeed
                routeNotice = notice
            }
        } else {
            guard let liveFeed = await session.open(mode: .live) else {
                return
            }
            let hasUnreadMessages = environment.roomList.hasUnreadMessages(roomID: roomID)
            let fullyReadEventID = await environment.readMarkers.fullyReadEventID(roomID: roomID)
            let initialItems = timelineItems(from: liveFeed.initialOutcome)
            pendingLastReadEventID = RoomTimelineJumpLastReadPolicy.pendingMarker(
                fullyReadEventID: fullyReadEventID,
                initialEventIDs: initialItems.compactMap(\.serverEventID),
                hasUnreadMessages: hasUnreadMessages
            )
            let initialMode = RoomTimelineFocusPolicy.initialMode(
                focusedEventID: nil,
                hasUnreadMessages: hasUnreadMessages,
                fullyReadEventID: fullyReadEventID,
                liveItems: timelineItems(from: liveFeed.initialOutcome)
            )
            // The unread marker is already inside this bounded live snapshot.
            // Reuse its provider and stream so the viewport does not remount.
            feed = liveFeed.presenting(mode: initialMode)
        }

        guard Task.isCancelled == false,
              await MainActor.run(body: { timelineSession === session })
        else {
            await session.invalidate()
            return
        }

        let routedThread = routedThreadRootEventID
        let notice = routeNotice
        await MainActor.run {
            applySessionFeed(feed)
            loadedTimelineTaskID = timelineTaskID
            // A retry reloads the room; the routed thread or notice is shown once.
            guard let focusedEventID, handledEventRouteID != focusedEventID else {
                return
            }
            handledEventRouteID = focusedEventID
            if let notice {
                eventRouteNotice = notice
            }
            if let routedThread {
                presentThread(rootEventID: routedThread, rootTitle: nil, focusedEventID: focusedEventID)
            }
        }
    }

    private func timelineItems(from outcome: TimelineLoadOutcome) -> [TimelineItem] {
        guard case let .loaded(items) = outcome else {
            return []
        }
        return items
    }

    private func applySessionFeed(_ feed: RoomTimelineSessionFeed) {
        stopTimelineUpdates(reason: "stream-replaced")
        cancelMarkFullyRead()
        isTimelineBottomVisible = false
        timelineBottomAnchorGeneration = feed.generation
        activeTimelineMode = feed.mode
        timelineProviderIsLive = feed.providerIsLive
        applyTimelineOutcome(feed.initialOutcome)
        // A provider opened at the unread marker places the divider; any
        // other provider (jump to latest, a later page) keeps it in place.
        if case let .unread(markerEventID) = feed.mode {
            placeUnreadDivider(markerEventID: markerEventID)
        }
        if StableScrollAnchoringFeatureFlag.isEnabled {
            enqueueStableInitialCommand(for: feed.mode, generation: feed.generation)
        }
        logTimelineEvent(
            "stream-started",
            fields: ["mode": feed.mode.isLive ? "live" : "focused", "generation": "\(feed.generation)"]
        )
        isTimelineStreamActive = true
        let streamGeneration = feed.generation
        timelineUpdatesTask = Task {
            for await outcome in feed.updates {
                guard Task.isCancelled == false else {
                    return
                }
                await MainActor.run {
                    switch outcome {
                    case let .loaded(items):
                        applyTimelineOutcome(.loaded(items))
                        hasReachedOldestMessages = RoomTimelinePaginationPolicy.reachedOldestAfterUpdate(
                            hasReachedOldestMessages: hasReachedOldestMessages,
                            backwardPagination: currentBackwardPagination
                        )
                    case .empty:
                        timelineAvailability.recordSuccess()
                        if case .loading = state {
                            state = .empty
                            logTimelineEvent("stream-empty-initial")
                        } else {
                            logTimelineEvent("stream-empty-ignored")
                        }
                    case let .failed(failure):
                        if case let .loaded(items, _) = state,
                           RoomTimelineFailurePresentationPolicy.retryMessage(
                               for: failure,
                               preservedItemCount: items.count
                           ) != nil
                        {
                            timelineAvailability.recordFailure(failure, preservingRows: true)
                            logTimelineEvent(
                                "stream-failed-preserved",
                                fields: ["code": failure.diagnosticCode]
                            )
                            return
                        }
                        timelineAvailability.recordFailure(failure, preservingRows: false)
                        state = .failed(failure.userMessage)
                        logTimelineEvent("stream-failed", fields: ["code": failure.diagnosticCode])
                    }
                }
            }
            if Task.isCancelled == false {
                await MainActor.run {
                    logTimelineEvent("stream-ended")
                    if timelineBottomAnchorGeneration == streamGeneration {
                        isTimelineStreamActive = false
                    }
                }
            }
        }
    }

    private func stopTimelineUpdates(reason: String) {
        if timelineUpdatesTask != nil {
            logTimelineEvent("stream-stopped", fields: ["reason": reason])
        }
        timelineUpdatesTask?.cancel()
        timelineUpdatesTask = nil
        isTimelineStreamActive = false
    }

    private var hasPresentedTimeline: Bool {
        switch state {
        case .loaded, .empty:
            return true
        case .idle, .loading, .failed:
            return false
        }
    }

    private var hasFailedTimelineLoad: Bool {
        if case .failed = state {
            return true
        }
        return false
    }

    private func retryFailedTimelineLoad(reason: String) {
        guard hasFailedTimelineLoad else {
            return
        }
        logTimelineEvent("timeline-auto-retry", fields: ["reason": reason])
        state = .loading
        Task {
            await loadTimeline()
        }
    }

    /// The room is back on screen with its window and stream intact: restart
    /// only what stopped when it disappeared.
    private func resumeTimelineAfterReappear() {
        logTimelineEvent("room-reappeared", fields: ["items": "\(loadedTimelineItems.count)"])
        startTypingUpdates()
        startVerificationAutoRetry()
        applyOutgoingQueueToTimeline()
        if timelineProviderIsLive,
           isTimelineBottomVisible,
           let newestEventID = loadedTimelineItems.reversed().compactMap(\.serverEventID).first
        {
            scheduleMarkFullyRead(eventID: newestEventID)
        }
        // A resumed room keeps its composer state. A draft written elsewhere
        // while this screen was covered may have sent its update to nobody.
        resolveSyncedDraft(fetchFresh: true)
    }

    private func startTypingUpdates() {
        stopTypingUpdates()
        typingUpdatesTask = Task {
            for await userIDs in environment.timeline.typingUsers(roomID: roomID) {
                guard Task.isCancelled == false else {
                    return
                }
                let visibleUserIDs = Array(Set(userIDs.filter { $0 != currentUserID })).sorted()
                await MainActor.run {
                    typingUserIDs = visibleUserIDs
                }
            }
        }
    }

    private func stopTypingUpdates() {
        typingUpdatesTask?.cancel()
        typingUpdatesTask = nil
        typingUserIDs = []
    }

    /// Room status over the shared session status: `session` from a store
    /// update, or the store's (recent or single-flight) read.
    private func loadCryptoStatus(session: SessionCryptoStatus? = nil) async -> RoomCryptoStatus {
        let traceID = PerformanceTrace.begin("LoadCryptoStatus")
        defer { PerformanceTrace.end("LoadCryptoStatus", id: traceID) }
        let expectedTimelineTaskID = timelineTaskID
        let sessionStatus: SessionCryptoStatus
        if let session {
            sessionStatus = session
        } else {
            sessionStatus = await environment.sessionCrypto.read()
        }
        let status = await environment.crypto.roomStatus(roomID: roomID, session: sessionStatus)
        await MainActor.run {
            guard !Task.isCancelled, expectedTimelineTaskID == timelineTaskID else { return }
            cryptoStatus = status
        }
        return status
    }

    private func loadOwnAvatarURL(
        expectedTimelineTaskID: String,
        expectedUserID: String
    ) async {
        let profile = await environment.matrix.ownProfile()
        guard Task.isCancelled == false else {
            return
        }
        let resolvedAvatarURL = SharedCoreTimelineRows.senderAvatarURL(profile?.avatarURL)
        await MainActor.run {
            guard RoomTimelineOwnAvatarPolicy.mayInstall(
                profileUserID: profile?.userID,
                expectedUserID: expectedUserID,
                expectedTimelineTaskID: expectedTimelineTaskID,
                currentTimelineTaskID: timelineTaskID,
                isCancelled: Task.isCancelled
            ), currentUserID == expectedUserID
            else {
                return
            }
            ownAvatarURL = resolvedAvatarURL
            if let resolvedAvatarURL {
                environment.outgoingSends.hydrateSenderAvatarURL(
                    senderID: expectedUserID,
                    avatarURL: resolvedAvatarURL
                )
                applyOutgoingQueueToTimeline()
            }
        }
    }

    private func startVerificationAutoRetry() {
        cryptoUpdatesTask?.cancel()
        cryptoUpdatesTask = nil
        guard RoomCryptoObservationPolicy.needsSessionUpdates(cryptoStatus.observing(loadedTimelineItems)) else {
            return
        }
        let expectedTimelineTaskID = timelineTaskID
        cryptoUpdatesTask = Task {
            // The shared store's updates carry verification and recovery
            // changes. Subscribe before reading so completion cannot be lost
            // during a read; the store publishes only real changes.
            let updates = environment.sessionCrypto.updates()
            for await session in updates {
                guard !Task.isCancelled, expectedTimelineTaskID == timelineTaskID else { return }
                let previousStatus = cryptoStatus
                let status = await loadCryptoStatus(session: session)
                guard !Task.isCancelled, expectedTimelineTaskID == timelineTaskID else { return }
                if status != previousStatus { isCryptoBannerDismissed = false }
                let observed = status.observing(loadedTimelineItems)
                if observed.shouldRetryAfterVerification(previous: previousStatus) {
                    _ = await environment.crypto.retryDecryption(roomID: roomID)
                }
                // Retrying after verification is the purpose; once verified,
                // stop holding the session-wide subscription for this room.
                guard RoomCryptoObservationPolicy.needsSessionUpdates(observed) else { return }
            }
        }
    }

    private func retryDecryption() {
        Task {
            let result = await environment.crypto.retryDecryption(roomID: roomID)
            _ = await loadCryptoStatus()
            await MainActor.run {
                cryptoActionMessage = result.message
            }
        }
    }

    private func shouldShowCryptoBanner(items: [TimelineItem]) -> Bool {
        !isCryptoBannerDismissed && cryptoStatus.observing(items).needsCryptoActionBanner
    }

    private func sendMessage(body rawBody: String) {
        let trimmed = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let drafts = attachmentDrafts
        guard ComposerAttachmentDraftList.canBeginSend(
            isSending: isSendingMessage,
            text: trimmed,
            drafts: drafts
        ) else {
            if isSendingMessage == false {
                sendError = MessageSendError.emptyMessage.localizedDescription
            }
            return
        }

        let proposedIntent = ComposerEditFlow.sendIntent(
            body: rawBody,
            replyToEventID: replyTarget?.eventID,
            threadRootEventID: replyTarget?.threadRootEventID,
            session: editSession
        )
        let transaction = ComposerAttachmentSendTransaction.reusableOrNew(
            existing: attachmentSendTransaction,
            drafts: drafts,
            body: rawBody,
            proposedIntent: proposedIntent
        )
        let composerIntent = transaction.intent
        guard composerIntent.requiresStandaloneTextSend == false
            || trimmed.isEmpty == false
        else {
            sendError = MessageSendError.emptyMessage.localizedDescription
            return
        }

        sendError = nil
        isSendingMessage = true
        // Reply/edit intent belongs to the send gesture, not to mutable composer
        // state after an asynchronous upload has started. A partial retry also
        // retains this identity unless the user explicitly changes/cancels the
        // relation, which starts a new transaction.
        let plan = transaction.steps
        if drafts.isEmpty {
            attachmentSendTransaction = nil
            Task {
                await performSend(composerIntent, sentText: rawBody)
                await MainActor.run {
                    isSendingMessage = false
                }
            }
            return
        }
        attachmentSendTransaction = transaction

        Task {
            let signpostID = PerformanceTrace.begin("ComposerAttachmentDraftSend")
            defer {
                PerformanceTrace.end("ComposerAttachmentDraftSend", id: signpostID)
            }
            let uploaded = await ComposerAttachmentSend.uploadAll(
                drafts,
                steps: plan,
                roomID: roomID,
                replyToEventID: composerIntent.replyToEventID,
                threadRootEventID: composerIntent.threadRootEventID,
                uploader: environment.mediaUploader,
                onState: { state in
                    uploadState = state
                },
                onUploaded: { draft, item in
                    attachmentDrafts = ComposerAttachmentDraftList.remove(id: draft.id, from: attachmentDrafts)
                    if let activeTransaction = attachmentSendTransaction {
                        attachmentSendTransaction = activeTransaction.removingAttachment(id: draft.id)
                    }
                    appendAcknowledgedUpload(item)
                }
            )
            if uploaded {
                await MainActor.run {
                    attachmentSendTransaction = nil
                }
                if let trailingText = ComposerAttachmentSendPlan.trailingText(in: plan) {
                    await performSend(composerIntent.replacingBody(with: trailingText), sentText: rawBody)
                } else {
                    await MainActor.run {
                        uploadState = .idle
                        finishComposerSend(sentText: rawBody, persisting: true)
                        completeComposerRelation()
                        if StableScrollAnchoringFeatureFlag.isEnabled {
                            followLatestAfterSend()
                        } else {
                            sendLatestRequest &+= 1
                        }
                    }
                }
            }
            await MainActor.run {
                isSendingMessage = false
            }
        }
    }

    private func retryFailedMessage(_ item: TimelineItem) {
        guard item.isLocalPending else {
            // An SDK local echo: Core retries the same request (unwedge or
            // wake the room queue); it never sends a second event.
            sendError = nil
            Task {
                let retried = await environment.outgoingSends.retryLocalEcho(item, roomID: roomID)
                await MainActor.run {
                    if retried == false {
                        sendError = MessageSendError.failed.localizedDescription
                        SynaraHaptics.trigger(.warning)
                    }
                }
            }
            return
        }
        guard let queued = environment.outgoingSends.retry(
            item,
            roomID: roomID,
            senderID: currentUserID
        ) else {
            return
        }

        registerSendAnimation(for: queued.id, isRetry: true)
        sendError = nil
        applyOutgoingQueueToTimeline()
        Task {
            await transmitOutgoing(id: queued.id)
        }
    }

    /// Discard an unsent own message: a pending row Core never accepted, or
    /// an SDK local echo (Core aborts it in the send queue).
    private func discardFailedMessage(_ item: TimelineItem) {
        sendError = nil
        Task {
            let discarded = await environment.outgoingSends.discard(item, roomID: roomID)
            await MainActor.run {
                switch discarded {
                case .some(true):
                    removeDiscardedRow(item)
                case .some(false):
                    // Already sent: the row becomes the sent message.
                    break
                case .none:
                    sendError = String(localized: "The unsent message could not be discarded.")
                    SynaraHaptics.trigger(.warning)
                }
            }
        }
    }

    /// The SDK removes a discarded echo with its next timeline update; drop
    /// the row now so it does not linger as Failed.
    private func removeDiscardedRow(_ item: TimelineItem) {
        guard case let .loaded(items, isPaginating) = state else {
            return
        }
        state = .loaded(items.filter { $0.id != item.id }, isPaginating: isPaginating)
    }

    /// `sentText` is the composer text when the send began; only that is
    /// cleared once the send is accepted.
    @MainActor

    /// The draft as other devices get it: picked mentions become the
    /// matrix.to links the send would make, so they stay mentions there.
    private func syncedDraftMarkdown(_ text: String) -> String {
        ComposerMentions.resolve(text, mentions: composerMentions, currentUserID: currentUserID).markdown
    }
    private func performSend(
        body rawBody: String,
        replyToEventID: String?,
        threadRootEventID: String?,
        editEventID: String?,
        retrying failedItem: TimelineItem? = nil,
        sentText: String,
        command: SynaraCommandMessage? = nil
    ) async {
        let draftBody = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let outgoing = command.map {
            ComposerOutgoingText.command($0, mentions: composerMentions, currentUserID: currentUserID)
        } ?? ComposerOutgoingText.message(draftBody, mentions: composerMentions, currentUserID: currentUserID)
        guard (command == nil ? draftBody : outgoing.body)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        else {
            sendError = MessageSendError.emptyMessage.localizedDescription
            return
        }
        let formattedBody = outgoing.formattedBody
        let body = outgoing.body
        let mentionUserIDs = outgoing.mentionUserIDs
        composerMentions = []

        let request = MessageSendRequest(
            roomID: roomID,
            body: body,
            formattedBody: formattedBody,
            replyToEventID: replyToEventID,
            editEventID: editEventID,
            threadRootEventID: threadRootEventID,
            mentionUserIDs: mentionUserIDs,
            msgType: outgoing.msgType
        )
        let isEditing = request.editEventID != nil

        if isEditing {
            do {
                let signpostID = PerformanceTrace.begin("MessageSend")
                defer {
                    PerformanceTrace.end("MessageSend", id: signpostID)
                }
                let item = try await environment.messageSender.send(request)
                replace(item)
                finishComposerSend(sentText: sentText, persisting: true)
                completeComposerRelation()
                sendError = nil
            } catch {
                sendError = MessageSendError.failed.localizedDescription
                SynaraHaptics.trigger(.warning)
            }
            return
        }

        // The message is written to the durable outbox and the draft cleared
        // in one write, then handed to Core at once (whatever the sync state).
        let clientTransactionID = OutgoingQueuedMessage.newClientTransactionID()
        let queued = environment.outgoingSends.enqueue(
            localID: failedItem?.id ?? "$pending-\(clientTransactionID)",
            clientTransactionID: clientTransactionID,
            roomID: roomID,
            body: body,
            formattedBody: request.formattedBody,
            replyToEventID: replyToEventID,
            threadRootEventID: threadRootEventID,
            senderID: currentUserID,
            senderAvatarURL: ownAvatarURL,
            timestamp: failedItem?.timestamp ?? Date(),
            clearingDraft: true,
            mentionUserIDs: mentionUserIDs,
            msgType: outgoing.msgType
        )
        registerSendAnimation(for: queued.id, isRetry: failedItem != nil)
        applyOutgoingQueueToTimeline()
        if StableScrollAnchoringFeatureFlag.isEnabled {
            followLatestAfterSend()
        } else {
            sendLatestRequest &+= 1
        }

        // The outbox write above already cleared the stored draft.
        finishComposerSend(sentText: sentText, persisting: false)
        completeComposerRelation()
        sendError = nil

        Task {
            await transmitOutgoing(id: queued.id)
        }
    }

    private func transmitOutgoing(id: String) async {
        let signpostID = PerformanceTrace.begin("MessageSend")
        defer {
            PerformanceTrace.end("MessageSend", id: signpostID)
        }
        await environment.outgoingSends.flush()
        await MainActor.run {
            applyOutgoingQueueToTimeline()
            guard let status = environment.outgoingSends.queue.item(id: id)?.deliveryStatus else {
                return
            }
            switch status {
            case .sent:
                sendError = nil
                if SynaraLaunchEnvironment.isUITest,
                   case let .loaded(items, _) = state,
                   let confirmed = items.first(where: { $0.id == id })
                {
                    reconcilePendingSend(localID: id, confirmed: confirmed.withDeliveryStatus(nil))
                }
            case .failed:
                SynaraHaptics.trigger(.warning)
            case .queued, .sending:
                sendError = nil
            }
        }
    }

    private func applyOutgoingQueueToTimeline() {
        let pendingItems = environment.outgoingSends.queue.timelineItems(in: roomID, threadRootEventID: nil)
        switch OutgoingQueueTimelineMerge.applying(
            pendingItems: pendingItems,
            to: outgoingQueuePresentation
        ) {
        case let .loaded(items, isPaginating):
            state = .loaded(items, isPaginating: isPaginating)
        case .idle, .loading, .empty, .failed:
            break
        }
    }

    private var outgoingQueuePresentation: OutgoingQueueTimelineMerge.Presentation {
        switch state {
        case .idle:
            return .idle
        case .loading:
            return .loading
        case .empty:
            return .empty
        case .failed(_):
            return .failed
        case let .loaded(items, isPaginating):
            return .loaded(items, isPaginating: isPaginating)
        }
    }

    private func reconcilePendingSend(localID: String, confirmed: TimelineItem) {
        guard case let .loaded(items, isPaginating) = state else {
            return
        }

        let withoutPending = items.filter { $0.id != localID }
        if withoutPending.contains(where: { $0.eventID == confirmed.eventID }) {
            state = .loaded(withoutPending, isPaginating: isPaginating)
            return
        }

        state = .loaded(withoutPending + [confirmed], isPaginating: isPaginating)
    }

    private func draftMockMedia(source: MediaUploadSource) {
        let draft: ComposerAttachmentDraft
        switch source {
        case .photoLibrary:
            draft = ComposerAttachmentDraft(
                displayName: "synara-upload.jpg",
                mimeType: "image/jpeg",
                data: Data("Synara test image".utf8),
                source: source
            )
        case .file:
            draft = ComposerAttachmentDraft(
                displayName: "synara-upload.pdf",
                mimeType: "application/pdf",
                data: Data("Synara test file".utf8),
                source: source
            )
        case .camera:
            draft = ComposerAttachmentDraft(
                displayName: "synara-camera.jpg",
                mimeType: "image/jpeg",
                data: Data("Synara test camera image".utf8),
                source: source
            )
        case .voice:
            draft = ComposerAttachmentDraft(
                displayName: "voice-message.ogg",
                mimeType: "audio/ogg",
                data: Data("Synara test voice".utf8),
                source: source
            )
        }
        applyIncomingDrafts([draft])
    }

    private func sendVoiceClip(_ clip: RecordedVoiceClip, mentionUserIDs: [String]) {
        guard isSendingMessage == false else { return }
        sendError = nil
        isSendingMessage = true
        let replyID = replyTarget?.eventID
        let threadRootID = replyTarget?.threadRootEventID
        let request = MediaUploadRequest(
            roomID: roomID,
            source: .voice,
            displayName: clip.filename,
            data: clip.data,
            mimeType: clip.mimeType,
            replyToEventID: replyID,
            threadRootEventID: threadRootID,
            transactionID: "synara-voice-\(UUID().uuidString)",
            mentionUserIDs: mentionUserIDs.isEmpty ? nil : mentionUserIDs,
            isVoiceMessage: true,
            voiceDurationMilliseconds: clip.durationMilliseconds,
            voiceWaveform: clip.waveform
        )
        Task {
            await MainActor.run {
                uploadState = .uploading(progress: 0.35)
            }
            let result = await environment.mediaUploader.upload(request)
            await MainActor.run {
                switch result {
                case let .uploaded(item):
                    appendAcknowledgedUpload(item)
                    uploadState = .idle
                    completeComposerRelation()
                case let .failed(message):
                    uploadState = .failed(message)
                    SynaraHaptics.trigger(.warning)
                case .idle, .uploading:
                    uploadState = result
                }
                isSendingMessage = false
            }
        }
    }

    private func makeLiveVoiceDelegateHandler() -> @MainActor (LiveVoiceDelegateCall) async -> LiveVoiceDelegateResult {
        let env = environment
        let ownUserID = currentUserID
        return { call in
            let targetRoomID = call.roomID
            let threadRootEventID = LiveVoiceService.shared.activeThreadRoot(for: targetRoomID)
            let body: String
            switch call.kind {
            case .cancel:
                body = "/stop"
            case .interrupt:
                let trimmed = call.body.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.isEmpty == false else {
                    return LiveVoiceDelegateResult(accepted: false, summary: String(localized: "Could not send delegated task."))
                }
                body = "/steer \(trimmed)"
            case .task:
                let trimmed = call.body.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.isEmpty == false else {
                    return LiveVoiceDelegateResult(accepted: false, summary: String(localized: "Could not send delegated task."))
                }
                body = trimmed
            }

            var mentionUserIDs: [String] = []
            if call.kind != .cancel,
               let prefs = try? await env.matrix.agentNotificationPreferences(),
               prefs.agentUserIDs.isEmpty == false {
                let members = await env.roomManagement.roomDetails(roomID: targetRoomID)?.members ?? []
                let joinedMemberIDs = members
                    .filter { $0.membership == .join }
                    .map(\.userID)
                let isDirectRoom = joinedMemberIDs.isEmpty == false && joinedMemberIDs.count <= 2
                mentionUserIDs = VoiceMessageLogic.resolveMentionUserIDs(
                    isDirect: isDirectRoom,
                    roomMemberIDs: joinedMemberIDs,
                    agentUserIDs: prefs.agentUserIDs,
                    currentUserID: ownUserID,
                    selectedAgentID: RoomVoiceCoordinator.shared.selectedAgentByRoom[targetRoomID]
                )
            }

            let request = MessageSendRequest(
                roomID: targetRoomID,
                body: body,
                replyToEventID: nil,
                editEventID: nil,
                threadRootEventID: threadRootEventID,
                mentionUserIDs: mentionUserIDs.isEmpty ? nil : mentionUserIDs
            )
            do {
                _ = try await env.messageSender.send(request)
                SynaraHaptics.trigger(.success)
                let summary = call.kind == .cancel
                    ? String(localized: "Sent stop request to room.")
                    : String(localized: "Sent task to room.")
                return LiveVoiceDelegateResult(accepted: true, summary: summary)
            } catch {
                SynaraHaptics.trigger(.warning)
                return LiveVoiceDelegateResult(accepted: false, summary: String(localized: "Could not send delegated task."))
            }
        }
    }

    private func voiceSummaryAction(for item: TimelineItem) -> (() -> Void)? {
        guard LiveVoiceSettings.isConfigured(in: environment.settings),
              let copyPayload = TimelineMessageCopy.payload(for: item) else {
            return nil
        }
        let senderName = item.senderProfileDisplayName
        let settings = environment.settings
        let targetRoomID = roomID
        return {
            Task {
                await LiveVoiceService.shared.summarizeMessage(
                    copyPayload.plainText,
                    senderName: senderName,
                    in: targetRoomID,
                    settings: settings
                )
            }
        }
    }

    private var isLiveVoiceAutoSpeakActive: Bool {
        liveVoice.state == .connected
            && liveVoice.activeRoomID == roomID
            && liveVoice.activeMode == .delegation
            && LiveVoiceSettings.autoSpeakAgentReplies(in: environment.settings)
    }

    private func syncLiveVoiceAutoSpeakState() {
        guard isLiveVoiceAutoSpeakActive else {
            liveVoiceAutoSpeakSeeded = false
            liveVoiceAutoSpeakBaseline = nil
            liveVoiceAutoSpeakSeenIDs.removeAll()
            return
        }
        if liveVoiceAutoSpeakSeeded == false {
            liveVoiceAutoSpeakSeeded = true
            var latestTs: Date?
            for item in loadedTimelineItems {
                liveVoiceAutoSpeakSeenIDs.insert(item.serverEventID ?? item.eventID)
                if let current = latestTs {
                    if item.timestamp > current { latestTs = item.timestamp }
                } else {
                    latestTs = item.timestamp
                }
            }
            liveVoiceAutoSpeakBaseline = latestTs ?? Date()
        }
        let matrix = environment.matrix
        Task {
            if let prefs = try? await matrix.agentNotificationPreferences() {
                await MainActor.run {
                    liveVoiceConfiguredAgentIDs = prefs.agentUserIDs
                }
            }
        }
    }

    private func processLiveVoiceAutoSpeakItems() {
        guard isLiveVoiceAutoSpeakActive else { return }
        if liveVoiceAutoSpeakSeeded == false {
            syncLiveVoiceAutoSpeakState()
            return
        }
        let baseline = liveVoiceAutoSpeakBaseline ?? Date()
        let isDirectRoom = roomSummary?.kind == .directMessage
        let updates = LiveVoiceAutoSpeakLogic.selectUpdates(
            items: loadedTimelineItems,
            seenEventIDs: &liveVoiceAutoSpeakSeenIDs,
            baselineTimestamp: baseline,
            ownUserID: currentUserID,
            configuredAgentIDs: liveVoiceConfiguredAgentIDs,
            isDirect: isDirectRoom
        )
        let targetRoomID = roomID
        for update in updates {
            Task {
                _ = await LiveVoiceService.shared.sendToolUpdate(
                    roomID: targetRoomID,
                    kind: update.kind,
                    text: update.text,
                    senderName: update.senderName
                )
            }
        }
    }

    private func draftPickedFile(_ url: URL) {
        switch ComposerAttachmentDraftList.draft(fromFileURL: url) {
        case let .success(draft):
            applyIncomingDrafts([draft])
        case let .failure(rejection):
            uploadState = .failed(ComposerAttachmentDraftList.userMessage(for: rejection))
        }
    }

    #if canImport(UIKit)
        private func draftCameraImage(_ image: UIImage) {
            guard let data = MediaAttachmentSupport.jpegData(from: image) else {
                uploadState = .failed(String(localized: "Attachment could not be loaded. Try again."))
                return
            }
            applyIncomingDrafts([
                ComposerAttachmentDraft(
                    displayName: "synara-camera.jpg",
                    mimeType: "image/jpeg",
                    data: data,
                    source: .camera
                )
            ])
        }

        private func draftPastedImages(_ images: [UIImage]) {
            var incoming: [ComposerAttachmentDraft] = []
            incoming.reserveCapacity(images.count)
            for (index, image) in images.enumerated() {
                guard let data = MediaAttachmentSupport.jpegData(from: image) else {
                    continue
                }
                let displayName = images.count == 1 ? "synara-paste.jpg" : "synara-paste-\(index + 1).jpg"
                incoming.append(
                    ComposerAttachmentDraft(
                        displayName: displayName,
                        mimeType: "image/jpeg",
                        data: data,
                        source: .photoLibrary
                    )
                )
            }
            if incoming.isEmpty {
                uploadState = .failed(String(localized: "Attachment could not be loaded. Try again."))
                return
            }
            applyIncomingDrafts(incoming)
        }
    #endif

    private func draftPickedPhotos(_ items: [PhotosPickerItem]) {
        guard items.isEmpty == false else {
            return
        }
        Task {
            var incoming: [ComposerAttachmentDraft] = []
            var loadFailed = false
            incoming.reserveCapacity(items.count)
            for item in items {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self), data.isEmpty == false else {
                        loadFailed = true
                        continue
                    }
                    let contentType = item.supportedContentTypes.first
                    incoming.append(
                        ComposerAttachmentDraft(
                            displayName: "synara-photo.\(contentType?.preferredFilenameExtension ?? "jpg")",
                            mimeType: contentType?.preferredMIMEType ?? "image/jpeg",
                            data: data,
                            source: .photoLibrary
                        )
                    )
                } catch {
                    loadFailed = true
                }
            }
            await MainActor.run {
                selectedPhotos = []
                applyIncomingDrafts(incoming)
                if incoming.isEmpty, loadFailed {
                    uploadState = .failed(String(localized: "Attachment could not be loaded. Try again."))
                }
            }
        }
    }

    private func applyIncomingDrafts(_ incoming: [ComposerAttachmentDraft]) {
        guard isSendingMessage == false else {
            return
        }
        let outcome = ComposerAttachmentDraftList.appending(incoming, to: attachmentDrafts)
        attachmentDrafts = outcome.drafts
        if let rejection = outcome.rejection {
            uploadState = .failed(ComposerAttachmentDraftList.userMessage(for: rejection))
        } else if incoming.isEmpty == false {
            uploadState = .idle
        }
    }

    private func loadOlderTimelineIfNeeded(anchorItem: TimelineItem, index: Int, items: [TimelineItem]) {
        let isPaginating: Bool
        if case let .loaded(_, currentIsPaginating) = state {
            isPaginating = currentIsPaginating
        } else {
            isPaginating = false
        }

        guard RoomTimelinePaginationPolicy.shouldLoadOlderHistory(
            rowIndex: index,
            topThreshold: Self.olderPaginationTopThreshold,
            hasUserInteractedWithTimeline: hasUserInteractedWithTimeline,
            hasPositionedInitialTimeline: hasPositionedInitialTimeline,
            isJumpingToLatest: isJumpingToLatest,
            isPaginating: isPaginating,
            hasReachedOldestMessages: hasReachedOldestMessages
        ),
            let oldestEventID = items.first?.eventID
        else {
            return
        }
        loadOlderTimeline(before: oldestEventID, scrollAnchorID: anchorItem.eventID)
    }

    @discardableResult
    private func loadOlderTimeline(
        before eventID: String?,
        scrollAnchorID: String? = nil,
        isFillingShortContent: Bool = false
    ) -> Bool {
        guard let eventID,
              hasReachedOldestMessages == false,
              case .loaded(let items, false) = state
        else {
            return false
        }

        guard RoomTimelinePaginationPolicy.shouldLoadOlderHistory(
            rowIndex: 0,
            topThreshold: Self.olderPaginationTopThreshold,
            hasUserInteractedWithTimeline: hasUserInteractedWithTimeline,
            hasPositionedInitialTimeline: hasPositionedInitialTimeline,
            isJumpingToLatest: isJumpingToLatest,
            isPaginating: false,
            hasReachedOldestMessages: hasReachedOldestMessages,
            isFillingShortContent: isFillingShortContent,
            backwardPagination: currentBackwardPagination
        ) else {
            return false
        }

        let now = Date()
        guard now.timeIntervalSince(lastOlderPaginationAt) >= Self.olderPaginationDebounceInterval else {
            return false
        }
        lastOlderPaginationAt = now

        if let scrollAnchorID {
            paginationScrollAnchorID = scrollAnchorID
        }

        // Filling short content is not the user leaving the live tail.
        if isFillingShortContent == false {
            timelinePosition = .readingHistory
        }
        logTimelineEvent(
            "pagination-started",
            fields: ["rendered": "\(items.count)", "fill": "\(isFillingShortContent)"]
        )
        state = .loaded(items, isPaginating: true)
        Task {
            let signpostID = PerformanceTrace.begin("TimelineLoadOlder")
            defer {
                PerformanceTrace.end("TimelineLoadOlder", id: signpostID)
            }
            guard let timelineSession,
                  let outcome = await timelineSession.loadOlder(before: eventID)
            else {
                await MainActor.run {
                    state = .loaded(loadedTimelineItems.isEmpty ? items : loadedTimelineItems, isPaginating: false)
                    paginationScrollAnchorID = nil
                    olderPaginationCompletions &+= 1
                }
                return
            }
            await MainActor.run {
                olderPaginationCompletions &+= 1
                let currentItems = loadedTimelineItems.isEmpty ? items : loadedTimelineItems
                switch outcome {
                case let .loaded(windowItems):
                    // The live provider stays live: the page is the same SDK
                    // timeline growing older, and its update stream keeps
                    // applying new messages, edits and receipts while the
                    // viewport restores the visible anchor.
                    timelineAvailability.recordSuccess()
                    let currentServerIDs = Set(currentItems.filter { $0.isLocalPending == false }.map(\.eventID))
                    let addedCount = windowItems.reduce(into: 0) { count, item in
                        if currentServerIDs.contains(item.eventID) == false {
                            count += 1
                        }
                    }
                    let merged = mergeTimelineItems(windowItems, isPaginating: false)
                    state = .loaded(merged, isPaginating: false)
                    logTimelineEvent(
                        "pagination-completed",
                        fields: ["added": "\(addedCount)", "rendered": "\(merged.count)"]
                    )
                case .empty:
                    timelineAvailability.recordSuccess()
                    hasReachedOldestMessages = true
                    paginationScrollAnchorID = nil
                    state = .loaded(currentItems, isPaginating: false)
                    logTimelineEvent("pagination-reached-start")
                case let .failed(failure):
                    paginationScrollAnchorID = nil
                    state = .loaded(currentItems, isPaginating: false)
                    timelineAvailability.recordFailure(failure, preservingRows: true)
                    logTimelineEvent("pagination-failed", fields: ["code": failure.diagnosticCode])
                }
            }
        }
        return true
    }

    private func scheduleMarkFullyRead(eventID visibleEventID: String) {
        guard let tail = loadedTimelineItems.last(where: { $0.serverEventID != nil }),
              tail.serverEventID == visibleEventID else { return }
        let eventID = tail.readReceiptEventID ?? visibleEventID
        guard RoomTimelineReadAcknowledgementPolicy.shouldSchedule(
            isApplicationActive: isReadSceneActive
                && UIApplication.shared.applicationState == .active,
            allowsReadReceipts: SynaraSharedConstants.boolSetting(
                SynaraSharedConstants.hideActivityKey
            ) == false,
            isLive: timelineProviderIsLive,
            isConfirmedPinned: isTimelineBottomVisible,
            isJumpingToLatest: isJumpingToLatest,
            isUserInteracting: isUserDraggingTimeline,
            eventID: eventID,
            lastMarkedEventID: lastMarkedFullyReadEventID
        ) else {
            return
        }

        guard MatrixServerEventIDPolicy.canAcknowledge(eventID) else {
            return
        }

        readMarkerQueue.enqueue(
            RoomTimelineReadObservation(visibleEventID: visibleEventID, receiptEventID: eventID),
            now: Date()
        )
        guard markFullyReadTask == nil else {
            return
        }

        let firstQueuedAt = readMarkerQueue.firstQueuedAt ?? Date()
        let delay = RoomTimelineReadMarkerQueuePolicy.delayNanoseconds(
            firstQueuedAt: firstQueuedAt,
            now: Date(),
            debounceNanoseconds: Self.markFullyReadDelayNanoseconds,
            maximumLatencyNanoseconds: Self.markFullyReadMaximumLatencyNanoseconds
        )
        markFullyReadTaskGeneration &+= 1
        let installedGeneration = markFullyReadTaskGeneration

        markFullyReadTask = Task {
            try? await Task.sleep(nanoseconds: delay)
            guard Task.isCancelled == false,
                  isReadSceneActive,
                  UIApplication.shared.applicationState == .active,
                  SynaraSharedConstants.boolSetting(
                      SynaraSharedConstants.hideActivityKey
                  ) == false,
                  timelineProviderIsLive,
                  isTimelineBottomVisible,
                  isJumpingToLatest == false,
                  isUserDraggingTimeline == false,
                  readMarkerQueue.pending != nil
            else {
                await MainActor.run {
                    clearMarkFullyReadTask(ifGenerationMatches: installedGeneration)
                }
                return
            }

            guard let observation = readMarkerQueue.dequeue() else {
                await MainActor.run {
                    clearMarkFullyReadTask(ifGenerationMatches: installedGeneration)
                }
                return
            }
            let didAcknowledge = await environment.readMarkers.markFullyRead(
                roomID: roomID,
                eventID: observation.receiptEventID
            )
            guard Task.isCancelled == false else {
                return
            }

            await MainActor.run {
                guard RoomTimelineReadMarkerTaskPolicy.ownsInstalledTask(
                    installedGeneration: installedGeneration,
                    currentGeneration: markFullyReadTaskGeneration
                ) else {
                    return
                }
                markFullyReadTask = nil
                if didAcknowledge {
                    // The divider stays where it was until the room is left.
                    lastMarkedFullyReadEventID = observation.receiptEventID
                    showJumpToLatest = false
                }
                if let nextObservation = readMarkerQueue.pending {
                    scheduleMarkFullyRead(eventID: nextObservation.visibleEventID)
                }
            }
        }
    }

    private func cancelMarkFullyRead() {
        markFullyReadTaskGeneration &+= 1
        markFullyReadTask?.cancel()
        markFullyReadTask = nil
        readMarkerQueue.clear()
    }

    private func clearMarkFullyReadTask(ifGenerationMatches installedGeneration: UInt64) {
        guard RoomTimelineReadMarkerTaskPolicy.ownsInstalledTask(
            installedGeneration: installedGeneration,
            currentGeneration: markFullyReadTaskGeneration
        ) else {
            return
        }
        markFullyReadTask = nil
    }

    private func jumpToLatest(proxy: ScrollViewProxy, currentItems: [TimelineItem]) {
        guard isJumpingToLatest == false,
              let timelineSession
        else {
            return
        }

        dismissKeyboard()
        isComposerFocused = false
        cancelTimelineScroll()
        cancelMarkFullyRead()
        paginationScrollAnchorID = nil
        hasReachedOldestMessages = false
        hasUserInteractedWithTimeline = false
        isJumpingToLatest = true
        pendingLastReadEventID = nil
        lastReadJumpEventID = nil
        showJumpToLatest = true

        if timelineProviderIsLive {
            isJumpingToLatest = false
            scrollToTimelineBottom(proxy: proxy, animated: true, ignoreComposerFocus: true, reason: "jump-latest-live")
            return
        }

        Task {
            let signpostID = PerformanceTrace.begin("TimelineJumpToLatest")
            defer {
                PerformanceTrace.end("TimelineJumpToLatest", id: signpostID)
            }
            let transition = await timelineSession.transitionToLive()
            await MainActor.run {
                guard self.timelineSession === timelineSession else { return }
                switch transition {
                case let .succeeded(feed):
                    hasPositionedInitialTimeline = true
                    timelinePosition = .placingInitial
                    applySessionFeed(feed)
                    lastRenderedTimelineCount = loadedTimelineItems.count
                    showJumpToLatest = true
                    isJumpingToLatest = false
                    Task { @MainActor in
                        await Task.yield()
                        scrollToTimelineBottom(
                            proxy: proxy,
                            animated: true,
                            ignoreComposerFocus: true,
                            reason: "jump-latest-live-provider"
                        )
                    }
                case .empty:
                    isJumpingToLatest = false
                    showJumpToLatest = true
                    timelineAvailability.recordFailure(
                        TimelineLoadFailure(
                            kind: .temporarilyUnavailable,
                            diagnosticCode: "timeline-jump-latest-empty"
                        ),
                        preservingRows: true
                    )
                    logTimelineEvent("jump-latest-empty-preserved", fields: ["rendered": "\(currentItems.count)"])
                case let .failed(failure):
                    isJumpingToLatest = false
                    showJumpToLatest = true
                    timelineAvailability.recordFailure(failure, preservingRows: true)
                    logTimelineEvent("jump-latest-failed-preserved", fields: ["rendered": "\(currentItems.count)"])
                case .superseded:
                    isJumpingToLatest = false
                    showJumpToLatest = timelineProviderIsLive == false
                    logTimelineEvent("jump-latest-superseded")
                }
            }
        }
    }

    private func jumpToLatestStable(
        currentItems: [TimelineItem],
        dismissComposer: Bool = true,
        animated: Bool = true
    ) {
        guard isJumpingToLatest == false,
              let timelineSession
        else {
            return
        }

        if dismissComposer {
            dismissKeyboard()
            isComposerFocused = false
        }
        cancelTimelineScroll()
        cancelMarkFullyRead()
        paginationScrollAnchorID = nil
        hasReachedOldestMessages = false
        hasUserInteractedWithTimeline = false
        pendingLastReadEventID = nil
        lastReadJumpEventID = nil

        // Already following the live tail: pin the current rows. Remounting
        // would drop local echoes and just-uploaded attachments that the live
        // fixture has not yet projected. Unread/history on a reused live
        // provider still remounts so send returns to newest.
        if RoomTimelineJumpLatestPolicy.shouldPinCurrentLiveWindow(
            providerIsLive: timelineProviderIsLive,
            isLiveMode: activeTimelineMode.isLive,
            isFollowingLive: timelinePosition == .followingLive,
            isConfirmedPinned: isTimelineBottomVisible
        ) {
            showJumpToLatest = false
            enqueueStableViewportCommand(
                .latest(animated: animated),
                generation: timelineBottomAnchorGeneration
            )
            return
        }

        isJumpingToLatest = true
        showJumpToLatest = true

        if timelineProviderIsLive {
            timelinePosition = .placingInitial
            enqueueStableViewportCommand(.latest(animated: animated), generation: timelineBottomAnchorGeneration)
            return
        }

        Task {
            let signpostID = PerformanceTrace.begin("TimelineJumpToLatest")
            defer { PerformanceTrace.end("TimelineJumpToLatest", id: signpostID) }
            let transition = await timelineSession.transitionToLive()
            await MainActor.run {
                guard self.timelineSession === timelineSession else { return }
                switch transition {
                case let .succeeded(feed):
                    hasPositionedInitialTimeline = false
                    timelinePosition = .placingInitial
                    applySessionFeed(feed)
                    enqueueStableViewportCommand(.latest(animated: animated), generation: feed.generation)
                    lastRenderedTimelineCount = loadedTimelineItems.count
                    showJumpToLatest = true
                case .empty:
                    isJumpingToLatest = false
                    showJumpToLatest = true
                    timelineAvailability.recordFailure(
                        TimelineLoadFailure(
                            kind: .temporarilyUnavailable,
                            diagnosticCode: "timeline-jump-latest-empty"
                        ),
                        preservingRows: true
                    )
                    logTimelineEvent("jump-latest-empty-preserved", fields: ["rendered": "\(currentItems.count)"])
                case let .failed(failure):
                    isJumpingToLatest = false
                    showJumpToLatest = true
                    timelineAvailability.recordFailure(failure, preservingRows: true)
                    logTimelineEvent("jump-latest-failed-preserved", fields: ["rendered": "\(currentItems.count)"])
                case .superseded:
                    isJumpingToLatest = false
                    showJumpToLatest = timelineProviderIsLive == false
                    logTimelineEvent("jump-latest-superseded")
                }
            }
        }
    }

    private func followLatestAfterSend() {
        sendFollowLatestTask?.cancel()
        let routeID = stableViewportRouteID
        hasUserInteractedWithTimeline = false
        jumpToLatestStable(currentItems: loadedTimelineItems, dismissComposer: false, animated: false)

        // The keyboard and the local-echo snapshot can settle after the first
        // viewport command. Keep the explicit send-to-latest intent briefly,
        // while letting a user's timeline drag take ownership immediately.
        sendFollowLatestTask = Task { @MainActor in
            for _ in 0 ..< 12 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard Task.isCancelled == false,
                      stableViewportRouteID == routeID,
                      hasUserInteractedWithTimeline == false
                else {
                    return
                }
                if isTimelineBottomVisible == false, isJumpingToLatest == false {
                    jumpToLatestStable(currentItems: loadedTimelineItems, dismissComposer: false, animated: false)
                }
            }
        }
    }

    @ViewBuilder
    private var timelineNavigationRecovery: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            if loadedTimelineItems.count <= 1, hasReachedOldestMessages == false,
               let oldest = loadedTimelineItems.first?.eventID {
                Button("Load older messages") {
                    hasUserInteractedWithTimeline = true
                    hasPositionedInitialTimeline = true
                    _ = loadOlderTimeline(before: oldest, scrollAnchorID: oldest)
                }
                .accessibilityIdentifier("LoadOlderMessages")
            }
        }
        .buttonStyle(.bordered)
        .padding(SynaraSpacing.medium)
    }

    private func jumpToLastRead(eventID: String) {
        guard let timelineSession, lastReadJumpEventID == nil else { return }
        let routeID = stableViewportRouteID
        cancelMarkFullyRead()
        lastReadJumpEventID = eventID
        // The legacy scroll view places a read marker only when a provider opens.
        let isStableViewport = StableScrollAnchoringFeatureFlag.isEnabled
        switch RoomTimelineJumpLastReadPolicy.route(
            markerEventID: eventID,
            providerIsLive: timelineProviderIsLive && isStableViewport,
            loadedServerEventIDs: loadedTimelineItems.compactMap(\.serverEventID)
        ) {
        case .scrollLiveWindow:
            logTimelineEvent("jump-last-read", fields: ["provider": "live"])
            pendingLastReadEventID = nil
            placeUnreadDivider(markerEventID: eventID)
            activeTimelineMode = .unread(markerEventID: eventID)
            timelinePosition = .readingHistory
            enqueueStableViewportCommand(.readMarker(eventID: eventID), generation: timelineBottomAnchorGeneration)
        case .openFocusedWindow:
            logTimelineEvent("jump-last-read", fields: ["provider": "focused"])
            Task {
                // Its own stream key: the live stream keeps running until the
                // focused window is known to hold the marker.
                let result = await timelineSession.switchProvider(
                    to: .unread(markerEventID: eventID),
                    holding: eventID
                )
                await MainActor.run {
                    guard self.timelineSession === timelineSession, stableViewportRouteID == routeID else { return }
                    switch result {
                    case let .switched(feed):
                        pendingLastReadEventID = nil
                        hasPositionedInitialTimeline = false
                        applySessionFeed(feed)
                        if isStableViewport == false {
                            lastReadJumpEventID = nil
                        }
                    case .missing, .failed:
                        lastReadJumpEventID = nil
                        failJumpToLastRead()
                    case .superseded:
                        lastReadJumpEventID = nil
                    }
                }
            }
        }
    }

    /// The last-read message could not be shown: say so and stay on, or
    /// return to, the latest messages. Never a silent no-op.
    private func failJumpToLastRead() {
        logTimelineEvent("jump-last-read-unavailable")
        pendingLastReadEventID = nil
        eventRouteNotice = TimelineEventRouteNotice.lastReadUnavailable
        guard StableScrollAnchoringFeatureFlag.isEnabled else {
            sendLatestRequest &+= 1
            return
        }
        Task { @MainActor in
            await Task.yield()
            jumpToLatestStable(currentItems: loadedTimelineItems, dismissComposer: false)
        }
    }

    /// Pages an event-focused window toward the present when the user
    /// reaches its newest row, and hands over to the live provider once the
    /// window reaches the live tail.
    private func loadNewerTimelineIfNeeded() {
        guard RoomTimelineForwardPaginationPolicy.shouldLoadNewer(
            providerIsLive: timelineProviderIsLive,
            isPinned: isTimelineBottomVisible,
            hasPendingPlacement: stableViewportCommand != nil,
            isJumpingToLatest: isJumpingToLatest,
            isLoadingNewer: isLoadingNewerTimeline
        ),
            hasPositionedInitialTimeline,
            case .loaded = state,
            let timelineSession
        else {
            return
        }
        let now = Date()
        guard now.timeIntervalSince(lastNewerPaginationAt) >= Self.olderPaginationDebounceInterval else {
            return
        }
        lastNewerPaginationAt = now
        isLoadingNewerTimeline = true
        logTimelineEvent("forward-pagination-started", fields: ["rendered": "\(loadedTimelineItems.count)"])
        Task {
            let outcome = await timelineSession.loadNewer()
            await MainActor.run {
                guard self.timelineSession === timelineSession else { return }
                isLoadingNewerTimeline = false
                guard let outcome else { return }
                switch outcome {
                case let .loaded(windowItems):
                    timelineAvailability.recordSuccess()
                    state = .loaded(
                        mergeTimelineItems(windowItems, isPaginating: false),
                        isPaginating: currentTimelineIsPaginating
                    )
                    logTimelineEvent("forward-pagination-completed", fields: ["rendered": "\(loadedTimelineItems.count)"])
                case .empty:
                    logTimelineEvent("forward-pagination-reached-live")
                    if RoomTimelineForwardPaginationPolicy.shouldReturnToLive(
                        outcome: outcome,
                        isPinned: isTimelineBottomVisible,
                        hasUserScrolled: hasUserInteractedWithTimeline
                    ) {
                        if StableScrollAnchoringFeatureFlag.isEnabled {
                            jumpToLatestStable(currentItems: loadedTimelineItems, dismissComposer: false, animated: false)
                        } else {
                            sendLatestRequest &+= 1
                        }
                    }
                case let .failed(failure):
                    timelineAvailability.recordFailure(failure, preservingRows: true)
                    logTimelineEvent("forward-pagination-failed", fields: ["code": failure.diagnosticCode])
                }
            }
        }
    }

    /// Core's backward pagination state for the provider on screen.
    private var currentBackwardPagination: TimelineBackwardPagination {
        environment.timeline.backwardPagination(
            roomID: roomID,
            focusedEventID: timelineProviderFocusedEventID
        )
    }

    private func enqueueStableInitialCommand(for mode: RoomTimelineMode, generation: UInt64) {
        switch mode {
        case .live:
            timelinePosition = .placingInitial
            enqueueStableViewportCommand(.latest(animated: false), generation: generation)
        case let .unread(markerEventID):
            timelinePosition = .readingHistory
            showJumpToLatest = true
            enqueueStableViewportCommand(.readMarker(eventID: markerEventID), generation: generation)
        case let .focused(eventID):
            timelinePosition = .focusedEvent
            showJumpToLatest = true
            enqueueStableViewportCommand(.focused(eventID: eventID, animated: true), generation: generation)
        }
    }

    private func enqueueStableViewportCommand(
        _ kind: StableTimelineViewportCommand.Kind,
        generation: UInt64
    ) {
        stableViewportCommandID &+= 1
        stableViewportCommand = StableTimelineViewportCommand(
            id: stableViewportCommandID,
            routeID: stableViewportRouteID,
            sessionGeneration: generation,
            kind: kind
        )
    }

    private func handleStableBottomPinnedChanged(isPinned: Bool, newestEventID: String?) {
        isTimelineBottomVisible = isPinned
        if isPinned, timelineProviderIsLive == false {
            loadNewerTimelineIfNeeded()
        }
        if isPinned, timelineProviderIsLive {
            guard RoomTimelineJumpLatestPolicy.shouldAdoptLiveFollowOnPin(
                position: timelinePosition,
                hasPendingPlacement: stableViewportCommand != nil,
                isUserDragging: isUserDraggingTimeline
            ) else {
                return
            }
            resumeLivePresentationAtBottom()
            timelinePosition = .followingLive
            showJumpToLatest = false
            if let newestEventID {
                scheduleMarkFullyRead(eventID: newestEventID)
            }
        } else {
            cancelMarkFullyRead()
            if timelineProviderIsLive == false || timelinePosition == .readingHistory {
                showJumpToLatest = loadedTimelineItems.isEmpty == false
            }
        }
    }

    private func handleStableUserInteractionChanged(isInteracting: Bool) {
        isUserDraggingTimeline = isInteracting
        if isInteracting {
            sendFollowLatestTask?.cancel()
            sendFollowLatestTask = nil
            hasUserInteractedWithTimeline = true
            cancelTimelineScroll()
            cancelMarkFullyRead()
            if timelineProviderIsLive {
                timelinePosition = .readingHistory
            }
            return
        }

        timelinePosition = RoomTimelineScrollPolicy.positionAfterUserDrag(
            isBottomVisible: isTimelineBottomVisible,
            focusedEventID: timelineProviderFocusedEventID
        )
        if isTimelineBottomVisible {
            resumeLivePresentationAtBottom()
        }
        showJumpToLatest = timelineProviderIsLive == false || isTimelineBottomVisible == false
        if isTimelineBottomVisible,
           timelineProviderIsLive,
           let newestEventID = loadedTimelineItems.reversed().compactMap(\.serverEventID).first
        {
            scheduleMarkFullyRead(eventID: newestEventID)
        }
    }

    private var timelineProviderFocusedEventID: String? {
        RoomTimelineProviderPresentationPolicy.focusedEventID(
            providerIsLive: timelineProviderIsLive,
            currentMode: activeTimelineMode
        )
    }

    private func resumeLivePresentationAtBottom() {
        if timelineProviderIsLive, let timelineSession {
            // Back on the live tail: later updates may trim the rows above.
            Task { await timelineSession.followLiveTail() }
        }
        let nextMode = RoomTimelineProviderPresentationPolicy.modeWhenPinned(
            providerIsLive: timelineProviderIsLive,
            currentMode: activeTimelineMode
        )
        guard nextMode != activeTimelineMode else {
            return
        }
        // Following the live tail keeps the unread divider where it is.
        activeTimelineMode = nextMode
    }

    private func handleStableCommandCompleted(
        _ command: StableTimelineViewportCommand,
        success: Bool,
        targetEventID: String?
    ) {
        guard stableViewportCommand?.id == command.id else {
            return
        }
        // The viewport only reports failure after its bounded retry budget is
        // exhausted, so either outcome is terminal for this command ID.
        stableViewportCommand = nil
        var shouldRecoverMissingFocus = false

        switch command.kind {
        case .latest:
            isJumpingToLatest = false
            hasPositionedInitialTimeline = true
            if success {
                timelinePosition = .followingLive
                showJumpToLatest = false
            } else {
                timelinePosition = .readingHistory
                showJumpToLatest = RoomTimelineLatestCommandCompletionPolicy.shouldShowRecovery(
                    success: success
                )
            }
        case let .readMarker(eventID):
            hasPositionedInitialTimeline = true
            timelinePosition = .readingHistory
            showJumpToLatest = true
            if lastReadJumpEventID == eventID {
                lastReadJumpEventID = nil
                // A drag interrupting the placement is not a failure; a
                // window without the marker is.
                if success == false,
                   loadedTimelineItems.contains(where: { $0.serverEventID == eventID }) == false
                {
                    failJumpToLastRead()
                }
            } else if success == false {
                pendingLastReadEventID = eventID
            }
        case .focused:
            hasAnchoredEvent = success
            hasPositionedInitialTimeline = true
            timelinePosition = .focusedEvent
            showJumpToLatest = targetEventID != loadedTimelineItems.last?.eventID
            if success == false {
                // The rows loaded but the routed message is not among them (a
                // hidden event, or Core fell back to the live room). Say so
                // rather than reporting the whole timeline unavailable.
                eventRouteNotice = TimelineEventRouteNotice.notShown
                logTimelineEvent("timeline-focused-event-unavailable")
                shouldRecoverMissingFocus = true
            }
        }
        logTimelineEvent(
            "stable-command-completed",
            fields: ["success": "\(success)", "target": targetEventID ?? "none"]
        )
        if shouldRecoverMissingFocus {
            Task { @MainActor in
                await Task.yield()
                jumpToLatestStable(currentItems: loadedTimelineItems)
            }
        }
    }

    private func dismissKeyboard() {
        #if canImport(UIKit)
            ComposerTextInputRegistry.dismissKeyboard()
        #endif
    }

    private func beginReply(_ item: TimelineItem) {
        guard isSendingMessage == false else {
            return
        }
        attachmentSendTransaction = nil
        if editSession != nil {
            cancelEdit(restoreDraft: true)
        }
        replyTarget = ComposerRelationTarget(
            item: item,
            kind: .reply,
            currentUserID: currentUserID
        )
    }

    /// Scrolls to a message (a reply's original, a search result): a loaded
    /// row scrolls in place; anything else opens the room at that event.
    private func focusMessage(eventID: String) {
        guard eventID.isEmpty == false else { return }
        let isLoaded = loadedTimelineItems.contains { $0.eventID == eventID || $0.serverEventID == eventID }
        if isLoaded, StableScrollAnchoringFeatureFlag.isEnabled {
            timelinePosition = .focusedEvent
            showJumpToLatest = true
            enqueueStableViewportCommand(
                .focused(eventID: eventID, animated: accessibilityReduceMotion == false),
                generation: timelineBottomAnchorGeneration
            )
            return
        }
        environment.router.route(to: .room(id: roomID, eventID: eventID, title: displayRoomTitle))
    }

    /// The "beginning of the conversation" block's facts. The room's creation
    /// date is not in `RoomSummary`/`RoomDetails`, so it is left out.
    private var roomStartInfo: TimelineRoomStartInfo {
        TimelineRoomStartInfo(
            name: displayRoomTitle,
            topic: roomStartTopic,
            glyph: SynaraRoomGlyph.glyph(for: roomSummary),
            avatarURL: roomSummary?.avatarURL,
            seed: roomSummary?.directUserId
        )
    }

    private func loadRoomStartTopic() async {
        guard roomStartTopic == nil else { return }
        let topic = await environment.roomManagement.roomDetails(roomID: roomID)?.topic
        await MainActor.run {
            roomStartTopic = topic?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func beginEdit(_ item: TimelineItem) {
        guard isSendingMessage == false else {
            return
        }
        attachmentSendTransaction = nil
        let currentDraft = editSession?.previousDraft ?? draft
        let session = ComposerEditFlow.begin(
            item: item,
            currentUserID: currentUserID,
            currentDraft: currentDraft
        )
        replyTarget = nil
        editSession = session
        if case let .formattedText(_, html) = item.kind {
            composerMentions = ComposerMentions.mentions(inHTML: html)
        }
        if TimelinePendingReconciler.messageBody(for: item) != nil {
            draft = session.draft
            environment.drafts.setDraft(session.draft, roomID: roomID)
        }
        isComposerFocused = true
    }

    private func beginReport(_ item: TimelineItem) {
        reportReason = ""
        reportTarget = item
    }

    private func sendComposerText(_ rawBody: String) {
        sendMessage(body: rawBody)
    }

    /// A command's message (/me, /shrug, /spoiler...) goes through the same
    /// outbox as typed text, with the composer's reply relation.
    private func sendCommandMessage(_ message: SynaraCommandMessage, sentText: String) {
        guard isSendingMessage == false else {
            return
        }
        sendError = nil
        isSendingMessage = true
        let replyToEventID = replyTarget?.eventID
        let threadRootEventID = replyTarget?.threadRootEventID
        Task {
            await performCommandSend(
                message,
                replyToEventID: replyToEventID,
                threadRootEventID: threadRootEventID,
                sentText: sentText
            )
            await MainActor.run {
                isSendingMessage = false
            }
        }
    }

    @MainActor
    private func performCommandSend(
        _ message: SynaraCommandMessage,
        replyToEventID: String?,
        threadRootEventID: String?,
        sentText: String
    ) async {
        await performSend(
            body: message.text,
            replyToEventID: replyToEventID,
            threadRootEventID: threadRootEventID,
            editEventID: nil,
            sentText: sentText,
            command: message
        )
    }

    /// /poll, with the composer's reply relation. The poll shows once the
    /// timeline brings it.
    private func sendCommandPoll(_ poll: SynaraCommandPoll, sentText: String) {
        guard isSendingMessage == false else {
            return
        }
        sendError = nil
        isSendingMessage = true
        let replyToEventID = replyTarget?.eventID
        let threadRootEventID = replyTarget?.threadRootEventID
        Task {
            await performCommandPoll(
                poll,
                replyToEventID: replyToEventID,
                threadRootEventID: threadRootEventID,
                sentText: sentText
            )
        }
    }

    @MainActor
    private func performCommandPoll(
        _ poll: SynaraCommandPoll,
        replyToEventID: String?,
        threadRootEventID: String?,
        sentText: String
    ) async {
        do {
            try await environment.composerCommands.sendPoll(
                poll,
                roomID: roomID,
                threadRootEventID: threadRootEventID,
                replyToEventID: replyToEventID
            )
            finishComposerSend(sentText: sentText, persisting: true)
            completeComposerRelation()
            if StableScrollAnchoringFeatureFlag.isEnabled {
                followLatestAfterSend()
            } else {
                sendLatestRequest &+= 1
            }
        } catch {
            sendError = error.localizedDescription
            SynaraHaptics.trigger(.warning)
        }
        isSendingMessage = false
    }

    /// A picked GIF goes out as a plain message whose body is the provider's
    /// media URL, as desktop sends it: Klipy and GIPHY forbid re-hosting, so
    /// it is never uploaded. It takes the reply relation and leaves the typed
    /// draft alone.
    private func sendGif(_ gif: GifResult) {
        guard isSendingMessage == false, editSession == nil else {
            return
        }
        let clientTransactionID = OutgoingQueuedMessage.newClientTransactionID()
        let queued = environment.outgoingSends.enqueue(
            localID: "$pending-\(clientTransactionID)",
            clientTransactionID: clientTransactionID,
            roomID: roomID,
            body: gif.url,
            formattedBody: nil,
            replyToEventID: replyTarget?.eventID,
            threadRootEventID: replyTarget?.threadRootEventID,
            senderID: currentUserID,
            senderAvatarURL: ownAvatarURL,
            timestamp: Date()
        )
        registerSendAnimation(for: queued.id)
        applyOutgoingQueueToTimeline()
        if StableScrollAnchoringFeatureFlag.isEnabled {
            followLatestAfterSend()
        } else {
            sendLatestRequest &+= 1
        }
        replyTarget = nil
        sendError = nil
        Task {
            await transmitOutgoing(id: queued.id)
        }
    }

    @MainActor
    private func performSend(_ intent: ComposerSendIntent, sentText: String) async {
        await performSend(
            body: intent.body,
            replyToEventID: intent.replyToEventID,
            threadRootEventID: intent.threadRootEventID,
            editEventID: intent.editEventID,
            retrying: intent.retrying,
            sentText: sentText
        )
    }

    /// A send that began with `sentText` was accepted. The composer drops
    /// that text from its live contents and keeps anything typed since (the
    /// keyboard stays up, so the user may have gone on typing during an
    /// upload or edit save). `draft` is left to the composer: it lags the
    /// editor by a debounce, and clearing it here would lose the newest
    /// keystrokes.
    private func finishComposerSend(sentText: String, persisting: Bool) {
        if persisting {
            let remaining = ComposerSentDraft.remainingText(current: draft, sent: sentText)
            if remaining.isEmpty {
                environment.drafts.clearDraft(roomID: roomID)
            } else {
                environment.drafts.setDraft(remaining, roomID: roomID)
            }
        }
        sentDraftSerial &+= 1
        sentDraft = ComposerSentDraft(id: sentDraftSerial, sentText: sentText)
    }

    /// Opens the Reactions sheet on `key`, or on the first reaction.
    private func showReactions(for item: TimelineItem, key: String?) {
        reactionsTarget = TimelineReactionsSheetTarget(item: item, initialKey: key)
    }

    /// A pill or quick reaction: toggles the user's reaction, and records
    /// an added one in the recent-emoji list desktop shares.
    private func toggleReaction(_ key: String, on item: TimelineItem) {
        let isAdding = item.reactionOwnership.contains(key) == false
        let matrix = environment.matrix
        Task {
            let succeeded = await performAction(.react(key), to: item)
            if succeeded {
                // The one send-side haptic: a reaction landing.
                SynaraHaptics.trigger(.lightImpact)
            }
            if succeeded, isAdding {
                await quickReactions.recordUse(key) { await matrix.recordRecentEmoji($0) }
            }
        }
    }

    private func applyAction(
        _ action: EventActionType,
        to item: TimelineItem,
        successMessage: String? = nil
    ) {
        Task {
            _ = await performAction(action, to: item, successMessage: successMessage)
        }
    }

    @MainActor
    private func performAction(
        _ action: EventActionType,
        to item: TimelineItem,
        successMessage: String? = nil
    ) async -> Bool {
        let inFlightKey = "\(item.eventID):\(action.inFlightKey)"
        guard inFlightTimelineActionKeys.insert(inFlightKey).inserted else {
            return false
        }
        // Once dispatched, the Core/SDK write owns completion. UI dismissal
        // cannot cancel or duplicate that side effect.
        defer { inFlightTimelineActionKeys.remove(inFlightKey) }
        do {
            let updated = try await environment.eventActions.apply(
                action,
                to: item,
                currentUserID: currentUserID,
                roomID: roomID
            )
            replace(updated)
            if let successMessage {
                timelineActionMessage = successMessage
            }
            return true
        } catch {
            timelineActionMessage = error.localizedDescription
            return false
        }
    }

    @MainActor
    private func performForwardAction(
        targetRoomID: String,
        asQuote: Bool,
        confirmedEncryptionDowngrade: Bool,
        to item: TimelineItem
    ) async -> EventActionError? {
        let action = EventActionType.forward(
            targetRoomID: targetRoomID,
            asQuote: asQuote,
            confirmedEncryptionDowngrade: confirmedEncryptionDowngrade
        )
        let inFlightKey = "\(item.eventID):\(action.inFlightKey)"
        guard inFlightTimelineActionKeys.insert(inFlightKey).inserted else {
            return .alreadyInProgress
        }
        defer { inFlightTimelineActionKeys.remove(inFlightKey) }
        do {
            let updated = try await environment.eventActions.apply(
                action,
                to: item,
                currentUserID: currentUserID,
                roomID: roomID
            )
            replace(updated)
            timelineActionMessage = String(localized: "Message forwarded.")
            return nil
        } catch let error as EventActionError {
            return error
        } catch {
            return .failed
        }
    }

    private func clearComposerRelation() {
        attachmentSendTransaction = nil
        if editSession != nil {
            cancelEdit(restoreDraft: true)
        }
        replyTarget = nil
    }

    private func completeComposerRelation() {
        attachmentSendTransaction = nil
        replyTarget = nil
        editSession = nil
    }

    private func cancelEdit(restoreDraft: Bool) {
        if restoreDraft, let session = editSession {
            draft = ComposerEditFlow.cancel(session)
            environment.drafts.setDraft(draft, roomID: roomID)
        }
        editSession = nil
    }

    private func appendAcknowledgedUpload(_ item: TimelineItem) {
        // HTTP send completion precedes the timeline echo. Reuse the same local
        // echo lifecycle as text, preserving the exact acknowledged event ID.
        // A queued upload arrives already pending under its transaction id and
        // keeps that state until the SDK echo for the same transaction shows.
        let merged = TimelinePendingReconciler.merge(
            streamItems: loadedTimelineItems,
            localItems: [item.isLocalPending ? item : item.withDeliveryStatus(.sent)],
            currentUserID: currentUserID
        )
        state = .loaded(merged, isPaginating: currentTimelineIsPaginating)
    }

    private func registerSendAnimation(for itemID: String, isRetry: Bool = false) {
        guard isRetry == false else {
            return
        }
        sendAnimationItemIDs.insert(itemID)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            sendAnimationItemIDs.remove(itemID)
        }
    }

    private func replace(_ item: TimelineItem) {
        guard case let .loaded(items, isPaginating) = state else {
            return
        }
        state = .loaded(items.map { $0.id == item.id ? item : $0 }, isPaginating: isPaginating)
    }

    private func executeAgentAction(_ action: SynaraAgentCardAction, sourceEventID: String?) {
        switch SynaraAgentCardActionResolver.plan(for: action) {
        case let .success(plan):
            switch plan {
            case let .openURL(url):
                openURL(url)
            case let .copyText(text):
                #if canImport(UIKit)
                    UIPasteboard.general.string = text
                #endif
            case let .submitApproval(decision):
                submitAgentApproval(action, decision: decision, sourceEventID: sourceEventID)
            }
        case let .failure(error):
            switch error {
            case let .unsupportedKind(unsupported):
                agentActionMessage = String(localized: "Unsupported action: \(unsupported)")
            case .missingPayload:
                agentActionMessage = String(localized: "Action payload is missing")
            case .unsafeURL:
                agentActionMessage = String(localized: "Action link is not allowed")
            case .encodingFailure:
                agentActionMessage = String(localized: "Could not copy action payload")
            }
        }
    }

    private func submitAgentApproval(
        _ action: SynaraAgentCardAction,
        decision: SynaraAgentApprovalDecision,
        sourceEventID: String?
    ) {
        let inFlightKey = "agent-card:\(sourceEventID ?? action.id)"
        guard inFlightTimelineActionKeys.insert(inFlightKey).inserted else { return }
        Task {
            defer {
                Task { @MainActor in
                    inFlightTimelineActionKeys.remove(inFlightKey)
                }
            }
            do {
                try await environment.agentApprovals.submit(
                    SynaraAgentApprovalRequest(
                        roomID: roomID,
                        sourceEventID: sourceEventID,
                        action: action,
                        decision: decision
                    )
                )
                await MainActor.run {
                    if decision == .approve {
                        SynaraHaptics.trigger(.success)
                    } else {
                        SynaraHaptics.trigger(.lightImpact)
                    }
                    // The card shows the decision; a success alert adds nothing.
                }
            } catch let error as SynaraAgentApprovalError {
                await MainActor.run {
                    agentActionMessage = error.errorDescription
                        ?? String(localized: "Agent action could not be submitted")
                }
            } catch {
                await MainActor.run {
                    agentActionMessage = String(localized: "Agent action could not be submitted")
                }
            }
        }
    }

    private func submitAgentApprovalDecision(actionIdentifier: String, sourceEventID: String) {
        let inFlightKey = "approval:\(sourceEventID)"
        guard inFlightTimelineActionKeys.insert(inFlightKey).inserted else { return }
        Task {
            defer {
                Task { @MainActor in
                    inFlightTimelineActionKeys.remove(inFlightKey)
                }
            }
            do {
                let outcome = try await environment.agentApprovalDecisions.submitDecision(
                    SynaraAgentApprovalPromptDecisionRequest(
                        roomID: roomID,
                        sourceEventID: sourceEventID,
                        actionIdentifier: actionIdentifier
                    )
                )
                await MainActor.run {
                    environment.push.removeDeliveredNotifications(forEventIDs: [sourceEventID])
                    if actionIdentifier == SynaraAgentApprovalPromptReaction.deny.actionIdentifier {
                        SynaraHaptics.trigger(.lightImpact)
                    } else {
                        SynaraHaptics.trigger(.success)
                    }
                    // A sent decision shows on the card; only a surprise gets an alert.
                    if outcome == .alreadyDecided {
                        agentActionMessage = String(localized: "This approval was already decided on this account.")
                    }
                }
            } catch let error as SynaraAgentApprovalError {
                await MainActor.run {
                    agentActionMessage = error.errorDescription
                        ?? String(localized: "Approval decision could not be submitted.")
                }
            } catch {
                await MainActor.run {
                    agentActionMessage = String(localized: "Approval decision could not be submitted.")
                }
            }
        }
    }

    /// Answers a question card through Core. No success alert: the card
    /// settles in place. A failure is reported and the card stays answerable.
    private func answerAgentQuestion(
        _ answer: SynaraAgentQuestionAnswer,
        sourceEventID: String
    ) async -> Bool {
        do {
            _ = try await environment.agentQuestions.answer(
                answer,
                roomID: roomID,
                eventID: sourceEventID
            )
            await MainActor.run {
                SynaraHaptics.trigger(.lightImpact)
            }
            return true
        } catch {
            await MainActor.run {
                agentActionMessage = (error as? SynaraAgentQuestionError)?.errorDescription
                    ?? String(localized: "Your answer could not be sent. Try again.")
            }
            return false
        }
    }

    private var loadedTimelineItems: [TimelineItem] {
        guard case let .loaded(items, _) = state else {
            return []
        }
        return items
    }
}

private enum TimelineViewState: Equatable {
    case idle
    case loading
    case empty
    case failed(String)
    case loaded([TimelineItem], isPaginating: Bool)
}

private struct TimelineEventRouteNoticeBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: SynaraSpacing.small) {
            Image(systemName: "info.circle")
                .foregroundStyle(SynaraColor.secondaryText)
            Text(message)
                .font(SynaraTypography.supporting)
                .foregroundStyle(SynaraColor.secondaryText)
            Spacer(minLength: SynaraSpacing.small)
            Button("Dismiss", action: onDismiss)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("TimelineEventRouteNoticeDismiss")
        }
        .padding(.horizontal, SynaraSpacing.medium)
        .padding(.vertical, SynaraSpacing.xSmall)
        .background(SynaraColor.surface)
        .accessibilityIdentifier("TimelineEventRouteNotice")
    }
}

private struct TimelineAvailabilityBanner: View {
    let failure: TimelineLoadFailure
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: SynaraSpacing.small) {
            Image(systemName: "wifi.exclamationmark")
                .foregroundStyle(SynaraColor.warning)
            Text(failure.userMessage)
                .font(SynaraTypography.supporting)
                .foregroundStyle(SynaraColor.secondaryText)
            Spacer(minLength: SynaraSpacing.small)
            Button("Retry", action: onRetry)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("TimelineAvailabilityRetryButton")
        }
        .padding(.horizontal, SynaraSpacing.medium)
        .padding(.vertical, SynaraSpacing.xSmall)
        .background(SynaraColor.surface)
        .accessibilityIdentifier("TimelineAvailabilityBanner")
    }
}

/// Warns above the composer when a room member's cryptographic identity changed.
private struct RoomIdentityWarningBanner: View {
    private static let refreshNanoseconds: UInt64 = 30_000_000_000

    let roomID: String
    let crypto: CryptoStatusServicing
    @State private var warnings: [RoomIdentityWarning] = []
    @State private var isResolving = false
    @State private var failed = false

    var body: some View {
        Group {
            if let warning = RoomIdentityWarning.banner(for: warnings) {
                content(for: warning)
            }
        }
        .task(id: roomID) {
            warnings = []
            failed = false
            while Task.isCancelled == false {
                let next = await crypto.roomIdentityWarnings(roomID: roomID)
                if Task.isCancelled { break }
                warnings = next
                try? await Task.sleep(nanoseconds: Self.refreshNanoseconds)
            }
        }
    }

    private func content(for warning: RoomIdentityWarning) -> some View {
        let critical = warning.kind == .verificationViolation
        return HStack(spacing: SynaraSpacing.small) {
            Image(systemName: critical ? "exclamationmark.shield" : "shield")
                .foregroundStyle(critical ? SynaraColor.critical : SynaraColor.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(warning.message)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.secondaryText)
                if failed {
                    Text("Couldn't update this identity change.")
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.criticalText)
                }
            }
            Spacer(minLength: SynaraSpacing.small)
            Button(warning.actionTitle) {
                resolve(warning)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isResolving)
            .accessibilityIdentifier("RoomIdentityWarningAction")
        }
        .padding(.horizontal, SynaraSpacing.medium)
        .padding(.vertical, SynaraSpacing.xSmall)
        .background(SynaraColor.surface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("RoomIdentityWarningBanner")
    }

    private func resolve(_ warning: RoomIdentityWarning) {
        guard isResolving == false else { return }
        isResolving = true
        failed = false
        Task {
            let next = await crypto.resolveRoomIdentityWarning(roomID: roomID, warning: warning)
            if let next {
                warnings = next
            } else {
                failed = true
            }
            isResolving = false
        }
    }
}

private struct RoomTypingIndicator: View {
    let text: String

    var body: some View {
        HStack(spacing: SynaraSpacing.small) {
            TimelineTypingDots()
            Text(text)
                .font(SynaraTypography.messageMeta)
                .foregroundStyle(SynaraColor.secondaryText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SynaraSpacing.medium)
        .padding(.vertical, SynaraSpacing.xSmall)
        .background(SynaraColor.surface)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityIdentifier("RoomTypingIndicator")
    }
}

/// Three dots that rise in turn, as on desktop; still under Reduce Motion.
private struct TimelineTypingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAnimating = false

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0 ..< 3, id: \.self) { index in
                Circle()
                    .fill(SynaraColor.secondaryText)
                    .frame(width: 5, height: 5)
                    .offset(y: isAnimating && reduceMotion == false ? -3 : 0)
                    .animation(
                        reduceMotion
                            ? nil
                            : .easeInOut(duration: 0.45)
                                .repeatForever(autoreverses: true)
                                .delay(Double(index) * 0.15),
                        value: isAnimating
                    )
            }
        }
        .frame(height: 12)
        .onAppear { isAnimating = true }
        .accessibilityHidden(true)
    }
}

private struct JumpToLatestButton: View {
    let isLoading: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button(action: action) {
            ZStack {
                if reduceTransparency {
                    Circle()
                        .fill(SynaraColor.elevatedSurface)
                    Circle()
                        .stroke(SynaraColor.controlOutline, lineWidth: 1)
                } else {
                    Circle()
                        .fill(.ultraThinMaterial)
                    Circle()
                        .stroke(SynaraColor.separator.opacity(0.8), lineWidth: 1)
                }
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(SynaraColor.accent)
                } else {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 17, weight: .bold))
                }
            }
            .frame(width: 44, height: 44)
            .foregroundStyle(SynaraColor.accent)
            .shadow(color: .black.opacity(0.12), radius: 10, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .accessibilityLabel("Jump to latest")
        .accessibilityValue(isLoading ? "Loading latest messages" : "")
        .accessibilityIdentifier("JumpToLatestButton")
    }
}

struct JumpToLastReadButton: View {
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button(action: action) {
            if SynaraDynamicTypeLayout.jumpToLastReadShowsTitle(dynamicTypeSize) {
                HStack(spacing: SynaraSpacing.xSmall) {
                    Image(systemName: "arrow.up.to.line")
                        .font(.system(size: 13, weight: .bold))
                    Text("Jump to Last Read")
                        .font(SynaraTypography.fineMetaBold)
                        .lineLimit(1)
                }
                .padding(.horizontal, SynaraSpacing.medium)
                .frame(minHeight: SynaraHitTarget.minimum)
                .background {
                    if reduceTransparency {
                        Capsule().fill(SynaraColor.elevatedSurface)
                    } else {
                        Capsule().fill(.ultraThinMaterial)
                    }
                }
                .overlay(
                    Capsule()
                        .stroke(
                            reduceTransparency ? SynaraColor.controlOutline : SynaraColor.separator.opacity(0.8),
                            lineWidth: 1
                        )
                )
                .foregroundStyle(SynaraColor.accentText)
                .shadow(color: .black.opacity(0.12), radius: 10, x: 0, y: 4)
            } else {
                // At accessibility sizes the titled pill spans most of the
                // width over the messages; match Jump to latest instead.
                ZStack {
                    if reduceTransparency {
                        Circle().fill(SynaraColor.elevatedSurface)
                        Circle().stroke(SynaraColor.controlOutline, lineWidth: 1)
                    } else {
                        Circle().fill(.ultraThinMaterial)
                        Circle().stroke(SynaraColor.separator.opacity(0.8), lineWidth: 1)
                    }
                    Image(systemName: "arrow.up.to.line")
                        .font(.system(size: 17, weight: .bold))
                }
                .frame(width: SynaraHitTarget.minimum, height: SynaraHitTarget.minimum)
                .foregroundStyle(SynaraColor.accent)
                .shadow(color: .black.opacity(0.12), radius: 10, x: 0, y: 4)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Jump to last read message")
        .accessibilityIdentifier("JumpToLastRead")
    }
}

private struct TimelineHeader: View {
    let title: String
    let subtitle: String
    var glyph: SynaraRoomGlyph = .channel
    var avatarURL: URL?
    let cryptoLabel: String?
    let cryptoSystemImage: String
    var showsBackButton = true
    var liveVoiceRoomID: String? = nil
    var onLiveVoiceDelegate: (@MainActor (LiveVoiceDelegateCall) async -> LiveVoiceDelegateResult)? = nil
    let onSearch: () -> Void
    let onDetails: () -> Void
    let onBack: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// On a wide screen the title capsule fits its text instead of
    /// stretching across the pane.
    private var titleFitsText: Bool {
        horizontalSizeClass == .regular
    }

    var body: some View {
        HStack(spacing: SynaraSpacing.small) {
            if showsBackButton {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: SynaraHitTarget.minimum, height: SynaraHitTarget.minimum)
                        .synaraChromeGlass(in: Circle(), interactive: true)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(SynaraColor.primaryText)
                .accessibilityLabel("Back")
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.xSmall) {
                    // At accessibility sizes the glyph would take the
                    // title's width.
                    if dynamicTypeSize.isAccessibilitySize == false {
                        switch glyph {
                        case .channel:
                            Text("#")
                                .foregroundStyle(SynaraColor.secondaryText)
                                .accessibilityHidden(true)
                        case let .person(initial):
                            SynaraPersonGlyph(initial: initial, avatarURL: avatarURL, size: 22)
                                .alignmentGuide(.firstTextBaseline) { dimensions in
                                    dimensions[.bottom] - 4
                                }
                        }
                    }
                    Text(title)
                        .accessibilityIdentifier("TimelineRoomTitle")
                        .font(SynaraTypography.sectionTitle.weight(.bold))
                        .foregroundStyle(SynaraColor.headingText)
                        .lineLimit(SynaraDynamicTypeLayout.titleLineLimit(dynamicTypeSize))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                HStack(spacing: SynaraSpacing.small) {
                    Text(subtitle)
                    if let cryptoLabel {
                        Label(cryptoLabel, systemImage: cryptoSystemImage)
                            .foregroundStyle(
                                cryptoLabel == String(localized: "Encrypted")
                                    ? SynaraColor.secondaryText
                                    : SynaraColor.warningText
                            )
                            .accessibilityIdentifier("RoomEncryptionStatus")
                    }
                }
                .font(SynaraTypography.messageTime)
                .foregroundStyle(SynaraColor.secondaryText)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            }
            .padding(.horizontal, SynaraSpacing.large)
            .padding(.vertical, 5)
            .frame(maxWidth: titleFitsText ? nil : .infinity, minHeight: SynaraHitTarget.minimum, alignment: .leading)
            .synaraChromeGlass(in: Capsule())
            .layoutPriority(1)

            if titleFitsText {
                Spacer(minLength: 0)
            }

            HStack(spacing: 0) {
                if let liveVoiceRoomID, let onLiveVoiceDelegate {
                    LiveVoiceHeaderButton(
                        roomID: liveVoiceRoomID,
                        onDelegateTask: onLiveVoiceDelegate
                    )
                }
                Button(action: onSearch) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: SynaraHitTarget.minimum, height: SynaraHitTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search messages")
                .accessibilityIdentifier("TimelineSearchButton")
                Button(action: onDetails) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: SynaraHitTarget.minimum, height: SynaraHitTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Room details")
                .accessibilityIdentifier("RoomDetailsButton")
            }
            .padding(.horizontal, SynaraSpacing.xSmall)
            .synaraChromeGlass(in: Capsule(), interactive: true)
            .foregroundStyle(SynaraColor.primaryText)
        }
        .padding(.horizontal, SynaraSpacing.large)
        .padding(.top, SynaraSpacing.xSmall)
        .padding(.bottom, SynaraSpacing.small)
    }
}

private struct TimelineSearchSheet: View {
    @Binding var query: String
    let items: [TimelineItem]
    let onDismiss: () -> Void
    /// Opens a result in the room (dismissing the sheet first).
    var onOpenMessage: ((String) -> Void)? = nil
    @FocusState private var isSearchFocused: Bool

    private var filteredItems: [TimelineItem] {
        TimelineSearchFilter.applySearchQuery(query, to: items)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: SynaraSpacing.medium) {
                HStack(spacing: SynaraSpacing.small) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(SynaraColor.secondaryText)
                        .accessibilityHidden(true)
                    TextField("Search loaded messages", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($isSearchFocused)
                        .accessibilityIdentifier("TimelineSearchField")
                    if query.isEmpty == false {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(SynaraColor.tertiaryText)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear message search")
                    }
                }
                .padding(SynaraSpacing.medium)
                .synaraCard(fill: SynaraColor.secondarySurface)
                .padding(.horizontal, SynaraSpacing.large)
                .padding(.top, SynaraSpacing.small)

                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    SynaraEmptyState(
                        title: String(localized: "Search Messages"),
                        systemImage: "magnifyingglass",
                        message: String(localized: "Filter messages currently loaded in this room.")
                    )
                    .frame(maxHeight: .infinity)
                } else if filteredItems.isEmpty {
                    SynaraEmptyState(
                        title: String(localized: "No Matching Messages"),
                        systemImage: "text.magnifyingglass",
                        message: String(localized: "Try another keyword from the loaded timeline.")
                    )
                    .frame(maxHeight: .infinity)
                } else {
                    List(filteredItems) { item in
                        Button {
                            onOpenMessage?(item.serverEventID ?? item.eventID)
                        } label: {
                            VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                                HStack {
                                    Text(item.senderDisplayName)
                                        .font(SynaraTypography.emphasis)
                                        .foregroundStyle(SynaraColor.primaryText)
                                    Spacer()
                                    Text(item.timestamp.timelineTime)
                                        .font(SynaraTypography.messageMeta)
                                        .foregroundStyle(SynaraColor.secondaryText)
                                }
                                Text(item.threadTitle)
                                    .font(SynaraTypography.body)
                                    .foregroundStyle(SynaraColor.secondaryText)
                                    .lineLimit(3)
                            }
                            .padding(.vertical, SynaraSpacing.xSmall)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(onOpenMessage == nil)
                        .accessibilityHint(onOpenMessage == nil ? "" : TimelineReplyQuoteCopy.openHint)
                        .accessibilityIdentifier("TimelineSearchResult-\(item.eventID)")
                    }
                    .listStyle(.plain)
                    .accessibilityIdentifier("TimelineSearchResults")
                    .safeAreaInset(edge: .bottom) {
                        Text("Searches the messages loaded in this room.")
                            .font(SynaraTypography.fineMeta)
                            .foregroundStyle(SynaraColor.tertiaryText)
                            .padding(.vertical, SynaraSpacing.xSmall)
                    }
                }
            }
            .background(SynaraColor.surface)
            .navigationTitle("Search Messages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", action: onDismiss)
                        .accessibilityIdentifier("TimelineSearchDoneButton")
                }
            }
            .onAppear {
                isSearchFocused = true
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ThreadTimelineView: View {
    let roomID: String
    let rootEventID: String
    let roomTitle: String?
    let rootTitle: String?
    /// A routed reply (notification or link) to scroll to once it loads.
    var focusedEventID: String? = nil
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.synaraCanvasLayout) private var canvasLayout
    @State private var state: TimelineViewState = .idle
    @State private var draft = ""
    @State private var composerMentions: [ComposerMention] = []
    @State private var sentDraft: ComposerSentDraft?
    @State private var sentDraftSerial: UInt64 = 0
    @StateObject private var quickReactions = TimelineQuickReactionStore()
    @State private var sendError: String?
    @State private var uploadState: MediaUploadState = .idle
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var attachmentDrafts: [ComposerAttachmentDraft] = []
    @State private var attachmentSendSteps: [ComposerAttachmentSendStep]?
    @State private var isSendingMessage = false
    @State private var isComposerFocused = false
    @State private var threadUpdatesTask: Task<Void, Never>?
    @State private var snapshotItems: [TimelineItem] = []
    @State private var pendingReplies: [TimelineItem] = []
    @State private var threadLiveVoiceSeenIDs: Set<String> = []
    @State private var threadLiveVoiceBaseline: Date?
    @State private var threadLiveVoiceAgents: [String] = []
    @State private var isLoadingEarlier = false
    @State private var reachedThreadStart = false
    @State private var hasSettledFocusedReply = false
    @State private var focusedReplyEarlierPages = 0
    @State private var notesActionMessage: String?
    @State private var timelineActionMessage: String?
    @State private var laterNotice: String?
    @State private var reportTarget: TimelineItem?
    @State private var redactConfirmation = TimelineRedactConfirmation<TimelineItem>()
    @State private var reportReason = ""
    @State private var forwardTarget: TimelineItem?
    @State private var reactionsTarget: TimelineReactionsSheetTarget?
    @State private var inFlightTimelineActionKeys: Set<String> = []
    @State private var cryptoStatus: RoomCryptoStatus = .unknown
    @State private var replyTarget: ComposerRelationTarget?
    @State private var editSession: ComposerEditSession?
    @State private var viewerResource: MediaResource?
    @State private var mentionProfile: MentionProfileTarget?
    /// Bumped to scroll to the newest reply (after a send).
    @State private var scrollToNewestRequest: UInt64 = 0
    @State private var hasPlacedInitialThread = false
    private static let bottomAnchorID = "thread-bottom-anchor"

    var body: some View {
        VStack(spacing: 0) {
            ThreadHeader(
                // The room, as Slack's thread header; the root message is
                // the first row below.
                subtitle: roomTitle ?? rootTitle ?? String(localized: "Room message"),
                onBack: { dismiss() }
            )
            ConnectionStatusChrome()

            threadContent
                .synaraTransientNotice($laterNotice, systemImage: "bookmark.fill")

            ComposerView(
                roomID: roomID,
                text: $draft,
                placeholder: editSession == nil
                    ? String(localized: "Reply in thread...")
                    : String(localized: "Edit message..."),
                replyTarget: replyTarget,
                editTarget: editSession?.editTarget,
                uploadState: uploadState,
                sendError: sendError,
                onCancelRelation: clearComposerRelation,
                onSend: sendThreadReply,
                onMockMediaUpload: draftMockThreadAttachment,
                onFileURL: draftThreadFile,
                onCameraImage: draftThreadCameraImage,
                onUploadFailed: { message in
                    uploadState = .failed(message)
                },
                selectedPhotos: $selectedPhotos,
                attachmentDrafts: $attachmentDrafts,
                isSending: isSendingMessage,
                onPasteImages: draftThreadPastedImages,
                isFocusedExternally: $isComposerFocused,
                sentDraft: sentDraft,
                onSendGif: sendThreadGif,
                mentions: $composerMentions,
                currentUserID: currentUserID,
                onSendCommandMessage: sendThreadCommandMessage,
                onSendCommandPoll: sendThreadCommandPoll
            )
            .padding(.bottom, canvasLayout == .stacked ? SynaraSpacing.large : 0)
        }
        .background(SynaraColor.surface)
        .ignoresSafeArea(.container, edges: canvasLayout == .stacked ? .bottom : [])
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(canvasLayout.hidesTabBarInConversation ? .hidden : .automatic, for: .tabBar)
        .task {
            let matrix = environment.matrix
            await quickReactions.refresh { await matrix.recentEmoji() }
        }
        .task(id: roomID + rootEventID) {
            LiveVoiceService.shared.setActiveThreadRoot(rootEventID, for: roomID)
            async let status = environment.crypto.roomStatus(roomID: roomID)
            if ThreadComposerFocusRequests.shared.consume(roomID: roomID, rootEventID: rootEventID) {
                isComposerFocused = true
            }
            await loadThread()
            threadLiveVoiceBaseline = snapshotItems.map(\.timestamp).max() ?? Date()
            threadLiveVoiceSeenIDs = Set(snapshotItems.map { $0.serverEventID ?? $0.eventID })
            if let prefs = try? await environment.matrix.agentNotificationPreferences() {
                threadLiveVoiceAgents = prefs.agentUserIDs
            }
            cryptoStatus = await status
            startThreadUpdates()
        }
        .onChange(of: snapshotItems.count) { _ in
            let lv = LiveVoiceService.shared
            guard lv.state == .connected,
                  lv.activeRoomID == roomID,
                  lv.activeMode == .delegation,
                  LiveVoiceSettings.autoSpeakAgentReplies(in: environment.settings),
                  let baseline = threadLiveVoiceBaseline else {
                return
            }
            let updates = LiveVoiceAutoSpeakLogic.selectUpdates(
                items: snapshotItems,
                seenEventIDs: &threadLiveVoiceSeenIDs,
                baselineTimestamp: baseline,
                ownUserID: currentUserID,
                configuredAgentIDs: threadLiveVoiceAgents,
                isDirect: false
            )
            let targetRoom = roomID
            for update in updates {
                Task {
                    _ = await LiveVoiceService.shared.sendToolUpdate(
                        roomID: targetRoom,
                        kind: update.kind,
                        text: update.text,
                        senderName: update.senderName
                    )
                }
            }
        }
        .onDisappear {
            if LiveVoiceService.shared.activeThreadRoot(for: roomID) == rootEventID {
                LiveVoiceService.shared.setActiveThreadRoot(nil, for: roomID)
            }
            threadUpdatesTask?.cancel()
            threadUpdatesTask = nil
            environment.timeline.closeThreadTimeline(roomID: roomID, rootEventID: rootEventID)
        }
        .onChange(of: selectedPhotos) { items in
            draftThreadPickedPhotos(items)
        }
        .onReceive(environment.outgoingSends.queue.$items) { _ in
            refreshPendingReplies()
        }
        .synaraMentionProfiles($mentionProfile, roomID: roomID, ownUserID: currentUserID)
        .sheet(item: $viewerResource) { resource in
            MediaViewer(resource: resource)
        }
        .alert("Personal Notes", isPresented: notesActionMessageBinding) {
            Button("Dismiss", role: .cancel) { notesActionMessage = nil }
        } message: {
            Text(notesActionMessage ?? String(localized: "Try again."))
        }
        .sheet(item: $reactionsTarget) { target in
            let items: [TimelineItem] = {
                guard case let .loaded(items, _) = state else { return [] }
                return items
            }()
            TimelineReactionsSheet(
                item: items.first { $0.eventID == target.item.eventID } ?? target.item,
                initialKey: target.initialKey,
                currentUserID: currentUserID,
                roomID: roomID,
                directory: TimelineReactorDirectory(items: items),
                onDismiss: { reactionsTarget = nil }
            )
            .environment(\.appEnvironment, environment)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $forwardTarget) { item in
            TimelineForwardSheet(
                sourceRoomID: roomID,
                sourceEncryption: cryptoStatus.encryption,
                sourceTransport: item.forwardTransport,
                roomList: environment.roomList,
                onForward: { targetRoomID, asQuote, confirmedEncryptionDowngrade in
                    await performForwardAction(
                        targetRoomID: targetRoomID,
                        asQuote: asQuote,
                        confirmedEncryptionDowngrade: confirmedEncryptionDowngrade,
                        to: item,
                    )
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .timelineRedactConfirmation($redactConfirmation) { item in
            applyAction(.redact, to: item)
        }
        .alert("Report Message", isPresented: Binding(
            get: { reportTarget != nil },
            set: {
                if !$0 {
                    reportTarget = nil
                    reportReason = ""
                }
            }
        )) {
            TextField("Reason (optional)", text: Binding(
                get: { reportReason },
                set: { reportReason = String($0.prefix(512)) }
            ))
            Button("Cancel", role: .cancel) {
                reportTarget = nil
                reportReason = ""
            }
            Button("Report", role: .destructive) {
                guard let item = reportTarget else { return }
                let trimmedReason = reportReason.trimmingCharacters(in: .whitespacesAndNewlines)
                reportTarget = nil
                reportReason = ""
                applyAction(
                    .report(reason: trimmedReason.isEmpty ? nil : trimmedReason),
                    to: item,
                    successMessage: String(localized: "Message reported.")
                )
            }
        } message: {
            Text("The report is sent to your homeserver administrators.")
        }
        .alert("Message Action", isPresented: Binding(
            get: { timelineActionMessage != nil },
            set: { if !$0 { timelineActionMessage = nil } }
        )) {
            Button("Dismiss", role: .cancel) { timelineActionMessage = nil }
        } message: {
            Text(timelineActionMessage ?? "")
        }
    }

    @ViewBuilder
    private var threadContent: some View {
        switch state {
        case .idle, .loading:
            ScrollView {
                SynaraTimelineSkeletonList(rowCount: 4)
                    .padding(.horizontal, SynaraSpacing.xLarge)
                    .padding(.vertical, SynaraSpacing.large)
            }
            .accessibilityIdentifier("ThreadLoading")
        case .empty:
            SynaraEmptyState(
                title: String(localized: "No Thread Replies"),
                systemImage: "bubble.left.and.bubble.right",
                message: String(localized: "Replies will appear here.")
            )
        case let .failed(message):
            SynaraErrorState(title: String(localized: "Could Not Load Thread"), message: message) {
                Task {
                    await loadThread()
                }
            }
        case let .loaded(items, _):
            let visibleItems = threadItems(from: items)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                        if canLoadEarlier(visibleItems) {
                            Button(action: loadEarlierReplies) {
                                if isLoadingEarlier {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label("Load earlier replies", systemImage: "arrow.up")
                                }
                            }
                            .font(SynaraTypography.chipLabel)
                            .foregroundStyle(SynaraColor.accent)
                            .buttonStyle(.plain)
                            .disabled(isLoadingEarlier)
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("ThreadLoadEarlier")
                        }
                        let dayHeaders = TimelineDayHeaderPolicy.headers(for: visibleItems)
                        let replyPreviews = TimelineReplyPreview.previewsByEventID(
                            in: visibleItems,
                            currentUserID: currentUserID
                        )
                        let reactorDirectory = TimelineReactorDirectory(items: visibleItems)
                        let knownNames = reactorDirectory.displayNames
                        let questionReplies = SynaraAgentQuestionPresentation.ownReplies(
                            in: visibleItems,
                            currentUserID: currentUserID
                        )
                        ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
                            if let day = dayHeaders[item.eventID] {
                                TimelineDayHeader(day: day)
                                    .padding(.vertical, SynaraSpacing.xSmall)
                            }
                            threadRow(
                                item,
                                isGroupedWithPrevious: TimelineMessageGroupingPolicy.shouldGroup(
                                    previous: index > 0 ? visibleItems[index - 1] : nil,
                                    current: item
                                ),
                                replyPreviews: replyPreviews,
                                reactorNames: reactorDirectory.names(for: item),
                                mentionNames: TimelineMentionPolicy.names(
                                    mentionedInHTML: TimelinePendingReconciler.formattedBody(for: item),
                                    from: knownNames
                                ),
                                ownQuestionReply: questionReplies[item.eventID]
                            )
                            .id(item.id)
                        }
                        Color.clear
                            .frame(height: 1)
                            .id(Self.bottomAnchorID)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, SynaraSpacing.medium)
                    .padding(.top, SynaraSpacing.large)
                    .padding(.bottom, SynaraSpacing.large)
                }
                .scrollDismissesKeyboard(.interactively)
                .accessibilityIdentifier("ThreadTimelineList")
                .onAppear {
                    anchorFocusedReply(in: visibleItems, proxy: proxy)
                    placeInitialThread(items: visibleItems, proxy: proxy)
                }
                .onChange(of: visibleItems.map(\.id)) { _ in
                    anchorFocusedReply(in: visibleItems, proxy: proxy)
                    placeInitialThread(items: visibleItems, proxy: proxy)
                }
                .onChange(of: scrollToNewestRequest) { _ in
                    DispatchQueue.main.async {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: isLoadingEarlier) { loading in
                    if loading == false {
                        anchorFocusedReply(in: visibleItems, proxy: proxy)
                    }
                }
            }
        }
    }

    /// The same row as the room timeline, with the same actions; a reply
    /// in a thread stays in this thread.
    private func threadRow(
        _ item: TimelineItem,
        isGroupedWithPrevious: Bool,
        replyPreviews: [String: TimelineReplyPreview],
        reactorNames: [String: String],
        mentionNames: [String: String] = [:],
        ownQuestionReply: String? = nil
    ) -> some View {
        TimelineRow(
            roomID: roomID,
            item: item,
            currentUserID: currentUserID,
            timeText: item.timestamp.timelineTime,
            isGroupedWithPrevious: isGroupedWithPrevious,
            animateSend: false,
            replyPreview: TimelineRelationPresentation.replyPreview(
                for: item,
                locallyResolvedByEventID: replyPreviews
            ),
            replyCount: 0,
            availability: environment.eventActions.availability(
                for: item,
                currentUserID: currentUserID,
                roomID: roomID
            ),
            onReply: { beginReply(item) },
            onReplyInThread: { beginReply(item) },
            onOpenThread: {},
            isInlineThreadMode: false,
            isThreadExpanded: false,
            inlineThread: nil,
            onEdit: { beginEdit(item) },
            onRedact: { redactConfirmation.request(item) },
            onToggleReaction: { key in toggleReaction(key, on: item) },
            quickReactions: quickReactions,
            onReport: { beginReport(item) },
            onForward: { forwardTarget = item },
            onSaveToLater: saveToLaterAction(for: item),
            onPollVote: { answerIDs in
                await performAction(
                    .pollVote(answerIDs: answerIDs),
                    to: item,
                    successMessage: String(localized: "Vote submitted.")
                )
            },
            onDeclineCall: {
                await performAction(
                    .declineCall,
                    to: item,
                    successMessage: String(localized: "Call declined.")
                )
            },
            onPinToNotes: { pinToNotes(item) },
            onOpenMedia: { resource in viewerResource = resource },
            onAgentAction: { _ in },
            onAgentApprovalReaction: { _ in },
            onRetryFailedSend: { retryFailedReply(item) },
            onDiscardFailedSend: { discardFailedReply(item) },
            reactorNames: reactorNames,
            mentionNames: mentionNames,
            onShowReactions: { key in reactionsTarget = TimelineReactionsSheetTarget(item: item, initialKey: key) },
            onAgentQuestionAnswer: { answer in
                await answerAgentQuestion(answer, sourceEventID: item.eventID)
            },
            ownQuestionReply: ownQuestionReply
        )
    }

    /// Hermes often asks inside a thread; its cards answer here as in the
    /// room timeline. No success alert; a failure is reported.
    private func answerAgentQuestion(
        _ answer: SynaraAgentQuestionAnswer,
        sourceEventID: String
    ) async -> Bool {
        do {
            _ = try await environment.agentQuestions.answer(
                answer,
                roomID: roomID,
                eventID: sourceEventID
            )
            return true
        } catch {
            await MainActor.run {
                timelineActionMessage = (error as? SynaraAgentQuestionError)?.errorDescription
                    ?? String(localized: "Your answer could not be sent. Try again.")
            }
            return false
        }
    }

    /// A thread opened without a routed reply starts at its newest reply,
    /// like the room timeline.
    private func placeInitialThread(items: [TimelineItem], proxy: ScrollViewProxy) {
        guard focusedEventID == nil, hasPlacedInitialThread == false, items.isEmpty == false else {
            return
        }
        hasPlacedInitialThread = true
        DispatchQueue.main.async {
            proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
        }
    }

    /// Scroll a routed thread to its reply, loading earlier pages until the
    /// reply is in the window or the policy gives up.
    private func anchorFocusedReply(in items: [TimelineItem], proxy: ScrollViewProxy) {
        guard let focusedEventID, hasSettledFocusedReply == false, isLoadingEarlier == false else {
            return
        }
        switch ThreadFocusAnchorPolicy.nextStep(
            focusedEventID: focusedEventID,
            items: items,
            canLoadEarlier: canLoadEarlier(items),
            earlierPagesLoaded: focusedReplyEarlierPages
        ) {
        case let .scroll(itemID):
            hasSettledFocusedReply = true
            DispatchQueue.main.async {
                proxy.scrollTo(itemID, anchor: .center)
            }
        case .loadEarlier:
            focusedReplyEarlierPages += 1
            loadEarlierReplies()
        case .settle:
            hasSettledFocusedReply = true
        }
    }

    private func loadThread() async {
        state = .loading
        let signpostID = PerformanceTrace.begin("ThreadTimelineLoad")
        defer {
            PerformanceTrace.end("ThreadTimelineLoad", id: signpostID)
        }
        let outcome = await environment.timeline.loadThreadTimeline(roomID: roomID, rootEventID: rootEventID)
        await MainActor.run {
            applyThreadOutcome(outcome)
        }
    }

    private func startThreadUpdates() {
        threadUpdatesTask?.cancel()
        threadUpdatesTask = Task {
            for await outcome in environment.timeline.threadTimelineUpdates(
                roomID: roomID,
                rootEventID: rootEventID
            ) {
                guard Task.isCancelled == false else {
                    return
                }
                await MainActor.run {
                    switch outcome {
                    case let .loaded(items):
                        applyThreadOutcome(.loaded(items))
                    case .empty:
                        if case .loading = state {
                            state = .empty
                        }
                    case let .failed(failure):
                        if case .loaded = state {
                            return
                        }
                        state = .failed(failure.userMessage)
                    }
                }
            }
        }
    }

    private func applyThreadOutcome(_ outcome: TimelineLoadOutcome) {
        switch outcome {
        case let .loaded(items):
            snapshotItems = items
            pendingReplies = ThreadTimelineMerge.unresolved(pending: pendingReplies, snapshot: items)
            // The room timeline never shows thread replies, so this thread
            // confirms its own queued sends.
            environment.outgoingSends.dropConfirmed(matching: items)
            if items.contains(where: { $0.eventID == rootEventID }) {
                reachedThreadStart = true
            }
            showMergedItems()
        case .empty:
            showMergedItems()
        case let .failed(failure):
            state = .failed(failure.userMessage)
        }
    }

    /// Uploads this screen sent, plus this thread's queued text sends: each
    /// shows once, until the thread stream has its local or remote echo.
    private var pendingThreadItems: [TimelineItem] {
        pendingReplies + environment.outgoingSends.queue.timelineItems(
            in: roomID,
            threadRootEventID: rootEventID
        )
    }

    private func showMergedItems() {
        let merged = ThreadTimelineMerge.merged(snapshot: snapshotItems, pending: pendingThreadItems)
        state = merged.isEmpty ? .empty : .loaded(merged, isPaginating: false)
    }

    private func refreshPendingReplies() {
        switch state {
        case .loaded, .empty:
            showMergedItems()
        case .idle, .loading, .failed:
            break
        }
    }

    /// The thread stream reaches its start when the root is loaded.
    private func canLoadEarlier(_ items: [TimelineItem]) -> Bool {
        reachedThreadStart == false && items.contains(where: { $0.eventID == rootEventID }) == false
    }

    private func loadEarlierReplies() {
        guard isLoadingEarlier == false else { return }
        isLoadingEarlier = true
        Task {
            let outcome = await environment.timeline.loadOlderThreadTimeline(
                roomID: roomID,
                rootEventID: rootEventID
            )
            await MainActor.run {
                switch outcome {
                case .loaded:
                    applyThreadOutcome(outcome)
                case .empty:
                    reachedThreadStart = true
                    if focusedEventID != nil, hasSettledFocusedReply == false {
                        hasSettledFocusedReply = true
                    }
                case let .failed(failure):
                    timelineActionMessage = failure.userMessage
                }
                isLoadingEarlier = false
            }
        }
    }

    private func threadItems(from items: [TimelineItem]) -> [TimelineItem] {
        items.filter { TimelineThreadMembership.contains($0, rootEventID: rootEventID) }
    }

    private var notesActionMessageBinding: Binding<Bool> {
        Binding(
            get: { notesActionMessage != nil },
            set: { if $0 == false { notesActionMessage = nil } }
        )
    }

    private var currentUserID: String {
        if case let .signedIn(session) = environment.session.currentState {
            return session.userID
        }
        return "@local:matrix.org"
    }

    private func beginReport(_ item: TimelineItem) {
        reportReason = ""
        reportTarget = item
    }

    /// A pill or quick reaction: toggles the user's reaction, and records
    /// an added one in the recent-emoji list desktop shares.
    private func toggleReaction(_ key: String, on item: TimelineItem) {
        let isAdding = item.reactionOwnership.contains(key) == false
        let matrix = environment.matrix
        Task {
            let succeeded = await performAction(.react(key), to: item)
            if succeeded {
                // The one send-side haptic: a reaction landing.
                SynaraHaptics.trigger(.lightImpact)
            }
            if succeeded, isAdding {
                await quickReactions.recordUse(key) { await matrix.recordRecentEmoji($0) }
            }
        }
    }

    private func applyAction(
        _ action: EventActionType,
        to item: TimelineItem,
        successMessage: String? = nil
    ) {
        Task {
            _ = await performAction(action, to: item, successMessage: successMessage)
        }
    }

    @MainActor
    private func performAction(
        _ action: EventActionType,
        to item: TimelineItem,
        successMessage: String? = nil
    ) async -> Bool {
        let inFlightKey = "\(item.eventID):\(action.inFlightKey)"
        guard inFlightTimelineActionKeys.insert(inFlightKey).inserted else {
            return false
        }
        defer { inFlightTimelineActionKeys.remove(inFlightKey) }
        do {
            _ = try await environment.eventActions.apply(
                action,
                to: item,
                currentUserID: currentUserID,
                roomID: roomID
            )
            if let successMessage {
                timelineActionMessage = successMessage
            }
            return true
        } catch {
            timelineActionMessage = error.localizedDescription
            return false
        }
    }

    @MainActor
    private func performForwardAction(
        targetRoomID: String,
        asQuote: Bool,
        confirmedEncryptionDowngrade: Bool,
        to item: TimelineItem
    ) async -> EventActionError? {
        let action = EventActionType.forward(
            targetRoomID: targetRoomID,
            asQuote: asQuote,
            confirmedEncryptionDowngrade: confirmedEncryptionDowngrade
        )
        let inFlightKey = "\(item.eventID):\(action.inFlightKey)"
        guard inFlightTimelineActionKeys.insert(inFlightKey).inserted else {
            return .alreadyInProgress
        }
        defer { inFlightTimelineActionKeys.remove(inFlightKey) }
        do {
            _ = try await environment.eventActions.apply(
                action,
                to: item,
                currentUserID: currentUserID,
                roomID: roomID
            )
            timelineActionMessage = String(localized: "Message forwarded.")
            return nil
        } catch let error as EventActionError {
            return error
        } catch {
            return .failed
        }
    }

    /// Save to Later for a message the homeserver has (nil otherwise), as
    /// desktop's "Save for later" (review-2 DS-9).
    private func saveToLaterAction(for item: TimelineItem) -> (() -> Void)? {
        guard let eventID = LaterItemIdentity.savableEventID(for: item) else {
            return nil
        }
        return { saveToLater(eventID: eventID) }
    }

    private func saveToLater(eventID: String) {
        let later = environment.later
        let roomID = roomID
        Task { @MainActor in
            switch await later.saveItem(roomID: roomID, eventID: eventID) {
            case .success:
                SynaraHaptics.trigger(.success)
                laterNotice = String(localized: "Saved to Later")
            case .failure(let error):
                timelineActionMessage = error.errorDescription
                    ?? String(localized: "Couldn't save this message to Later. Try again.")
            }
        }
    }

    private func pinToNotes(_ item: TimelineItem) {
        Task {
            let result = await environment.roomNotes.pinMessage(roomID: roomID, item: item)
            await MainActor.run {
                switch result {
                case .success:
                    notesActionMessage = String(localized: "Message pinned to your private room notes.")
                case .failure(let error):
                    notesActionMessage = error.errorDescription ?? String(localized: "The message could not be pinned.")
                }
            }
        }
    }

    private func sendThreadReply(body rawBody: String) {
        let body = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let drafts = attachmentDrafts
        guard ComposerAttachmentDraftList.canBeginSend(
            isSending: isSendingMessage,
            text: body,
            drafts: drafts
        ) else {
            if isSendingMessage == false {
                sendError = MessageSendError.emptyMessage.localizedDescription
            }
            return
        }

        sendError = nil
        isSendingMessage = true
        // The relation belongs to the send gesture, not to composer state
        // after an upload has started.
        let intent = ComposerEditFlow.sendIntent(
            body: rawBody,
            replyToEventID: replyTarget?.eventID,
            threadRootEventID: rootEventID,
            session: editSession
        )
        let plan = ComposerAttachmentSendPlan.reusableOrNew(
            existing: attachmentSendSteps,
            drafts: drafts,
            body: rawBody
        )
        attachmentSendSteps = plan
        Task {
            var uploaded = true
            if drafts.isEmpty == false {
                let uploadSignpostID = PerformanceTrace.begin("ThreadComposerAttachmentDraftSend")
                uploaded = await ComposerAttachmentSend.uploadAll(
                    drafts,
                    steps: plan,
                    roomID: roomID,
                    replyToEventID: intent.replyToEventID,
                    threadRootEventID: rootEventID,
                    uploader: environment.mediaUploader,
                    onState: { state in
                        uploadState = state
                    },
                    onUploaded: { draft, item in
                        attachmentDrafts = ComposerAttachmentDraftList.remove(id: draft.id, from: attachmentDrafts)
                        attachmentSendSteps = ComposerAttachmentSendPlan.removingAttachment(
                            id: draft.id,
                            from: attachmentSendSteps ?? plan
                        )
                        append(item)
                    }
                )
                PerformanceTrace.end("ThreadComposerAttachmentDraftSend", id: uploadSignpostID)
            }

            guard uploaded else {
                await MainActor.run {
                    isSendingMessage = false
                }
                return
            }

            guard let trailingText = ComposerAttachmentSendPlan.trailingText(in: plan) else {
                await MainActor.run {
                    attachmentSendSteps = nil
                    uploadState = .idle
                    finishComposerSend(sentText: rawBody)
                    isSendingMessage = false
                }
                return
            }

            await MainActor.run {
                attachmentSendSteps = nil
                isSendingMessage = false
            }
            await sendThreadText(intent.replacingBody(with: trailingText), sentText: rawBody)
        }
    }

    /// Text goes through the same durable outbox as the room composer, so a
    /// thread reply has the same Sending / Failed state, Retry and Discard,
    /// and shows once: the queued row gives way to the SDK echo with the
    /// same transaction id.
    @MainActor
    private func sendThreadText(
        _ intent: ComposerSendIntent,
        sentText: String,
        command: SynaraCommandMessage? = nil
    ) async {
        let draftBody = intent.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let outgoing = command.map {
            ComposerOutgoingText.command($0, mentions: composerMentions, currentUserID: currentUserID)
        } ?? ComposerOutgoingText.message(draftBody, mentions: composerMentions, currentUserID: currentUserID)
        guard (command == nil ? draftBody : outgoing.body)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        else {
            sendError = MessageSendError.emptyMessage.localizedDescription
            return
        }
        let formattedBody = outgoing.formattedBody
        let body = outgoing.body
        let mentionUserIDs = outgoing.mentionUserIDs
        composerMentions = []

        if let editEventID = intent.editEventID {
            do {
                let signpostID = PerformanceTrace.begin("ThreadMessageSend")
                defer {
                    PerformanceTrace.end("ThreadMessageSend", id: signpostID)
                }
                _ = try await environment.messageSender.send(
                    MessageSendRequest(
                        roomID: roomID,
                        body: body,
                        formattedBody: formattedBody,
                        replyToEventID: nil,
                        editEventID: editEventID,
                        threadRootEventID: rootEventID,
                        mentionUserIDs: mentionUserIDs,
                        msgType: outgoing.msgType
                    )
                )
                finishComposerSend(sentText: sentText)
                completeComposerRelation()
                sendError = nil
            } catch {
                sendError = MessageSendError.failed.localizedDescription
                SynaraHaptics.trigger(.warning)
            }
            return
        }

        let clientTransactionID = OutgoingQueuedMessage.newClientTransactionID()
        let queued = environment.outgoingSends.enqueue(
            localID: intent.retrying?.id ?? "$pending-\(clientTransactionID)",
            clientTransactionID: clientTransactionID,
            roomID: roomID,
            body: body,
            formattedBody: formattedBody,
            replyToEventID: intent.replyToEventID,
            threadRootEventID: rootEventID,
            senderID: currentUserID,
            timestamp: intent.retrying?.timestamp ?? Date(),
            mentionUserIDs: mentionUserIDs,
            msgType: outgoing.msgType
        )
        finishComposerSend(sentText: sentText)
        completeComposerRelation()
        sendError = nil
        refreshPendingReplies()
        scrollToNewestRequest &+= 1
        await transmitThreadReply(id: queued.id)
    }

    /// As in the room composer: a command's message is a thread reply
    /// through the same outbox, with the composer's reply relation.
    private func sendThreadCommandMessage(_ message: SynaraCommandMessage, sentText: String) {
        guard isSendingMessage == false else {
            return
        }
        sendError = nil
        let intent = ComposerSendIntent(
            body: message.text,
            replyToEventID: replyTarget?.eventID,
            threadRootEventID: rootEventID,
            editEventID: nil,
            retrying: nil
        )
        Task {
            await sendThreadText(intent, sentText: sentText, command: message)
        }
    }

    /// /poll as a thread reply.
    private func sendThreadCommandPoll(_ poll: SynaraCommandPoll, sentText: String) {
        guard isSendingMessage == false else {
            return
        }
        sendError = nil
        isSendingMessage = true
        let replyToEventID = replyTarget?.eventID
        Task {
            await performThreadCommandPoll(poll, replyToEventID: replyToEventID, sentText: sentText)
        }
    }

    @MainActor
    private func performThreadCommandPoll(
        _ poll: SynaraCommandPoll,
        replyToEventID: String?,
        sentText: String
    ) async {
        do {
            try await environment.composerCommands.sendPoll(
                poll,
                roomID: roomID,
                threadRootEventID: rootEventID,
                replyToEventID: replyToEventID
            )
            finishComposerSend(sentText: sentText)
            completeComposerRelation()
            scrollToNewestRequest &+= 1
        } catch {
            sendError = error.localizedDescription
            SynaraHaptics.trigger(.warning)
        }
        isSendingMessage = false
    }

    /// As in the room composer: the GIF's provider URL as a plain thread
    /// reply, never re-uploaded, keeping the typed draft.
    private func sendThreadGif(_ gif: GifResult) {
        guard isSendingMessage == false, editSession == nil else {
            return
        }
        let clientTransactionID = OutgoingQueuedMessage.newClientTransactionID()
        let queued = environment.outgoingSends.enqueue(
            localID: "$pending-\(clientTransactionID)",
            clientTransactionID: clientTransactionID,
            roomID: roomID,
            body: gif.url,
            formattedBody: nil,
            replyToEventID: replyTarget?.eventID,
            threadRootEventID: rootEventID,
            senderID: currentUserID,
            timestamp: Date()
        )
        replyTarget = nil
        sendError = nil
        refreshPendingReplies()
        scrollToNewestRequest &+= 1
        Task {
            await transmitThreadReply(id: queued.id)
        }
    }

    private func transmitThreadReply(id: String) async {
        let signpostID = PerformanceTrace.begin("ThreadMessageSend")
        defer {
            PerformanceTrace.end("ThreadMessageSend", id: signpostID)
        }
        await environment.outgoingSends.flush()
        await MainActor.run {
            refreshPendingReplies()
            switch environment.outgoingSends.queue.item(id: id)?.deliveryStatus {
            case .failed:
                SynaraHaptics.trigger(.warning)
            case .sent, .queued, .sending, .none:
                break
            }
        }
    }

    private func retryFailedReply(_ item: TimelineItem) {
        guard item.isLocalPending else {
            // An SDK local echo: Core retries the same request.
            sendError = nil
            Task {
                let retried = await environment.outgoingSends.retryLocalEcho(item, roomID: roomID)
                await MainActor.run {
                    if retried == false {
                        sendError = MessageSendError.failed.localizedDescription
                        SynaraHaptics.trigger(.warning)
                    }
                }
            }
            return
        }
        guard let queued = environment.outgoingSends.retry(
            item,
            roomID: roomID,
            senderID: currentUserID
        ) else {
            return
        }
        sendError = nil
        refreshPendingReplies()
        Task {
            await transmitThreadReply(id: queued.id)
        }
    }

    private func discardFailedReply(_ item: TimelineItem) {
        sendError = nil
        Task {
            let discarded = await environment.outgoingSends.discard(item, roomID: roomID)
            await MainActor.run {
                switch discarded {
                case .some(true):
                    // The SDK drops a discarded echo with its next update.
                    snapshotItems.removeAll { $0.id == item.id }
                    pendingReplies.removeAll { $0.id == item.id }
                    refreshPendingReplies()
                case .some(false):
                    break
                case .none:
                    sendError = String(localized: "The unsent message could not be discarded.")
                    SynaraHaptics.trigger(.warning)
                }
            }
        }
    }

    private func beginReply(_ item: TimelineItem) {
        guard isSendingMessage == false else {
            return
        }
        attachmentSendSteps = nil
        if editSession != nil {
            cancelEdit()
        }
        replyTarget = ComposerRelationTarget(item: item, kind: .reply, currentUserID: currentUserID)
        isComposerFocused = true
    }

    private func beginEdit(_ item: TimelineItem) {
        guard isSendingMessage == false else {
            return
        }
        attachmentSendSteps = nil
        let session = ComposerEditFlow.begin(
            item: item,
            currentUserID: currentUserID,
            currentDraft: editSession?.previousDraft ?? draft
        )
        replyTarget = nil
        editSession = session
        if case let .formattedText(_, html) = item.kind {
            composerMentions = ComposerMentions.mentions(inHTML: html)
        }
        if TimelinePendingReconciler.messageBody(for: item) != nil {
            draft = session.draft
        }
        isComposerFocused = true
    }

    private func clearComposerRelation() {
        attachmentSendSteps = nil
        if editSession != nil {
            cancelEdit()
        }
        replyTarget = nil
    }

    private func completeComposerRelation() {
        attachmentSendSteps = nil
        replyTarget = nil
        editSession = nil
    }

    /// As in the room composer: drop the sent text, keep what was typed since.
    private func finishComposerSend(sentText: String) {
        sentDraftSerial &+= 1
        sentDraft = ComposerSentDraft(id: sentDraftSerial, sentText: sentText)
    }

    private func cancelEdit() {
        if let session = editSession {
            draft = ComposerEditFlow.cancel(session)
        }
        editSession = nil
    }

    private func draftMockThreadAttachment(source: MediaUploadSource) {
        let draft: ComposerAttachmentDraft
        switch source {
        case .photoLibrary:
            draft = ComposerAttachmentDraft(
                displayName: "thread-attachment.jpg",
                mimeType: "image/jpeg",
                data: Data("Synara thread attachment".utf8),
                source: source
            )
        case .file:
            draft = ComposerAttachmentDraft(
                displayName: "thread-attachment.pdf",
                mimeType: "application/pdf",
                data: Data("Synara thread file".utf8),
                source: source
            )
        case .camera:
            draft = ComposerAttachmentDraft(
                displayName: "thread-camera.jpg",
                mimeType: "image/jpeg",
                data: Data("Synara thread camera image".utf8),
                source: source
            )
        case .voice:
            draft = ComposerAttachmentDraft(
                displayName: "thread-voice.ogg",
                mimeType: "audio/ogg",
                data: Data("Synara thread voice".utf8),
                source: source
            )
        }
        applyThreadIncomingDrafts([draft])
    }

    private func draftThreadPickedPhotos(_ items: [PhotosPickerItem]) {
        guard items.isEmpty == false else {
            return
        }
        Task {
            var incoming: [ComposerAttachmentDraft] = []
            var loadFailed = false
            incoming.reserveCapacity(items.count)
            for item in items {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self), data.isEmpty == false else {
                        loadFailed = true
                        continue
                    }
                    let contentType = item.supportedContentTypes.first
                    incoming.append(
                        ComposerAttachmentDraft(
                            displayName: "thread-photo.\(contentType?.preferredFilenameExtension ?? "jpg")",
                            mimeType: contentType?.preferredMIMEType ?? "image/jpeg",
                            data: data,
                            source: .photoLibrary
                        )
                    )
                } catch {
                    loadFailed = true
                }
            }
            await MainActor.run {
                selectedPhotos = []
                applyThreadIncomingDrafts(incoming)
                if incoming.isEmpty, loadFailed {
                    uploadState = .failed(String(localized: "Attachment could not be loaded. Try again."))
                }
            }
        }
    }

    private func applyThreadIncomingDrafts(_ incoming: [ComposerAttachmentDraft]) {
        guard isSendingMessage == false else {
            return
        }
        let outcome = ComposerAttachmentDraftList.appending(incoming, to: attachmentDrafts)
        attachmentDrafts = outcome.drafts
        if let rejection = outcome.rejection {
            uploadState = .failed(ComposerAttachmentDraftList.userMessage(for: rejection))
        } else if incoming.isEmpty == false {
            uploadState = .idle
        }
    }

    private func draftThreadFile(_ url: URL) {
        switch ComposerAttachmentDraftList.draft(fromFileURL: url) {
        case let .success(draft):
            applyThreadIncomingDrafts([draft])
        case let .failure(rejection):
            uploadState = .failed(ComposerAttachmentDraftList.userMessage(for: rejection))
        }
    }

    #if canImport(UIKit)
        private func draftThreadCameraImage(_ image: UIImage) {
            guard let data = MediaAttachmentSupport.jpegData(from: image) else {
                uploadState = .failed(String(localized: "Attachment could not be loaded. Try again."))
                return
            }
            applyThreadIncomingDrafts([
                ComposerAttachmentDraft(
                    displayName: "thread-camera.jpg",
                    mimeType: "image/jpeg",
                    data: data,
                    source: .camera
                )
            ])
        }

        private func draftThreadPastedImages(_ images: [UIImage]) {
            var incoming: [ComposerAttachmentDraft] = []
            incoming.reserveCapacity(images.count)
            for (index, image) in images.enumerated() {
                guard let data = MediaAttachmentSupport.jpegData(from: image) else {
                    continue
                }
                let displayName = images.count == 1 ? "thread-paste.jpg" : "thread-paste-\(index + 1).jpg"
                incoming.append(
                    ComposerAttachmentDraft(
                        displayName: displayName,
                        mimeType: "image/jpeg",
                        data: data,
                        source: .photoLibrary
                    )
                )
            }
            if incoming.isEmpty {
                uploadState = .failed(String(localized: "Attachment could not be loaded. Try again."))
                return
            }
            applyThreadIncomingDrafts(incoming)
        }
    #endif

    private func append(_ item: TimelineItem) {
        pendingReplies.append(item)
        showMergedItems()
    }
}

private struct ThreadHeader: View {
    let subtitle: String
    let onBack: () -> Void

    var body: some View {
        ZStack {
            HStack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: SynaraHitTarget.minimum, height: SynaraHitTarget.minimum)
                        .synaraChromeGlass(in: Circle(), interactive: true)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(SynaraColor.primaryText)
                .accessibilityLabel("Back")

                Spacer()
            }

            VStack(spacing: 2) {
                Text("Thread")
                    .font(SynaraTypography.sectionTitle.weight(.semibold))
                    .foregroundStyle(SynaraColor.primaryText)
                    .accessibilityIdentifier("ThreadTimelineTitle")
                Text(subtitle)
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 80)
        }
        .padding(.horizontal, SynaraSpacing.large)
        .padding(.vertical, SynaraSpacing.medium)
        .background(SynaraColor.surface)
    }
}

private struct MessageTextSelectionSheet: View {
    let payload: TimelineMessageCopy.Payload
    @Environment(\.dismiss) private var dismiss
    @State private var revealsSpoilers = false

    var body: some View {
        let projection = selectionProjection
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SynaraSpacing.medium) {
                    if projection.containsSpoilers {
                        Button(
                            revealsSpoilers ? "Hide Spoilers" : "Reveal Spoilers",
                            systemImage: revealsSpoilers ? "eye.slash" : "eye"
                        ) {
                            revealsSpoilers.toggle()
                        }
                        .buttonStyle(.bordered)
                        .accessibilityHint(
                            revealsSpoilers
                                ? "Conceals spoiler text again"
                                : "Makes spoiler text available for selection"
                        )
                    }

                    #if canImport(UIKit)
                        SelectableMessageTextView(
                            attributedText: NSAttributedString(
                                attributedRichText(projection.richText, includeLinks: false)
                            ),
                            accessibilityLabel: projection.richText.plainText
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    #else
                        Text(attributedRichText(projection.richText, includeLinks: false))
                            .font(SynaraTypography.messageBody)
                            .foregroundStyle(SynaraColor.primaryText)
                            .lineSpacing(SynaraTypography.messageLineSpacing)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(projection.richText.plainText)
                            .accessibilityHint("Select and copy any part of this message")
                    #endif

                    ForEach(Array(projection.codeBlocks.enumerated()), id: \.offset) { _, block in
                        MatrixCodeBlockView(block: block)
                    }
                }
                .padding(SynaraSpacing.large)
            }
            .background(SynaraColor.surface)
            .navigationTitle("Select Text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", action: dismiss.callAsFunction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Copy All", systemImage: "doc.on.doc") {
                        TimelineMessageCopy.copyToPasteboard(payload)
                    }
                    .disabled(projection.containsSpoilers && revealsSpoilers == false)
                    .accessibilityHint(
                        projection.containsSpoilers && revealsSpoilers == false
                            ? "Reveal spoilers before copying the complete message"
                            : "Copies the complete message with its formatting"
                    )
                }
            }
        }
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("MessageTextSelectionSheet")
    }

    private var selectionProjection: MatrixHTMLRenderer.SelectionProjection {
        guard let html = payload.html else {
            return .init(
                richText: .init(runs: [.init(text: payload.plainText, style: [], link: nil)]),
                containsSpoilers: false,
                codeBlocks: []
            )
        }
        return MatrixHTMLRenderer.selectionProjection(
            body: payload.plainText,
            html: html,
            revealingSpoilers: revealsSpoilers
        )
    }
}

struct MatrixRichTextPresentationContext {
    let readingSurface: KeyPath<SynaraThemeTokens, String>
    let appliesStandardOwnMessageTint: Bool
    /// Show a link whose text is its own long address as a short label.
    var shortensLinks = false
    /// Mentions of this user are painted as your own (gold) pills.
    var currentUserID: String?
    /// Display names of the users this text mentions, by Matrix ID.
    var mentionNames: [String: String] = [:]

    func shortensLinks(_ enabled: Bool) -> Self {
        var copy = self
        copy.shortensLinks = enabled
        return copy
    }

    func mentions(currentUserID: String, names: [String: String] = [:]) -> Self {
        var copy = self
        copy.currentUserID = currentUserID
        copy.mentionNames = names
        return copy
    }

    static let canvas = MatrixRichTextPresentationContext(
        readingSurface: \SynaraThemeTokens.surface,
        appliesStandardOwnMessageTint: false
    )
    static let otherMessage = MatrixRichTextPresentationContext(
        readingSurface: \SynaraThemeTokens.secondarySurface,
        appliesStandardOwnMessageTint: false
    )
    static let ownMessage = MatrixRichTextPresentationContext(
        readingSurface: \SynaraThemeTokens.surface,
        appliesStandardOwnMessageTint: true
    )

    static func semantic(_ keyPath: KeyPath<SynaraThemeTokens, String>) -> Self {
        MatrixRichTextPresentationContext(
            readingSurface: keyPath,
            appliesStandardOwnMessageTint: false
        )
    }
}

struct MatrixFormattedMessageView: View {
    let fallbackBody: String
    let font: Font
    let presentationContext: MatrixRichTextPresentationContext
    private let segments: [MatrixHTMLRenderer.Segment]

    init(
        fallbackBody: String,
        html: String,
        font: Font,
        presentationContext: MatrixRichTextPresentationContext = .canvas
    ) {
        self.fallbackBody = fallbackBody
        self.font = font
        self.presentationContext = presentationContext
        segments = MatrixHTMLRenderer.segments(body: fallbackBody, html: html)
    }

    var body: some View {
        if segments.count == 1, case let .richText(text) = segments[0] {
            MatrixRichTextView(
                text: text,
                fallbackBody: fallbackBody,
                font: font,
                presentationContext: presentationContext
            )
        } else {
            VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                ForEach(identifiedMatrixSegments(segments)) { item in
                    MatrixSemanticSegmentView(
                        segment: item.segment,
                        fallbackBody: fallbackBody,
                        font: font,
                        presentationContext: presentationContext
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct MatrixSemanticSegmentView: View {
    let segment: MatrixHTMLRenderer.Segment
    let fallbackBody: String
    let font: Font
    let presentationContext: MatrixRichTextPresentationContext

    @ViewBuilder var body: some View {
        switch segment {
        case let .richText(text):
            MatrixRichTextView(
                text: text,
                fallbackBody: fallbackBody,
                font: font,
                presentationContext: presentationContext
            )
        case let .inline(group):
            MatrixInlineGroupView(group: group, font: font, presentationContext: presentationContext)
        case let .heading(block):
            MatrixHeadingBlockView(block: block, presentationContext: presentationContext)
        case let .code(block):
            MatrixCodeBlockView(block: block)
        case let .quote(text):
            MatrixQuoteBlockView(text: text, font: font, presentationContext: presentationContext)
        case let .spoiler(block):
            MatrixSpoilerBlockView(block: block, font: font)
        case let .details(block):
            MatrixDetailsBlockView(block: block, font: font, presentationContext: presentationContext)
        case let .table(block):
            MatrixTableBlockView(block: block, presentationContext: presentationContext)
        }
    }
}

private struct MatrixHeadingBlockView: View {
    let block: MatrixHTMLRenderer.HeadingBlock
    let presentationContext: MatrixRichTextPresentationContext

    var body: some View {
        Text(
            attributedRichText(
                block.content,
                includeHeadingFonts: false,
                presentationContext: presentationContext
            )
        )
            .font(headingFont)
            .foregroundStyle(SynaraColor.primaryText)
            .lineSpacing(SynaraTypography.messageLineSpacing)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private var headingFont: Font {
        switch block.level {
        case 1: return SynaraTypography.messageBody.weight(.bold)
        case 2: return SynaraTypography.messageBody.weight(.bold)
        case 3: return SynaraTypography.messageBody.weight(.semibold)
        case 4: return SynaraTypography.messageBody.weight(.semibold)
        case 5: return SynaraTypography.messageMeta.weight(.semibold)
        default: return SynaraTypography.messageMeta.weight(.medium)
        }
    }
}

struct IdentifiedMatrixSegment: Identifiable {
    let id: String
    let segment: MatrixHTMLRenderer.Segment
}

/// Content-derived identities preserve disclosure/spoiler state when an
/// unrelated timeline update reconstructs the message view. The occurrence
/// suffix keeps duplicate semantic blocks distinct without relying on hashes.
func identifiedMatrixSegments(
    _ segments: [MatrixHTMLRenderer.Segment]
) -> [IdentifiedMatrixSegment] {
    var occurrences: [String: Int] = [:]
    return segments.map { segment in
        let signature = matrixSegmentSignature(segment)
        let occurrence = occurrences[signature, default: 0]
        occurrences[signature] = occurrence + 1
        return IdentifiedMatrixSegment(
            id: "\(signature)\u{0}\(occurrence)",
            segment: segment
        )
    }
}

private func matrixSegmentSignature(_ segment: MatrixHTMLRenderer.Segment) -> String {
    switch segment {
    case let .richText(text): return "text\u{0}\(text.plainText)"
    case let .inline(group):
        return "inline\u{0}" + group.pieces.map { piece in
            switch piece {
            case let .richText(text): return "text:\(text.plainText)"
            case let .spoiler(block): return "spoiler:\(block.reason ?? ""):\(block.content.plainText)"
            }
        }.joined(separator: "\u{1}")
    case let .heading(block): return "heading:\(block.level)\u{0}\(block.content.plainText)"
    case let .code(block): return "code:\(block.language ?? "")\u{0}\(block.code)"
    case let .quote(text): return "quote\u{0}\(text.plainText)"
    case let .spoiler(block): return "spoiler:\(block.reason ?? "")\u{0}\(block.content.plainText)"
    // Key disclosure blocks by type + occurrence index only (not summary/body)
    // so live-edited sections (such as streaming Tool Activity) stay expanded
    // when incoming `m.replace` updates change their summary count or body.
    case .details: return "details"
    case let .table(block):
        return "table\u{0}" + block.rows.map { $0.cells.map(\.plainText).joined(separator: "\u{2}") }
            .joined(separator: "\u{1}")
    }
}

private struct MatrixRichTextView: View {
    let text: MatrixHTMLRenderer.RichText
    let fallbackBody: String
    let font: Font
    let presentationContext: MatrixRichTextPresentationContext

    var body: some View {
        let displayText = text.runs.isEmpty
            ? MatrixHTMLRenderer.RichText(runs: [.init(text: fallbackBody, style: [], link: nil)])
            : text
        Text(attributedRichText(displayText, presentationContext: presentationContext))
            .font(font)
            .foregroundStyle(SynaraColor.primaryText)
            .lineSpacing(SynaraTypography.messageLineSpacing)
            .lineLimit(nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private let matrixInlineSpoilerScheme = "synara-inline-spoiler"

func matrixInlineSpoilerURL(index: Int) -> URL {
    URL(string: "\(matrixInlineSpoilerScheme)://reveal/\(index)")!
}

func matrixInlineSpoilerIndex(_ url: URL) -> Int? {
    guard url.scheme == matrixInlineSpoilerScheme,
          url.host == "reveal",
          let component = url.pathComponents.last,
          let index = Int(component), index >= 0
    else { return nil }
    return index
}

func matrixInlineAttributedText(
    _ group: MatrixHTMLRenderer.InlineGroup,
    revealedSpoilers: Set<Int>,
    presentationContext: MatrixRichTextPresentationContext = .canvas
) -> AttributedString {
    var output = AttributedString()
    var spoilerIndex = 0
    for piece in group.pieces {
        switch piece {
        case let .richText(text):
            output.append(attributedRichText(text, presentationContext: presentationContext))
        case let .spoiler(block):
            if revealedSpoilers.contains(spoilerIndex) {
                output.append(
                    attributedRichText(
                        block.content,
                        // Inline reveals remain part of the surrounding Text;
                        // unlike block spoilers, they do not paint a separate
                        // well. Resolve authored colors against that actual
                        // parent surface rather than an unpainted spoiler fill.
                        presentationContext: presentationContext
                    )
                )
            } else {
                let label = block.reason.map { String(localized: "[Spoiler: \($0) · Reveal]") }
                    ?? String(localized: "[Spoiler · Reveal]")
                var placeholder = AttributedString(label)
                placeholder.link = matrixInlineSpoilerURL(index: spoilerIndex)
                placeholder.foregroundColor = SynaraColor.secondaryText
                placeholder.backgroundColor = SynaraColor.richTextSpoilerBackground
                output.append(placeholder)
            }
            spoilerIndex += 1
        }
    }
    return output
}

private struct MatrixInlineGroupView: View {
    let group: MatrixHTMLRenderer.InlineGroup
    let font: Font
    let presentationContext: MatrixRichTextPresentationContext
    @State private var revealedSpoilers: Set<Int> = []
    @Environment(\.synaraOpenUserProfile) private var openUserProfile

    var body: some View {
        Text(
            matrixInlineAttributedText(
                group,
                revealedSpoilers: revealedSpoilers,
                presentationContext: presentationContext
            )
        )
            .font(font)
            .foregroundStyle(SynaraColor.primaryText)
            .lineSpacing(SynaraTypography.messageLineSpacing)
            .lineLimit(nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { url in
                if let index = matrixInlineSpoilerIndex(url) {
                    revealedSpoilers.insert(index)
                    return .handled
                }
                // A mention opens the member's profile here, not matrix.to.
                if let userID = TimelineMentionPolicy.userID(inPermalink: url), let openUserProfile {
                    openUserProfile(userID)
                    return .handled
                }
                return .systemAction
            })
    }
}

private struct MatrixSpoilerBlockView: View {
    let block: MatrixHTMLRenderer.SpoilerBlock
    let font: Font
    @State private var isRevealed = false

    var body: some View {
        if isRevealed {
            Text(
                attributedRichText(
                    block.content,
                    presentationContext: .semantic(\SynaraThemeTokens.richTextSpoilerBackground)
                )
            )
            .font(font)
            .foregroundStyle(SynaraColor.primaryText)
            .lineSpacing(SynaraTypography.messageLineSpacing)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, SynaraSpacing.small)
            .padding(.vertical, SynaraSpacing.xSmall)
            .background(SynaraColor.richTextSpoilerBackground)
            .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.small, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: SynaraRadius.small, style: .continuous)
                    .stroke(SynaraColor.richTextSpoilerBorder, lineWidth: 1)
            }
        } else {
            Button {
                isRevealed = true
            } label: {
                Text(
                    block.reason.map { String(localized: "Spoiler: \($0) · Reveal") }
                        ?? String(localized: "Spoiler · Reveal")
                )
                    .font(font)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .padding(.horizontal, SynaraSpacing.small)
                    .padding(.vertical, SynaraSpacing.xSmall)
                    .background(SynaraColor.richTextSpoilerBackground, in: Capsule())
                    .overlay {
                        Capsule()
                            .stroke(SynaraColor.richTextSpoilerBorder, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                block.reason.map { String(localized: "Reveal spoiler: \($0)") } ?? String(localized: "Reveal spoiler")
            )
        }
    }
}

private struct MatrixTableBlockView: View {
    let block: MatrixHTMLRenderer.TableBlock
    let presentationContext: MatrixRichTextPresentationContext

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            if let captionInlineContent = block.captionInlineContent {
                MatrixInlineGroupView(
                    group: captionInlineContent,
                    font: SynaraTypography.messageBody.weight(.semibold),
                    presentationContext: presentationContext
                )
                    .foregroundStyle(SynaraColor.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            } else if let caption = block.caption {
                Text(attributedRichText(caption, presentationContext: presentationContext))
                    .font(SynaraTypography.messageBody.weight(.semibold))
                    .foregroundStyle(SynaraColor.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }

            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(block.rows.enumerated()), id: \.offset) { rowIndex, row in
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(Array(row.cells.enumerated()), id: \.offset) { cellIndex, cell in
                                Group {
                                    if let inlineContent = cell.inlineContent {
                                        MatrixInlineGroupView(
                                            group: inlineContent,
                                            font: cell.isHeader
                                                ? SynaraTypography.messageBody.weight(.semibold)
                                                : SynaraTypography.messageBody,
                                            presentationContext: .semantic(
                                                tableRowToken(
                                                    rowIndex: rowIndex,
                                                    isHeader: row.isHeader
                                                )
                                            )
                                        )
                                    } else {
                                        Text(
                                            attributedRichText(
                                                cell.content,
                                                presentationContext: .semantic(
                                                    tableRowToken(
                                                        rowIndex: rowIndex,
                                                        isHeader: row.isHeader
                                                    )
                                                )
                                            )
                                        )
                                    }
                                }
                                .font(
                                    cell.isHeader
                                        ? SynaraTypography.messageBody.weight(.semibold)
                                        : SynaraTypography.messageBody
                                )
                                .foregroundStyle(SynaraColor.primaryText)
                                .lineLimit(nil)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(
                                    minWidth: cellIndex == 0 ? 128 : 176,
                                    idealWidth: cellIndex == 0 ? 156 : 220,
                                    maxWidth: cellIndex == 0 ? 220 : 320,
                                    alignment: .topLeading
                                )
                                .padding(.horizontal, SynaraSpacing.medium)
                                .padding(.vertical, 10)
                                .accessibilityLabel(
                                    tableCellAccessibilityLabel(
                                        cell.plainText,
                                        rowIndex: rowIndex,
                                        cellIndex: cellIndex,
                                        isHeader: cell.isHeader
                                    )
                                )
                                .accessibilityAddTraits(cell.isHeader ? .isHeader : [])

                                if cellIndex < row.cells.count - 1 {
                                    Divider()
                                }
                            }
                        }
                        .background(tableRowSurface(rowIndex: rowIndex, isHeader: row.isHeader))
                        .accessibilityElement(children: .contain)

                        if rowIndex < block.rows.count - 1 {
                            Divider()
                        }
                    }
                }
            }
            .background(SynaraColor.richTextTableOdd)
            .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous)
                    .stroke(SynaraColor.separator, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Message table")
    }

    private func tableRowSurface(rowIndex: Int, isHeader: Bool) -> Color {
        if isHeader {
            return SynaraColor.richTextTableHeader
        }
        return rowIndex.isMultiple(of: 2)
            ? SynaraColor.richTextTableOdd
            : SynaraColor.richTextTableEven
    }

    private func tableRowToken(
        rowIndex: Int,
        isHeader: Bool
    ) -> KeyPath<SynaraThemeTokens, String> {
        if isHeader {
            return \SynaraThemeTokens.richTextTableHeader
        }
        return rowIndex.isMultiple(of: 2)
            ? \SynaraThemeTokens.richTextTableOdd
            : \SynaraThemeTokens.richTextTableEven
    }

    private func tableCellAccessibilityLabel(
        _ cell: String,
        rowIndex: Int,
        cellIndex: Int,
        isHeader: Bool
    ) -> String {
        if isHeader {
            return String(localized: "Column \(cellIndex + 1), \(cell)")
        }
        let headers = block.rows.first(where: \.isHeader)?.cells ?? []
        let header = headers.indices.contains(cellIndex) ? headers[cellIndex].plainText : nil
        if let header, header.isEmpty == false {
            return String(localized: "Row \(rowIndex + 1), \(header): \(cell)")
        }
        return String(localized: "Row \(rowIndex + 1), column \(cellIndex + 1): \(cell)")
    }
}

private struct MatrixQuoteBlockView: View {
    let text: MatrixHTMLRenderer.RichText
    let font: Font
    let presentationContext: MatrixRichTextPresentationContext

    var body: some View {
        Text(
            attributedRichText(
                text,
                includeHeadingFonts: false,
                presentationContext: presentationContext
            )
        )
            .font(font)
            .foregroundStyle(SynaraColor.secondaryText)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, SynaraSpacing.medium)
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(SynaraColor.secondaryText.opacity(0.75))
                    .frame(width: 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

func attributedRichText(
    _ richText: MatrixHTMLRenderer.RichText,
    includeHeadingFonts: Bool = true,
    includeLinks: Bool = true,
    presentationContext: MatrixRichTextPresentationContext = .canvas
) -> AttributedString {
    var output = AttributedString()
    let runs = richText.runs
    // A link's text can span several runs (`<a><b>https://</b>bank</a>`); the
    // sender's whole text decides a mention's label and the host hint.
    var linkStart = 0
    for (index, run) in runs.enumerated() {
        if index > 0, runs[index - 1].link != run.link {
            linkStart = index
        }
        let endsLink = index + 1 == runs.count || runs[index + 1].link != run.link
        let shortLabel = includeLinks && presentationContext.shortensLinks
            ? run.link.flatMap { SynaraShortLinks.label(text: run.text, url: $0) }
            : nil
        let mentionedUserID = includeLinks ? run.link.flatMap(TimelineMentionPolicy.userID(inPermalink:)) : nil
        if mentionedUserID != nil, index != linkStart {
            // The pill was written once, for the whole link.
            continue
        }
        let mentionLabel = mentionedUserID.map { userID in
            let linkEnd = runs[index...].firstIndex { $0.link != run.link } ?? runs.count
            return TimelineMentionPolicy.pillLabel(
                TimelineMentionPolicy.label(
                    userID: userID,
                    senderText: runs[linkStart ..< linkEnd].map(\.text).joined(),
                    names: presentationContext.mentionNames
                )
            )
        }
        var value = AttributedString(mentionLabel ?? shortLabel ?? run.text)
        var intent: InlinePresentationIntent = []
        if run.style.contains(.bold) {
            intent.insert(.stronglyEmphasized)
        }
        if run.style.contains(.italic) {
            intent.insert(.emphasized)
        }
        if run.style.contains(.strikethrough) {
            intent.insert(.strikethrough)
        }
        if run.style.contains(.code) {
            intent.insert(.code)
        }
        if intent.isEmpty == false {
            value.inlinePresentationIntent = intent
        }
        if run.style.contains(.underline) {
            value.underlineStyle = .single
        }
        if run.style.contains(.code), run.style.contains(.underline) == false {
            // Attributed-string backgrounds preserve wrapping and selection.
            // This boundary matches the fill in standard contrast and becomes
            // measurable only when Increased Contrast asks for a second cue.
            value.underlineStyle = .single
            value.uiKit.underlineColor = UIColor(SynaraColor.richTextInlineCodeBoundary)
        }
        if run.style.contains(.superscript) {
            value.baselineOffset = 4
        } else if run.style.contains(.subscriptText) {
            value.baselineOffset = -3
        }
        if includeHeadingFonts, run.style.contains(.heading1) {
            value.font = .largeTitle.bold()
        } else if includeHeadingFonts, run.style.contains(.heading2) {
            value.font = .title.bold()
        } else if includeHeadingFonts, run.style.contains(.heading3) {
            value.font = .title2.bold()
        } else if includeHeadingFonts, run.style.contains(.heading4) {
            value.font = .title3.bold()
        } else if includeHeadingFonts, run.style.contains(.heading5) {
            value.font = .headline
        } else if includeHeadingFonts, run.style.contains(.heading6) {
            value.font = .subheadline.weight(.semibold)
        }
        let paintsInlineCode = run.style.contains(.code)
        if paintsInlineCode || run.foregroundColorHex != nil || run.backgroundColorHex != nil {
            let colors = SynaraRichTextColorPolicy.adaptiveColors(
                authoredForeground: run.foregroundColorHex,
                authoredBackground: run.backgroundColorHex,
                fallbackForeground: paintsInlineCode
                    ? \SynaraThemeTokens.richTextInlineCodeForeground
                    : \SynaraThemeTokens.primaryText,
                fallbackBackground: paintsInlineCode
                    ? \SynaraThemeTokens.richTextInlineCodeBackground
                    : presentationContext.readingSurface,
                appliesStandardOwnMessageTint: paintsInlineCode
                    ? false
                    : presentationContext.appliesStandardOwnMessageTint
            )
            value.foregroundColor = colors.foreground
            if paintsInlineCode || run.backgroundColorHex != nil {
                value.backgroundColor = colors.background
            }
        }
        // Only web and mail links open from message text; any other address
        // is shown after its text instead, to read and copy.
        let opens = run.link.map(SynaraLinkHostHint.isOpenable) ?? false
        if includeLinks, opens {
            value.link = run.link
        }
        if let mentionedUserID {
            let isSelf = mentionedUserID == presentationContext.currentUserID
            value.foregroundColor = isSelf ? SynaraColor.selfMentionText : SynaraColor.accentText
            value.backgroundColor = isSelf ? SynaraColor.selfMentionFill : SynaraColor.accent.opacity(0.16)
            value.inlinePresentationIntent = (value.inlinePresentationIntent ?? []).union(.stronglyEmphasized)
        }
        output.append(value)
        if includeLinks, endsLink, mentionedUserID == nil, let link = run.link {
            var note: String?
            if opens == false {
                note = " (\(link.absoluteString))"
            } else if let host = SynaraLinkHostHint.mismatchedHost(
                text: runs[linkStart ... index].map(\.text).joined(),
                href: link.absoluteString
            ) {
                // The text reads as another site's address; say where it goes.
                note = " " + String(localized: "(link to \(host))")
            }
            if let note {
                var hint = AttributedString(note)
                hint.foregroundColor = SynaraColor.secondaryText
                output.append(hint)
            }
        }
    }
    return output
}

private struct MatrixDetailsBlockView: View {
    let block: MatrixHTMLRenderer.DetailsBlock
    let font: Font
    let presentationContext: MatrixRichTextPresentationContext
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                ForEach(identifiedMatrixSegments(block.content)) { item in
                    MatrixSemanticSegmentView(
                        segment: item.segment,
                        fallbackBody: "",
                        font: font,
                        presentationContext: presentationContext
                    )
                }
            }
            .padding(.top, SynaraSpacing.xSmall)
        } label: {
            Text(attributedRichText(block.summaryContent, presentationContext: presentationContext))
                .font(SynaraTypography.messageBody.weight(.semibold))
                .foregroundStyle(SynaraColor.primaryText)
                .lineLimit(nil)
        }
        .tint(SynaraColor.secondaryText)
    }
}

private struct MatrixCodeBlockView: View {
    let block: MatrixHTMLRenderer.CodeBlock

    private var code: String {
        block.code
    }

    private var lineNumbers: String {
        let count = MatrixHTMLRenderer.codeLineCount(code)
        return (1 ... count).map(String.init).joined(separator: "\n")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(block.language ?? String(localized: "Code"))
                    .font(SynaraTypography.chipLabel)
                    .foregroundStyle(SynaraColor.primaryText)

                Spacer()

                Button {
                    #if canImport(UIKit)
                        UIPasteboard.general.string = code
                    #endif
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .font(SynaraTypography.chipLabel)
                .buttonStyle(.plain)
                .foregroundStyle(SynaraColor.accent)
                .accessibilityLabel("Copy code")
                .accessibilityIdentifier("CodeBlockCopyButton")
            }
            .padding(.horizontal, SynaraSpacing.medium)
            .padding(.vertical, SynaraSpacing.small)
            .background(SynaraColor.richTextCodeBlockBackground)

            Divider()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: SynaraSpacing.small) {
                    Text(lineNumbers)
                        .font(SynaraTypography.monoBody)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .fixedSize(horizontal: true, vertical: true)
                        .accessibilityHidden(true)

                    Text(code)
                        .font(SynaraTypography.monoBody)
                        .foregroundStyle(SynaraColor.primaryText)
                        .fixedSize(horizontal: true, vertical: true)
                }
                .padding(SynaraSpacing.medium)
            }
            .background(SynaraColor.richTextCodeBlockBackground)
        }
        .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous)
                .stroke(SynaraColor.richTextCodeBlockBorder, lineWidth: 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TimelineAvatar: View {
    let senderID: String
    let avatarURL: URL?
    let size: CGFloat
    @Environment(\.appEnvironment) private var environment
    @State private var avatarImage: UIImage?

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: SynaraRadius.avatar(size), style: .continuous)
    }

    var body: some View {
        avatarContent
            .frame(width: size, height: size)
            .clipShape(shape)
            .synaraDepth(.avatar, shape: shape, boundaryColor: SynaraColor.elevatedSurface)
            .task(id: avatarTaskID) {
                await loadAvatar()
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var avatarContent: some View {
        if let avatarImage {
            Image(uiImage: avatarImage)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(shape)
        } else {
            shape
                .fill(avatarFill)
                .overlay {
                    Text(initials)
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(Color.white)
                }
        }
    }

    @MainActor
    private func loadAvatar() async {
        avatarImage = nil

        guard let avatarURL,
              avatarURL.scheme == "mxc"
        else {
            return
        }

        let resource = MediaResource(
            id: avatarURL.absoluteString,
            filename: "\(senderID)-avatar",
            authenticatedURL: avatarURL,
            requiresAuthentication: true
        )
        if let data = await environment.mediaLoader.loadThumbnailData(
            for: resource,
            width: UInt64(max(1, Int(size * 3))),
            height: UInt64(max(1, Int(size * 3)))
        ),
            let image = UIImage(data: data)
        {
            avatarImage = image
        }
    }

    private var avatarTaskID: String {
        "\(senderID)|\(avatarURL?.absoluteString ?? "profile")"
    }

    private var initials: String {
        String(displayName.prefix(1)).uppercased()
    }

    private var displayName: String {
        guard senderID.hasPrefix("@") else {
            return senderID
        }
        return senderID
            .dropFirst()
            .split(separator: ":")
            .first
            .map(String.init) ?? senderID
    }

    private var avatarFill: Color {
        SynaraAvatarPalette.color(for: senderID)
    }
}

private struct RoomDetailsView: View {
    let roomID: String
    let fallbackTitle: String
    let onLeaveRoom: () -> Void
    let onOpenMessage: (String) -> Void
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var details: RoomDetails?
    @State private var profileName = ""
    @State private var profileTopic = ""
    @State private var canonicalAlias = ""
    @State private var alternativeAliases = ""
    @State private var selectedAvatarPhoto: PhotosPickerItem?
    @State private var inviteUserID = ""
    @State private var notificationMode: SynaraRoomNotificationMode = .default
    @State private var lastConfirmedNotificationMode: SynaraRoomNotificationMode = .default
    @State private var lastConfirmedNotificationModeRequestID = 0
    @State private var notificationModeRequestID = 0
    @State private var inFlightNotificationModeRequests = 0
    @State private var isApplyingLoadedNotificationMode = false
    @State private var message: String?
    @State private var isLoading = false
    @State private var isLeaveConfirmationPresented = false
    @State private var isRemoveAvatarConfirmationPresented = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Shared") {
                    NavigationLink {
                        RoomSharedView(roomID: roomID, onOpenMessage: onOpenMessage)
                    } label: {
                        Label("Links & Files", systemImage: "link")
                    }
                    .accessibilityIdentifier("RoomSharedLink")
                }

                Section("Personal") {
                    NavigationLink {
                        RoomNotesView(
                            roomID: roomID,
                            roomTitle: notesRoomTitle,
                            onOpenMessage: onOpenMessage
                        )
                    } label: {
                        Label("Personal Notes", systemImage: "note.text")
                    }
                    .accessibilityIdentifier("RoomPersonalNotesLink")
                }

                Section("Room") {
                    TextField("Name", text: $profileName)
                        .disabled(details?.canEditName != true || isLoading)
                        .accessibilityIdentifier("RoomProfileNameField")
                    TextField("Topic", text: $profileTopic, axis: .vertical)
                        .lineLimit(1 ... 3)
                        .disabled(details?.canEditTopic != true || isLoading)
                        .accessibilityIdentifier("RoomProfileTopicField")
                    if let message {
                        Text(message)
                            .font(SynaraTypography.supporting)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .accessibilityIdentifier("RoomDetailsMessage")
                    }
                    SettingsInfo(title: String(localized: "Room ID"), value: roomID)
                    SettingsInfo(
                        title: String(localized: "Encryption"),
                        value: details?.encryptionLabel ?? String(localized: "Unknown")
                    )
                    SettingsInfo(title: String(localized: "Members"), value: "\(details?.memberCount ?? 0)")
                    SettingsInfo(
                        title: String(localized: "Avatar"),
                        value: details?.avatarURL ?? String(localized: "None")
                    )
                }

                if let powerLevels = details?.powerLevels {
                    Section("Permissions") {
                        SettingsInfo(title: String(localized: "Your level"), value: "\(powerLevels.ownUserLevel)")
                        PermissionInfo(
                            title: String(localized: "Send messages"),
                            threshold: powerLevels.eventsDefault,
                            allowed: true
                        )
                        PermissionInfo(
                            title: String(localized: "Invite users"),
                            threshold: powerLevels.invite,
                            allowed: powerLevels.canInvite
                        )
                        PermissionInfo(
                            title: String(localized: "Change name"),
                            threshold: powerLevels.roomName,
                            allowed: powerLevels.canEditName
                        )
                        PermissionInfo(
                            title: String(localized: "Change topic"),
                            threshold: powerLevels.roomTopic,
                            allowed: powerLevels.canEditTopic
                        )
                        PermissionInfo(
                            title: String(localized: "Change avatar"),
                            threshold: powerLevels.roomAvatar,
                            allowed: powerLevels.canEditAvatar
                        )
                        PermissionInfo(
                            title: String(localized: "Moderate"),
                            threshold: powerLevels.kick,
                            allowed: powerLevels.canKick || powerLevels.canBan || powerLevels.canRedactOther
                        )
                    }
                    .accessibilityIdentifier("RoomPermissionsSection")
                }

                Section("Notifications") {
                    Picker("Mode", selection: $notificationMode) {
                        ForEach(SynaraRoomNotificationMode.allCases) { mode in
                            Text(mode.roomDetailsTitle).tag(mode)
                        }
                    }
                    .accessibilityIdentifier("RoomNotificationModePicker")
                    .onChange(of: notificationMode) { mode in
                        guard isApplyingLoadedNotificationMode == false else {
                            return
                        }
                        updateNotificationMode(mode)
                    }
                }

                Section("Members") {
                    TextField("@user:server", text: $inviteUserID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("RoomInviteUserField")
                    Button("Invite User", action: inviteUser)
                        .disabled(isLoading || inviteUserID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || details?.canInvite == false)
                        .accessibilityIdentifier("RoomInviteUserButton")
                    ForEach(details?.members ?? []) { member in
                        RoomMemberPresenceRow(
                            member: member,
                            roomID: roomID,
                            ownUserID: ownUserID,
                            powerLevels: details?.powerLevels,
                            onChanged: {
                                await loadDetails()
                            }
                        )
                    }
                }

                Section("Aliases And Avatar") {
                    TextField("#room:server", text: $canonicalAlias)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(details?.canEditAliases != true || isLoading)
                        .accessibilityIdentifier("RoomCanonicalAliasField")
                    TextField("#alias:server, #other:server", text: $alternativeAliases, axis: .vertical)
                        .lineLimit(1 ... 3)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(details?.canEditAliases != true || isLoading)
                        .accessibilityIdentifier("RoomAlternativeAliasesField")
                    PhotosPicker(selection: $selectedAvatarPhoto, matching: .images) {
                        Label("Upload Avatar", systemImage: "photo")
                    }
                    .disabled(details?.canEditAvatar != true || isLoading)
                    .accessibilityIdentifier("RoomAvatarUploadButton")
                    Button("Remove Avatar", role: .destructive) {
                        isRemoveAvatarConfirmationPresented = true
                    }
                    .disabled(details?.canEditAvatar != true || isLoading || details?.avatarURL == nil)
                    .accessibilityIdentifier("RoomAvatarRemoveButton")
                }

                Section("Danger Zone") {
                    Button("Leave Room", role: .destructive) {
                        isLeaveConfirmationPresented = true
                    }
                    .accessibilityIdentifier("LeaveRoomButton")
                }
            }
            .navigationTitle("Room Details")
            .accessibilityIdentifier("RoomDetailsScreen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: saveProfile)
                        .disabled(canSaveProfile == false)
                        .accessibilityIdentifier("RoomProfileSaveButton")
                }
            }
            .confirmationDialog(
                "Remove room avatar?",
                isPresented: $isRemoveAvatarConfirmationPresented,
                titleVisibility: .visible
            ) {
                Button("Remove Avatar", role: .destructive) {
                    removeAvatar()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This clears the room's avatar for all members.")
            }
            .confirmationDialog(
                "Leave this room?",
                isPresented: $isLeaveConfirmationPresented,
                titleVisibility: .visible
            ) {
                Button("Leave Room", role: .destructive) {
                    leaveRoom()
                }
                .accessibilityIdentifier("ConfirmLeaveRoomButton")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The room will be removed from your joined room list.")
            }
            .task {
                await loadDetails()
            }
            .onChange(of: selectedAvatarPhoto) { item in
                if let item {
                    uploadAvatar(item)
                }
            }
        }
    }

    private func loadDetails() async {
        let (requestIDAtStart, inFlightAtStart) = await MainActor.run {
            (notificationModeRequestID, inFlightNotificationModeRequests)
        }
        let loadedDetails = await environment.roomManagement.roomDetails(roomID: roomID)
        await MainActor.run {
            details = loadedDetails
            let loadedMode = loadedDetails?.notificationMode ?? .default
            if inFlightAtStart == 0 && lastConfirmedNotificationModeRequestID <= requestIDAtStart {
                lastConfirmedNotificationMode = loadedMode
                lastConfirmedNotificationModeRequestID = requestIDAtStart
            }
            if notificationModeRequestID == requestIDAtStart
                && inFlightAtStart == 0
                && inFlightNotificationModeRequests == 0
            {
                isApplyingLoadedNotificationMode = true
                notificationMode = loadedMode
                isApplyingLoadedNotificationMode = false
            }
            profileName = loadedDetails?.name ?? fallbackTitle
            profileTopic = loadedDetails?.topic ?? ""
            let aliases = loadedDetails?.aliases ?? []
            canonicalAlias = aliases.first ?? ""
            alternativeAliases = aliases.dropFirst().joined(separator: ", ")
        }
    }

    private var notesRoomTitle: String {
        let loadedName = details?.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let loadedName, loadedName.isEmpty == false, loadedName != roomID else {
            return fallbackTitle
        }
        return loadedName
    }

    private var ownUserID: String? {
        if case .signedIn(let session) = environment.session.currentState {
            return session.userID
        }
        return nil
    }

    private var profileNameChange: String? {
        guard details?.canEditName == true else {
            return nil
        }
        let trimmedName = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedName != details?.name else {
            return nil
        }
        return trimmedName
    }

    private var profileTopicChange: String? {
        guard details?.canEditTopic == true else {
            return nil
        }
        let trimmedTopic = profileTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedTopic != (details?.topic ?? "") else {
            return nil
        }
        return trimmedTopic
    }

    private var canSaveProfile: Bool {
        guard isLoading == false else {
            return false
        }
        if let profileNameChange, profileNameChange.isEmpty {
            return false
        }
        return profileNameChange != nil || profileTopicChange != nil || aliasChange != nil
    }

    private var aliasChange: (canonical: String?, alternatives: [String])? {
        guard details?.canEditAliases == true else {
            return nil
        }

        let canonical = canonicalAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        let alternatives = alternativeAliases
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.isEmpty == false }
        let current = details?.aliases ?? []
        let updated = (canonical.isEmpty ? [] : [canonical]) + alternatives
        guard updated != current else {
            return nil
        }
        return (canonical.isEmpty ? nil : canonical, alternatives)
    }

    private func saveProfile() {
        isLoading = true
        Task {
            do {
                try await environment.roomManagement.updateRoomProfile(
                    RoomProfileUpdateRequest(
                        roomID: roomID,
                        name: profileNameChange,
                        topic: profileTopicChange,
                        canonicalAlias: aliasChange?.canonical,
                        alternativeAliases: aliasChange?.alternatives
                    )
                )
                await loadDetails()
                await MainActor.run {
                    message = String(localized: "Profile updated.")
                    isLoading = false
                }
            } catch let error as RoomManagementError {
                await MainActor.run {
                    message = error.localizedDescription
                    isLoading = false
                }
            } catch {
                await MainActor.run {
                    message = RoomManagementError.failed.localizedDescription
                    isLoading = false
                }
            }
        }
    }

    private func updateNotificationMode(_ mode: SynaraRoomNotificationMode) {
        notificationModeRequestID &+= 1
        inFlightNotificationModeRequests += 1
        let requestID = notificationModeRequestID
        Task {
            do {
                try await environment.roomManagement.setNotificationMode(mode, roomID: roomID)
                await MainActor.run {
                    inFlightNotificationModeRequests = max(0, inFlightNotificationModeRequests - 1)
                    if requestID > lastConfirmedNotificationModeRequestID {
                        lastConfirmedNotificationModeRequestID = requestID
                        lastConfirmedNotificationMode = mode
                    }
                    guard requestID == notificationModeRequestID else { return }
                    message = String(localized: "Notification mode updated.")
                }
            } catch {
                await MainActor.run {
                    inFlightNotificationModeRequests = max(0, inFlightNotificationModeRequests - 1)
                    guard requestID == notificationModeRequestID else { return }
                    isApplyingLoadedNotificationMode = true
                    notificationMode = lastConfirmedNotificationMode
                    isApplyingLoadedNotificationMode = false
                    message = RoomManagementError.failed.localizedDescription
                }
            }
        }
    }

    private func inviteUser() {
        let userID = inviteUserID
        isLoading = true
        Task {
            do {
                try await environment.roomManagement.inviteUser(roomID: roomID, userID: userID)
                await MainActor.run {
                    inviteUserID = ""
                    message = String(localized: "Invitation sent.")
                    isLoading = false
                }
            } catch let error as RoomManagementError {
                await MainActor.run {
                    message = error.localizedDescription
                    isLoading = false
                }
            } catch {
                await MainActor.run {
                    message = RoomManagementError.failed.localizedDescription
                    isLoading = false
                }
            }
        }
    }

    private func uploadAvatar(_ item: PhotosPickerItem) {
        isLoading = true
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self), data.isEmpty == false else {
                    throw RoomManagementError.failed
                }
                try await environment.roomManagement.updateRoomProfile(
                    RoomProfileUpdateRequest(
                        roomID: roomID,
                        name: nil,
                        topic: nil,
                        avatar: .upload(data: data, mimeType: "image/jpeg")
                    )
                )
                await loadDetails()
                await MainActor.run {
                    selectedAvatarPhoto = nil
                    message = String(localized: "Avatar updated.")
                    isLoading = false
                }
            } catch let error as RoomManagementError {
                await MainActor.run {
                    selectedAvatarPhoto = nil
                    message = error.localizedDescription
                    isLoading = false
                }
            } catch {
                await MainActor.run {
                    selectedAvatarPhoto = nil
                    message = RoomManagementError.failed.localizedDescription
                    isLoading = false
                }
            }
        }
    }

    private func removeAvatar() {
        isLoading = true
        Task {
            do {
                try await environment.roomManagement.updateRoomProfile(
                    RoomProfileUpdateRequest(
                        roomID: roomID,
                        name: nil,
                        topic: nil,
                        avatar: .remove
                    )
                )
                await loadDetails()
                await MainActor.run {
                    message = String(localized: "Avatar removed.")
                    isLoading = false
                }
            } catch {
                await MainActor.run {
                    message = RoomManagementError.failed.localizedDescription
                    isLoading = false
                }
            }
        }
    }

    private func leaveRoom() {
        isLoading = true
        Task {
            do {
                try await environment.roomManagement.leaveRoom(roomID: roomID)
                await MainActor.run {
                    onLeaveRoom()
                }
            } catch {
                await MainActor.run {
                    message = RoomManagementError.failed.localizedDescription
                    isLoading = false
                }
            }
        }
    }
}

private extension SynaraRoomNotificationMode {
    /// Picker copy; `rawValue` stays the stable identifier.
    var roomDetailsTitle: String {
        switch self {
        case .default:
            return String(localized: "Default")
        case .allMessages:
            return String(localized: "All")
        case .mentionsOnly:
            return String(localized: "Mentions")
        case .mute:
            return String(localized: "Mute")
        }
    }
}

private struct RoomMemberPresenceRow: View {
    let member: RoomMemberSummary
    let roomID: String
    let ownUserID: String?
    let powerLevels: RoomPowerLevelSummary?
    let onChanged: () async -> Void
    @Environment(\.appEnvironment) private var environment
    @State private var presence: SharedCorePresence?
    @State private var userStatus: SharedCoreUserStatusSnapshot?
    @State private var isActionsPresented = false

    var body: some View {
        Button {
            isActionsPresented = true
        } label: {
            VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                Text(member.title)
                    .font(SynaraTypography.body)
                    .foregroundStyle(SynaraColor.primaryText)
                Text(presence?.displayName ?? member.membership.displayName)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.secondaryText)
                if let status = userStatus?.userStatus {
                    let label = [status.emoji, status.text]
                        .filter { $0.isEmpty == false }
                        .joined(separator: " ")
                    if label.isEmpty == false {
                        Text(label)
                            .font(SynaraTypography.supporting)
                            .foregroundStyle(SynaraColor.secondaryText)
                    }
                }
                if userStatus?.inCall != nil {
                    Text("In a call")
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.accentText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("RoomMemberRow-\(member.userID)")
        .sheet(isPresented: $isActionsPresented) {
            RoomMemberActionsView(
                roomID: roomID,
                member: member,
                ownUserID: ownUserID,
                powerLevels: powerLevels,
                onChanged: onChanged
            )
        }
        .task(id: member.userID) {
            presence = await environment.matrix.presence(userID: member.userID)
            userStatus = await environment.matrix.userStatus(userID: member.userID)
        }
    }
}

private struct PermissionInfo: View {
    let title: String
    let threshold: Int64
    let allowed: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                Text(title)
                    .font(SynaraTypography.body)
                    .foregroundStyle(SynaraColor.primaryText)
                Text("Requires \(threshold)")
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.secondaryText)
            }

            Spacer()

            SynaraStatusChip(
                title: allowed ? String(localized: "Allowed") : String(localized: "Restricted"),
                tint: allowed ? SynaraColor.success : SynaraColor.warning,
                textColor: allowed ? SynaraColor.successText : SynaraColor.warningText,
                systemImage: allowed ? "checkmark.circle" : "lock"
            )
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SettingsInfo: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
            Text(title)
                .font(SynaraTypography.messageMeta)
                .foregroundStyle(SynaraColor.secondaryText)
            Text(value)
                .font(SynaraTypography.body)
                .foregroundStyle(SynaraColor.primaryText)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(value)")
    }
}

private struct CryptoRecoveryBanner: View {
    private var tint: Color {
        status.unableToDecryptCount > 0 || status.recovery == .incomplete
            ? SynaraColor.warning : SynaraColor.accent
    }

    let status: RoomCryptoStatus
    let onRetry: () -> Void
    let onReviewSecurity: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            HStack(alignment: .top, spacing: SynaraSpacing.small) {
                Label(status.cryptoBannerTitle, systemImage: status.unableToDecryptCount > 0 || status.recovery == .incomplete ? "lock.trianglebadge.exclamationmark" : "lock.shield")
                    .font(SynaraTypography.emphasis)
                    .foregroundStyle(SynaraColor.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(SynaraTypography.chipLabel)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle().inset(by: -10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss encryption banner")
                .accessibilityIdentifier("EncryptedRecoveryDismissButton")
            }

            Text(status.cryptoBannerDetail)
                .font(SynaraTypography.supporting)
                .foregroundStyle(SynaraColor.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: SynaraSpacing.small) {
                if status.unableToDecryptCount > 0 {
                    Button("Retry Decryption", action: onRetry)
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("EncryptedRecoveryRetryButton")
                }
                Button("Review Security", action: onReviewSecurity)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("EncryptedRecoverySettingsButton")
            }
        }
        .padding(SynaraSpacing.medium)
        .synaraCard(fill: tint.opacity(0.10), stroke: tint)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("EncryptedRecoveryBanner")
    }
}

/// Mentions are matrix.to user links, painted as pills in the message text.
enum TimelineMentionPolicy {
    /// The user a matrix.to link points at ("@ada:example.org"), or nil for
    /// rooms, events and other links.
    static func userID(inPermalink url: URL) -> String? {
        guard url.host?.lowercased() == "matrix.to", let fragment = url.fragment else {
            return nil
        }
        let path = fragment.hasPrefix("/") ? String(fragment.dropFirst()) : fragment
        let first = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
        let decoded = first.removingPercentEncoding ?? first
        guard decoded.hasPrefix("@"), decoded.contains(":"), decoded.contains("/") == false else {
            return nil
        }
        return decoded
    }

    /// The name a user mention shows. It names the user the link targets:
    /// their display name in the room, or their Matrix ID. The sender's link
    /// text is not shown, so a link to `@mallory:evil` written as
    /// "@admin:yourserver" cannot read as someone else. Without a known name
    /// the short form is used only when the sender wrote exactly that.
    /// Matches desktop's `nativeMentionLabel`.
    static func label(userID: String, senderText: String, names: [String: String]) -> String {
        if let name = names[userID]?.trimmingCharacters(in: .whitespacesAndNewlines), name.isEmpty == false {
            return name
        }
        let written = senderText.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = written.hasPrefix("@") ? String(written.dropFirst()) : written
        let localpart = userID.dropFirst()
            .split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? ""
        if localpart.isEmpty == false, bare.lowercased() == localpart.lowercased() {
            return localpart
        }
        return userID
    }

    private static let mentionLink = try? NSRegularExpression(
        pattern: #"matrix\.to/#/((?:@|%40)[^"'\s<>?/]+)"#,
        options: [.caseInsensitive]
    )

    /// The entries of `names` for the users a formatted body mentions, so a
    /// row carries only the names it shows.
    static func names(mentionedInHTML html: String?, from names: [String: String]) -> [String: String] {
        guard let html, names.isEmpty == false, let mentionLink,
              html.range(of: "matrix.to", options: .caseInsensitive) != nil
        else {
            return [:]
        }
        let ns = html as NSString
        var mentioned: [String: String] = [:]
        for match in mentionLink.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let raw = ns.substring(with: match.range(at: 1))
            let userID = raw.removingPercentEncoding ?? raw
            if let name = names[userID] {
                mentioned[userID] = name
            }
        }
        return mentioned
    }

    /// A mention's pill text: "@Name", with hair spaces so its fill has room.
    static func pillLabel(_ text: String) -> String {
        let name = text.trimmingCharacters(in: .whitespaces)
        return "\u{200A}" + (name.hasPrefix("@") ? name : "@" + name) + "\u{200A}"
    }
}

private struct TimelineRow: View {
    var roomID: String = ""
    let item: TimelineItem
    let currentUserID: String
    /// The message's clock time, formatted once by the row builder.
    let timeText: String
    let isGroupedWithPrevious: Bool
    let animateSend: Bool
    let replyPreview: TimelineReplyPreview?
    let replyCount: Int
    let availability: EventActionAvailability
    let onReply: () -> Void
    let onReplyInThread: () -> Void
    let onOpenThread: () -> Void
    let isInlineThreadMode: Bool
    let isThreadExpanded: Bool
    let inlineThread: AnyView?
    let onEdit: () -> Void
    let onRedact: () -> Void
    /// Adds or removes the user's reaction with this key.
    let onToggleReaction: (String) -> Void
    /// The long-press menu's quick reactions (most-used emoji).
    @ObservedObject var quickReactions: TimelineQuickReactionStore
    let onReport: () -> Void
    let onForward: () -> Void
    /// Saves the message to Later; nil where it cannot be saved.
    var onSaveToLater: (() -> Void)? = nil
    /// Speaks a locally sanitized voice summary via Live Voice; nil when unconfigured or non-text.
    var onVoiceSummary: (() -> Void)? = nil
    let onPollVote: ([String]) async -> Bool
    let onDeclineCall: () async -> Bool
    let onPinToNotes: () -> Void
    let onOpenMedia: (MediaResource) -> Void
    let onAgentAction: (SynaraAgentCardAction) -> Void
    let onAgentApprovalReaction: (String) -> Void
    var isAgentApprovalBusy: Bool = false
    let onRetryFailedSend: () -> Void
    var onDiscardFailedSend: () -> Void = {}
    /// Display names for this message's reaction senders, by user id.
    var reactorNames: [String: String] = [:]
    /// Display names of the users this message mentions, by user id.
    var mentionNames: [String: String] = [:]
    /// Opens the Reactions sheet on a reaction key (nil: the first one);
    /// nil where the sheet is unavailable.
    var onShowReactions: ((String?) -> Void)?
    /// Scrolls to the message this one replies to; nil where the quote
    /// cannot be followed.
    var onOpenReplyTarget: ((String) -> Void)? = nil
    /// Who has replied in this message's thread (loaded window), oldest first.
    var threadParticipants: [TimelineThreadParticipant] = []
    /// When the newest loaded thread reply arrived.
    var lastReplyAt: Date? = nil
    /// Answers this row's question card through Core; true when sent. Nil
    /// renders the card read-only.
    var onAgentQuestionAnswer: ((SynaraAgentQuestionAnswer) async -> Bool)? = nil
    /// This account's latest loaded reply to this row's question card.
    var ownQuestionReply: String? = nil
    /// Whether this room is trusted for automatic link previews (DM or invite-only).
    var isTrustedLinkPreviewRoom: Bool = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.appEnvironment) private var environment
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControlEnabled
    @State private var isSelectingText = false
    /// A GIF link that failed to load shows as its link instead.
    @State private var failedInlineGifURL: String?
    @State private var isDeclinePending = false
    @ScaledMetric(relativeTo: .footnote) private var reactionPillHeight = ReactionPill.baseHeight
    @ScaledMetric(relativeTo: .body) private var reactionPillEmojiSize = ReactionPill.baseEmojiSize

    @State private var settingsVersion = 0
    @State private var manuallyLoadedMedia = false

    private var shouldHideSystemNotice: Bool {
        _ = settingsVersion
        switch item.systemNoticeCategory {
        case .profile:
            return environment.settings.bool(for: RichLinkSettings.hideProfileChangesKey)
        case .membership:
            return environment.settings.bool(for: RichLinkSettings.hideMembershipChangesKey)
        case .state:
            return false
        }
    }

    private var shouldAutoLoadMedia: Bool {
        _ = settingsVersion
        return environment.settings.bool(for: RichLinkSettings.loadMediaAutomaticallyKey)
    }

    var body: some View {
        Group {
            if case let .systemNotice(text) = item.kind {
                if shouldHideSystemNotice {
                    EmptyView()
                } else {
                    TimelineSystemNoticeRow(text: text, timestamp: item.timestamp, eventID: item.eventID)
                }
            } else {
                messageRow
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .synaraSettingsDidChange)) { _ in
            settingsVersion &+= 1
        }
    }

    /// The sender's member sheet (Send message, Ignore, moderation), the one
    /// a mention of them opens. Nil where no room screen supplies it.
    @Environment(\.synaraOpenUserProfile) private var openUserProfile

    private func openSenderProfile() {
        guard item.senderID.isEmpty == false else { return }
        openUserProfile?(item.senderID)
    }

    @ViewBuilder
    private var messageRow: some View {
        let row = HStack(alignment: .top, spacing: rowHorizontalSpacing) {
            if isGroupedWithPrevious {
                if groupedLeadingGutter > 0 {
                    Color.clear
                        .frame(width: groupedLeadingGutter, height: 1)
                }
            } else {
                // A touch target only: the name beside it is the control
                // VoiceOver reaches, and it opens the same profile.
                TimelineAvatar(senderID: item.senderID, avatarURL: item.senderAvatarURL, size: avatarSize)
                    .contentShape(Rectangle())
                    .onTapGesture { openSenderProfile() }
            }

            VStack(alignment: .leading, spacing: 2) {
                if isGroupedWithPrevious == false {
                    HStack(alignment: .center, spacing: SynaraSpacing.small) {
                        HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.small) {
                            Button(action: openSenderProfile) {
                                Text(senderDisplayName)
                                    .font(SynaraTypography.messageSender)
                                    .foregroundStyle(SynaraColor.headingText)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            .disabled(openUserProfile == nil)
                            .accessibilityHint(Text("Shows this person's profile and actions"))
                            .accessibilityIdentifier("TimelineSenderName-\(item.id)")
                            Text(timeText)
                                .font(SynaraTypography.messageTime)
                                .foregroundStyle(SynaraColor.secondaryText)
                        }

                        Spacer(minLength: SynaraSpacing.xSmall)

                        // Long-press carries the actions; a
                        // visible button on every message only adds noise.
                        // VoiceOver and Switch Control keep it as their way in.
                        if showsActionsButton {
                            Menu {
                                messageActions
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(SynaraColor.secondaryText)
                                    .frame(width: 28, height: 28)
                                    .background(SynaraColor.elevatedSurface)
                                    .clipShape(Circle())
                                    .synaraDepth(.layered, shape: Circle())
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Message actions")
                            // A one-element row offers these as custom actions.
                            .accessibilityHidden(combinesAccessibilityChildren)
                            .accessibilityIdentifier("TimelineItemActions-\(item.eventID)")
                        }
                    }
                }

                messageContent
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Messages from one sender sit close; a new sender starts a clear gap.
        .padding(.top, isGroupedWithPrevious ? 2 : SynaraSpacing.medium)
        .accessibilityElement(children: accessibilityChildBehavior)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityHint(accessibilityHint)
        .accessibilityActions {
            ForEach(accessibilityActionList, id: \.title) { action in
                Button(action.title) { performAccessibilityAction(action) }
            }
        }
        .accessibilityIdentifier("TimelineItem-\(item.eventID)")
        .modifier(OpenReplyTargetAccessibilityAction(
            targetEventID: item.replyToEventID.map { replyPreview?.eventID ?? $0 },
            onOpen: onOpenReplyTarget
        ))
        .sheet(isPresented: $isSelectingText) {
            if let copyPayload = TimelineMessageCopy.payload(for: item) {
                MessageTextSelectionSheet(payload: copyPayload)
            }
        }

        VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
            withFailedRetryAccessibilityAction(row)
                .synaraSendSlideIn(isEnabled: animateSend, fromTrailing: isOutgoing)
            if item.deliveryStatus == .failed, availability.canEdit {
                failedMessageEditButton
            }
        }
    }

    @ViewBuilder
    private func withFailedRetryAccessibilityAction<Content: View>(_ content: Content) -> some View {
        let canRetry = TimelineRowAccessibility.retryActionTitle(
            deliveryStatus: item.presentedDeliveryStatus
        ) != nil && OutgoingSendPolicy.canRetry(item)
        let canDiscard = isOutgoing && OutgoingSendPolicy.canDiscard(item)
        if canRetry && canDiscard {
            content
                .accessibilityAction(named: Text("Retry"), onRetryFailedSend)
                .accessibilityAction(named: Text("Discard"), onDiscardFailedSend)
        } else if canRetry {
            content.accessibilityAction(named: Text("Retry"), onRetryFailedSend)
        } else if canDiscard {
            content.accessibilityAction(named: Text("Discard"), onDiscardFailedSend)
        } else {
            content
        }
    }

    /// Retry for a failed own message whose cause can succeed on retry.
    private var bubbleRetryAction: (() -> Void)? {
        item.presentedDeliveryStatus == .failed && OutgoingSendPolicy.canRetry(item)
            ? onRetryFailedSend
            : nil
    }

    /// Discard for a failed own message (pending, or SDK local echo).
    private var bubbleDiscardAction: (() -> Void)? {
        item.presentedDeliveryStatus == .failed && isOutgoing && OutgoingSendPolicy.canDiscard(item)
            ? onDiscardFailedSend
            : nil
    }

    /// The long-press menu, in the desktop action rail's order: React,
    /// Reply, Reply in Thread, Edit, Forward, Save to Later, then Copy,
    /// Select Text, Pin, and the destructive actions behind a divider.
    @ViewBuilder
    private var messageActions: some View {
        if isOutgoing, OutgoingSendPolicy.canDiscard(item) {
            Button("Discard Unsent Message", systemImage: "trash", role: .destructive) {
                onDiscardFailedSend()
            }
            .accessibilityIdentifier("TimelineItemDiscard-\(item.eventID)")
        }
        if item.isAgentApproval == false,
           TimelineReactionTogglePolicy.canToggle(availability: availability, ownership: item.reactionOwnership) {
            quickReactionMenu
        }
        if availability.canReply {
            Button("Reply", systemImage: "arrowshape.turn.up.left", action: onReply)
            Button("Reply in Thread", systemImage: "text.bubble", action: onReplyInThread)
                .accessibilityIdentifier("TimelineItemReplyInThread-\(item.eventID)")
        }
        if replyCount > 0 {
            Button("Open Thread", systemImage: "bubble.left.and.bubble.right", action: onOpenThread)
        }
        if availability.canEdit {
            Button("Edit", systemImage: "pencil", action: onEdit)
        }
        if availability.canForward {
            Button("Forward", systemImage: "arrowshape.turn.up.right", action: onForward)
                .accessibilityIdentifier("TimelineItemForward-\(item.eventID)")
        }
        if let onSaveToLater {
            // Later's glyph on both clients (DS-7, DS-9).
            Button("Save to Later", systemImage: "bookmark", action: onSaveToLater)
                .accessibilityIdentifier("TimelineItemSaveToLater-\(item.eventID)")
        }
        if let copyPayload = TimelineMessageCopy.payload(for: item) {
            Button("Copy", systemImage: "doc.on.doc") {
                TimelineMessageCopy.copyToPasteboard(copyPayload)
            }
            .accessibilityIdentifier("TimelineItemCopy-\(item.eventID)")
            Button("Select Text", systemImage: "text.cursor") {
                isSelectingText = true
            }
            .accessibilityIdentifier("TimelineItemSelectText-\(item.eventID)")
        }
        if let onVoiceSummary {
            Button("Voice Summary", systemImage: "waveform", action: onVoiceSummary)
                .accessibilityIdentifier("TimelineItemVoiceSummary-\(item.eventID)")
        }
        if TimelinePinActionAvailability.forItem(item).canPinToPrivateNotes {
            Button("Pin to Notes", systemImage: "note.text.badge.plus", action: onPinToNotes)
                .accessibilityIdentifier("TimelineItemPinToNotes-\(item.eventID)")
        }
        if item.reactions.isEmpty == false, let onShowReactions {
            Button("View Reactions", systemImage: "person.2") {
                onShowReactions(nil)
            }
            .accessibilityIdentifier("TimelineItemViewReactions-\(item.eventID)")
        }
        if availability.canDeclineCall {
            Button("Decline Call", systemImage: "phone.down.fill", role: .destructive) {
                guard isDeclinePending == false else { return }
                isDeclinePending = true
                Task { @MainActor in
                    _ = await onDeclineCall()
                    isDeclinePending = false
                }
            }
                .disabled(isDeclinePending)
                .accessibilityIdentifier("TimelineItemDeclineCall-\(item.eventID)")
        }
        if availability.canReport || availability.canRedact {
            Divider()
        }
        if availability.canReport {
            Button("Report", systemImage: "exclamationmark.bubble", role: .destructive, action: onReport)
                .accessibilityIdentifier("TimelineItemReport-\(item.eventID)")
        }
        if availability.canRedact {
            Button("Delete", systemImage: "trash", role: .destructive, action: onRedact)
        }
    }

    #if canImport(UIKit)
    private func buildUIKitMessageMenu() -> UIMenu? {
        var elements: [UIMenuElement] = []

        if isOutgoing, OutgoingSendPolicy.canDiscard(item) {
            let discard = UIAction(
                title: String(localized: "Discard Unsent Message"),
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { _ in
                onDiscardFailedSend()
            }
            discard.accessibilityIdentifier = "TimelineItemDiscard-\(item.eventID)"
            elements.append(discard)
        }

        if item.isAgentApproval == false,
           TimelineReactionTogglePolicy.canToggle(availability: availability, ownership: item.reactionOwnership) {
            let reactionActions = quickReactions.keys.map { key -> UIAction in
                let accessibility = TimelineRowAccessibility.Action.toggleReaction(
                    key: key,
                    isOwn: item.reactionOwnership.contains(key)
                )
                let action = UIAction(title: key) { _ in
                    onToggleReaction(key)
                }
                action.accessibilityLabel = accessibility.title
                action.accessibilityIdentifier = "QuickReaction-\(key)"
                return action
            }
            if #available(iOS 17.0, *) {
                elements.append(UIMenu(title: "", options: [.displayInline, .displayAsPalette], children: reactionActions))
            } else {
                elements.append(UIMenu(
                    title: String(localized: "React"),
                    image: UIImage(systemName: "face.smiling"),
                    children: reactionActions
                ))
            }
        }

        if availability.canReply {
            elements.append(UIAction(
                title: String(localized: "Reply"),
                image: UIImage(systemName: "arrowshape.turn.up.left")
            ) { _ in
                onReply()
            })
            let replyInThread = UIAction(
                title: String(localized: "Reply in Thread"),
                image: UIImage(systemName: "text.bubble")
            ) { _ in
                onReplyInThread()
            }
            replyInThread.accessibilityIdentifier = "TimelineItemReplyInThread-\(item.eventID)"
            elements.append(replyInThread)
        }

        if replyCount > 0 {
            elements.append(UIAction(
                title: String(localized: "Open Thread"),
                image: UIImage(systemName: "bubble.left.and.bubble.right")
            ) { _ in
                onOpenThread()
            })
        }

        if availability.canEdit {
            elements.append(UIAction(
                title: String(localized: "Edit"),
                image: UIImage(systemName: "pencil")
            ) { _ in
                onEdit()
            })
        }

        if availability.canForward {
            let forward = UIAction(
                title: String(localized: "Forward"),
                image: UIImage(systemName: "arrowshape.turn.up.right")
            ) { _ in
                onForward()
            }
            forward.accessibilityIdentifier = "TimelineItemForward-\(item.eventID)"
            elements.append(forward)
        }

        if let onSaveToLater {
            let saveToLater = UIAction(
                title: String(localized: "Save to Later"),
                image: UIImage(systemName: "bookmark")
            ) { _ in
                onSaveToLater()
            }
            saveToLater.accessibilityIdentifier = "TimelineItemSaveToLater-\(item.eventID)"
            elements.append(saveToLater)
        }

        if let copyPayload = TimelineMessageCopy.payload(for: item) {
            let copy = UIAction(
                title: String(localized: "Copy"),
                image: UIImage(systemName: "doc.on.doc")
            ) { _ in
                TimelineMessageCopy.copyToPasteboard(copyPayload)
            }
            copy.accessibilityIdentifier = "TimelineItemCopy-\(item.eventID)"
            elements.append(copy)

            let selectText = UIAction(
                title: String(localized: "Select Text"),
                image: UIImage(systemName: "text.cursor")
            ) { _ in
                isSelectingText = true
            }
            selectText.accessibilityIdentifier = "TimelineItemSelectText-\(item.eventID)"
            elements.append(selectText)
        }

        if let onVoiceSummary {
            let voiceSummary = UIAction(
                title: String(localized: "Voice Summary"),
                image: UIImage(systemName: "waveform")
            ) { _ in
                onVoiceSummary()
            }
            voiceSummary.accessibilityIdentifier = "TimelineItemVoiceSummary-\(item.eventID)"
            elements.append(voiceSummary)
        }

        if TimelinePinActionAvailability.forItem(item).canPinToPrivateNotes {
            let pin = UIAction(
                title: String(localized: "Pin to Notes"),
                image: UIImage(systemName: "note.text.badge.plus")
            ) { _ in
                onPinToNotes()
            }
            pin.accessibilityIdentifier = "TimelineItemPinToNotes-\(item.eventID)"
            elements.append(pin)
        }

        if item.reactions.isEmpty == false, let onShowReactions {
            let viewReactions = UIAction(
                title: String(localized: "View Reactions"),
                image: UIImage(systemName: "person.2")
            ) { _ in
                onShowReactions(nil)
            }
            viewReactions.accessibilityIdentifier = "TimelineItemViewReactions-\(item.eventID)"
            elements.append(viewReactions)
        }

        if availability.canDeclineCall {
            var attrs: UIMenuElement.Attributes = .destructive
            if isDeclinePending {
                attrs.insert(.disabled)
            }
            let decline = UIAction(
                title: String(localized: "Decline Call"),
                image: UIImage(systemName: "phone.down.fill"),
                attributes: attrs
            ) { _ in
                guard isDeclinePending == false else { return }
                isDeclinePending = true
                Task { @MainActor in
                    _ = await onDeclineCall()
                    isDeclinePending = false
                }
            }
            decline.accessibilityIdentifier = "TimelineItemDeclineCall-\(item.eventID)"
            elements.append(decline)
        }

        var destructiveElements: [UIMenuElement] = []
        if availability.canReport {
            let report = UIAction(
                title: String(localized: "Report"),
                image: UIImage(systemName: "exclamationmark.bubble"),
                attributes: .destructive
            ) { _ in
                onReport()
            }
            report.accessibilityIdentifier = "TimelineItemReport-\(item.eventID)"
            destructiveElements.append(report)
        }
        if availability.canRedact {
            destructiveElements.append(UIAction(
                title: String(localized: "Delete"),
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { _ in
                onRedact()
            })
        }
        if destructiveElements.isEmpty == false {
            elements.append(UIMenu(title: "", options: .displayInline, children: destructiveElements))
        }

        guard elements.isEmpty == false else { return nil }
        return UIMenu(title: "", children: elements)
    }
    #endif

    /// Plain text carries the edited marker inline; everything else needs
    /// its own line.
    private var showsSeparateEditedMarker: Bool {
        guard case .text = item.kind, inlineGif == nil, item.poll == nil, approvalPrompt == nil else {
            return true
        }
        return false
    }

    /// "N replies" with the people in the thread and how fresh it is; the
    /// chevron turns to expand/collapse in inline mode.
    private var threadChip: some View {
        Button(action: onOpenThread) {
            HStack(spacing: SynaraSpacing.small) {
                if threadParticipants.isEmpty == false {
                    HStack(spacing: -6) {
                        ForEach(threadParticipants.prefix(3)) { participant in
                            TimelineAvatar(senderID: participant.userID, avatarURL: participant.avatarURL, size: SynaraAvatarSize.rowGlyph)
                                .overlay {
                                    RoundedRectangle(cornerRadius: SynaraRadius.avatar(SynaraAvatarSize.rowGlyph), style: .continuous)
                                        .strokeBorder(SynaraColor.surface, lineWidth: 1.5)
                                }
                        }
                    }
                    .accessibilityHidden(true)
                } else {
                    Image(systemName: "text.bubble")
                        .font(SynaraTypography.messageTime.weight(.semibold))
                        .foregroundStyle(SynaraColor.accentText)
                        .accessibilityHidden(true)
                }
                Text(TimelineRowAccessibility.replyCountLabel(replyCount))
                    .font(SynaraTypography.messageTime.weight(.semibold))
                    .foregroundStyle(SynaraColor.accentText)
                if let lastReplyText {
                    Text(lastReplyText)
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .lineLimit(1)
                }
                Image(systemName: isInlineThreadMode ? (isThreadExpanded ? "chevron.up" : "chevron.down") : "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SynaraColor.tertiaryText)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: SynaraHitTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ThreadButton-\(item.eventID)")
        .accessibilityHint(threadChipHint)
        .accessibilityValue(isInlineThreadMode ? (isThreadExpanded ? "Expanded" : "Collapsed") : "")
    }

    /// "Last reply 2 hours ago", from the newest loaded reply.
    private var lastReplyText: String? {
        guard let lastReplyAt else { return nil }
        let relative = TimelineRelativeTime.text(for: lastReplyAt)
        return String(localized: "Last reply \(relative)")
    }

    private var threadChipHint: String {
        guard isInlineThreadMode else {
            return String(localized: "Opens the thread.")
        }
        return isThreadExpanded ? String(localized: "Collapses the replies.") : String(localized: "Shows the replies.")
    }

    private var failedMessageEditButton: some View {
        HStack(spacing: rowHorizontalSpacing) {
            Color.clear
                .frame(width: isGroupedWithPrevious ? groupedLeadingGutter : avatarSize, height: 1)
            Button(action: onEdit) {
                Label("Edit", systemImage: "pencil")
                    .font(SynaraTypography.chipLabel)
                    .foregroundStyle(SynaraColor.accentText)
                    .padding(.horizontal, SynaraSpacing.small)
                    .padding(.vertical, SynaraSpacing.xSmall)
                    .background(SynaraColor.accent.opacity(0.12))
                    .clipShape(Capsule())
                    .frame(minWidth: SynaraHitTarget.minimum, minHeight: SynaraHitTarget.minimum)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit unsent message")
            .accessibilityIdentifier("TimelineItemEdit-\(item.eventID)")
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var messageContent: some View {
        let content = VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            if let replyToEventID = item.replyToEventID {
                replyQuoteLabel(for: replyToEventID)
            }

            bubbleWrappedBodyContent
                // Flat rows have no fill to hit: the whole message width
                // answers a long-press, not only its glyphs. Present the native
                // options menu directly without lifting a message preview card.
                .contentShape(.interaction, Rectangle())
                .modifier(TimelineMessageLongPressMenuModifier(buildMenu: buildUIKitMessageMenu))

            // Plain text carries "(edited)" inline after its body; other
            // kinds (HTML, media, polls) show it as a quiet line below.
            if item.isEdited, showsSeparateEditedMarker {
                Text(TimelineEditedMarker.text)
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.tertiaryText)
                    .accessibilityHidden(true)
            }

            if let xPostLink {
                XPostEmbedView(url: xPostLink)
            } else if let facebookVideoLink {
                FacebookVideoEmbedView(url: facebookVideoLink)
            } else if let linkPreviewURL {
                let mode = LinkPreviewMode.resolve(from: environment.settings)
                LinkPreviewEmbedView(
                    url: linkPreviewURL,
                    automatic: mode == .always || (mode == .trusted && isTrustedLinkPreviewRoom)
                )
            }

            if item.reactions.isEmpty == false, item.isAgentApproval == false {
                let canToggleReactions = TimelineReactionTogglePolicy.canToggle(
                    availability: availability,
                    ownership: item.reactionOwnership
                )
                // Pills wrap onto new rows; the add pill is always last.
                TimelineFlowLayout(itemSpacing: SynaraSpacing.small, rowSpacing: 6) {
                    ForEach(Array(item.reactions.keys.sorted().enumerated()), id: \.element) { index, reaction in
                        ReactionPill(
                            title: reaction,
                            count: item.reactions[reaction] ?? 0,
                            isSelected: item.reactionOwnership.contains(reaction),
                            accessibilityText: reactionPillAccessibilityLabel(reaction),
                            animationIndex: index,
                            onToggle: canToggleReactions ? { onToggleReaction(reaction) } : nil,
                            onShowSenders: onShowReactions.map { show in { show(reaction) } }
                        )
                    }
                    if canToggleReactions {
                        addReactionPill
                    }
                }
            }

            if replyCount > 0 {
                threadChip
            }

            if let inlineThread {
                inlineThread
            }
        }

        content
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var bubbleWrappedBodyContent: some View {
        if let poll = item.poll {
            SynaraMessageBubble(
                alignment: bubbleAlignment,
                variant: .standard,
                depth: SynaraSurfaceDepthRole.emphasizedMessage,
                isGrouped: isGroupedWithPrevious,
                showsBackground: true,
                deliveryStatus: nil
            ) {
                TimelinePollCard(
                    poll: poll,
                    canVote: availability.canVote,
                    onVote: onPollVote
                )
            }
        } else if let approvalPrompt {
            // Only a request still waiting on you carries the critical plane.
            let isPending = item.agentApprovalDecision == nil
            let approvalExpiresAt = item.timestamp.addingTimeInterval(TimeInterval(approvalPrompt.ttlMilliseconds) / 1000)
            SynaraMessageBubble(
                alignment: bubbleAlignment,
                variant: isPending ? .critical : .standard,
                depth: isPending ? .critical : .layered,
                isGrouped: isGroupedWithPrevious,
                showsBackground: true,
                deliveryStatus: nil
            ) {
                AgentApprovalPromptTimelineCard(
                    prompt: approvalPrompt,
                    eventID: item.eventID,
                    decision: item.agentApprovalDecision,
                    expiresAt: approvalExpiresAt,
                    isBusy: isAgentApprovalBusy,
                    onReaction: onAgentApprovalReaction
                )
            }
        } else if let question = item.agentQuestion {
            SynaraMessageBubble(
                alignment: bubbleAlignment,
                variant: .standard,
                depth: SynaraSurfaceDepthRole.emphasizedMessage,
                isGrouped: isGroupedWithPrevious,
                showsBackground: true,
                deliveryStatus: nil
            ) {
                AgentQuestionTimelineCard(
                    question: question,
                    eventID: item.eventID,
                    ownReplyBody: ownQuestionReply,
                    onAnswer: item.serverEventID == nil ? nil : onAgentQuestionAnswer
                )
            }
        } else {
            switch item.kind {
            case let .text(body):
                if let inlineGif {
                    SynaraMessageBubble(
                        alignment: bubbleAlignment,
                        variant: .standard,
                        depth: SynaraSurfaceDepthRole.standardMessage,
                        isGrouped: isGroupedWithPrevious,
                        showsBackground: false,
                        deliveryStatus: item.presentedDeliveryStatus,
                        statusEventID: item.eventID,
                        onRetryFailedSend: bubbleRetryAction,
                        onDiscardFailedSend: bubbleDiscardAction,
                        encryptionShield: item.encryptionShield
                    ) {
                        InlineGifView(link: inlineGif) {
                            failedInlineGifURL = inlineGif.url
                        }
                    }
                } else {
                    plainTextBubble(body)
                }
            case let .formattedText(body, html):
                SynaraMessageBubble(
                    alignment: bubbleAlignment,
                    variant: .standard,
                    depth: SynaraSurfaceDepthRole.standardMessage,
                    isGrouped: isGroupedWithPrevious,
                    showsBackground: SynaraSurfaceDepthRole.standardMessageShowsBackground,
                    deliveryStatus: item.presentedDeliveryStatus,
                    statusEventID: item.eventID,
                    onRetryFailedSend: bubbleRetryAction,
                    onDiscardFailedSend: bubbleDiscardAction,
                    encryptionShield: item.encryptionShield
                ) {
                    MatrixFormattedMessageView(
                        fallbackBody: body,
                        html: html,
                        font: SynaraTypography.messageBody,
                        presentationContext: (bubbleAlignment == .own
                            ? MatrixRichTextPresentationContext.ownMessage
                            : .otherMessage)
                            .shortensLinks(environment.settings.bool(for: SynaraShortLinks.settingKey))
                            .mentions(currentUserID: currentUserID, names: mentionNames)
                    )
                }
            case .encryptedPlaceholder:
                SynaraMessageBubble(
                    alignment: bubbleAlignment,
                    variant: .encrypted,
                    depth: SynaraSurfaceDepthRole.emphasizedMessage,
                    isGrouped: isGroupedWithPrevious,
                    showsBackground: true,
                    deliveryStatus: nil
                ) {
                    VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                        Label(
                            "This encrypted message is not available on this device yet.",
                            systemImage: "lock"
                        )
                        .font(SynaraTypography.messageBody)
                        .foregroundStyle(SynaraColor.secondaryText)
                        Button {
                            environment.router.openSettings(page: .security)
                        } label: {
                            Text("Verify device")
                                .font(SynaraTypography.chipLabel)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(minHeight: SynaraHitTarget.minimum, alignment: .leading)
                    }
                }
            case let .agentCard(card):
                SynaraMessageBubble(
                    alignment: bubbleAlignment,
                    variant: .agent,
                    depth: SynaraSurfaceDepthRole.emphasizedMessage,
                    isGrouped: isGroupedWithPrevious,
                    showsBackground: true,
                    deliveryStatus: nil
                ) {
                    AgentCardTimelineRow(card: card, onAction: onAgentAction)
                }
            default:
                bodyContent
            }
        }
    }

    private func plainTextBubble(_ body: String) -> some View {
        SynaraMessageBubble(
            text: body,
            trailingMarker: item.isEdited ? TimelineEditedMarker.text : nil,
            alignment: bubbleAlignment,
            isGrouped: isGroupedWithPrevious,
            deliveryStatus: item.presentedDeliveryStatus,
            statusEventID: item.eventID,
            onRetryFailedSend: bubbleRetryAction,
            onDiscardFailedSend: bubbleDiscardAction,
            encryptionShield: item.encryptionShield,
            shortensLinks: environment.settings.bool(for: SynaraShortLinks.settingKey)
        )
    }

    /// A plain message that is nothing but a Klipy or GIPHY link plays as
    /// the GIF (Settings › Media & links › Play GIF links inline), as on desktop.
    private var inlineGif: InlineGifLink? {
        guard case let .text(body) = item.kind,
              environment.settings.bool(for: RichLinkSettings.inlineGifLinksKey),
              let link = GifLinks.messageInlineGif(body),
              link.url != failedInlineGifURL
        else {
            return nil
        }
        return link
    }

    /// The message's first web link (formatted body first, matching desktop's
    /// `firstTimelinePreviewUrl`), when a rich social embed is enabled and no
    /// inline GIF already claimed the row.
    private var firstRichEmbedLink: String? {
        let body: String
        var html: String?
        switch item.kind {
        case let .text(text):
            body = text
        case let .formattedText(text, formatted):
            body = text
            html = formatted
        default:
            return nil
        }
        guard inlineGif == nil else {
            return nil
        }
        let xEnabled = environment.settings.bool(for: RichLinkSettings.xEmbedsKey)
        let fbEnabled = environment.settings.bool(for: RichLinkSettings.facebookEmbedsKey)
        guard xEnabled || fbEnabled else {
            return nil
        }
        // Cheap test first: most messages hold no X or Facebook link at all.
        let lowerBody = body.lowercased()
        let lowerHTML = html?.lowercased() ?? ""
        let mentionsSupportedHost =
            (xEnabled && (lowerBody.contains("x.com/") || lowerBody.contains("twitter.com/")
                || lowerHTML.contains("x.com/") || lowerHTML.contains("twitter.com/")))
            || (fbEnabled && (lowerBody.contains("facebook.com/") || lowerBody.contains("fb.watch/")
                || lowerHTML.contains("facebook.com/") || lowerHTML.contains("fb.watch/")))
        guard mentionsSupportedHost else {
            return nil
        }
        return LinkPreviewPolicy.firstLink(body: body, html: html)?.absoluteString
    }

    /// The message's first link, when it is an X post (Settings › Media & links › Show X posts).
    private var xPostLink: String? {
        guard environment.settings.bool(for: RichLinkSettings.xEmbedsKey),
              let first = firstRichEmbedLink,
              XPostEmbed.statusID(first) != nil
        else {
            return nil
        }
        return first
    }

    /// The message's first link, when it is a Facebook video, reel, or share
    /// link (Settings › Media & links › Show Facebook videos).
    private var facebookVideoLink: String? {
        guard environment.settings.bool(for: RichLinkSettings.facebookEmbedsKey),
              xPostLink == nil,
              let first = firstRichEmbedLink,
              FacebookVideoEmbed.classify(first) != nil
        else {
            return nil
        }
        return first
    }

    /// The message's first link for a preview card (Settings → Link
    /// previews), from its formatted body first, unless it already shows as
    /// an inline GIF or an X post.
    private var linkPreviewURL: URL? {
        let body: String?
        var html: String?
        switch item.kind {
        case let .text(text):
            body = text
        case let .formattedText(text, formatted):
            body = text
            html = formatted
        default:
            body = nil
        }
        return LinkPreviewPolicy.previewURL(for: LinkPreviewPolicy.Row(
            body: body,
            html: html,
            isEnabled: LinkPreviewMode.resolve(from: environment.settings) != .never,
            isAgentApproval: item.isAgentApproval,
            hasInlineGif: inlineGif != nil,
            hasXPost: xPostLink != nil,
            hasFacebookVideo: facebookVideoLink != nil
        ))
    }

    @ViewBuilder
    private var bodyContent: some View {
        switch item.kind {
        case .text, .formattedText, .encryptedPlaceholder, .agentCard:
            EmptyView()
        case let .mediaPlaceholder(resource):
            if resource.isEncrypted {
                MediaAttachmentCard(resource: resource)
                    .accessibilityIdentifier("EncryptedMediaPlaceholder-\(resource.filename)")
            } else if resource.isAudioMedia {
                TimelineAudioPlayerView(
                    resource: resource,
                    roomID: roomID,
                    eventID: item.serverEventID,
                    senderID: item.senderID,
                    currentUserID: currentUserID,
                    messageTimestamp: item.timestamp,
                    onOpenMedia: onOpenMedia
                )
                .accessibilityIdentifier("AudioPlayer-\(resource.filename)")
            } else {
                let needsTapToLoad = resource.isImageMedia
                    && resource.authenticatedURL != nil
                    && shouldAutoLoadMedia == false
                    && manuallyLoadedMedia == false
                Button {
                    if needsTapToLoad {
                        manuallyLoadedMedia = true
                    } else {
                        onOpenMedia(resource)
                    }
                } label: {
                    MediaAttachmentCard(
                        resource: resource,
                        shouldLoadThumbnail: needsTapToLoad == false
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    needsTapToLoad
                        ? String(localized: "Load image \(resource.filename)")
                        : resource.filename
                )
                .accessibilityIdentifier("MediaPlaceholder-\(resource.filename)")
            }
        case .redacted:
            SynaraMessageBubble(
                alignment: bubbleAlignment,
                variant: .standard,
                depth: SynaraSurfaceDepthRole.emphasizedMessage,
                isGrouped: isGroupedWithPrevious,
                showsBackground: false,
                deliveryStatus: nil
            ) {
                Text("Message deleted")
                    .font(SynaraTypography.messageBody)
                    .foregroundStyle(SynaraColor.secondaryText)
            }
        case let .unknown(type):
            SynaraMessageBubble(
                alignment: bubbleAlignment,
                variant: .standard,
                depth: SynaraSurfaceDepthRole.emphasizedMessage,
                isGrouped: isGroupedWithPrevious,
                showsBackground: false,
                deliveryStatus: nil
            ) {
                Text(TimelineUnavailableMessageCopy.text)
                    .font(SynaraTypography.messageBody)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .accessibilityIdentifier("TimelineUnavailableMessage-\(type)")
            }
        case let .systemNotice(text):
            // Rendered by `TimelineSystemNoticeRow`; kept for exhaustiveness.
            Text(text)
                .font(SynaraTypography.messageMeta)
                .foregroundStyle(SynaraColor.secondaryText)
        }
    }

    private var bubbleAlignment: SynaraMessageBubbleAlignment {
        isOutgoing ? .own : .other
    }

    /// The visible actions button, for VoiceOver and Switch Control only.
    private var showsActionsButton: Bool {
        voiceOverEnabled || switchControlEnabled
    }

    private var accessibilitySummary: String {
        TimelineRowAccessibility.summary(
            // VoiceOver still says "You" for your own messages.
            sender: item.resolvedSenderDisplayName(currentUserID: currentUserID),
            time: timeText,
            // A played GIF link reads as "GIF", not as its URL.
            kind: inlineGif == nil ? item.kind : .text(String(localized: "GIF")),
            isEdited: item.isEdited,
            reactions: item.reactions,
            ownReactions: item.reactionOwnership,
            replyCount: replyCount
        )
    }

    /// One element per message, first of a group or not, unless the row
    /// holds controls VoiceOver must reach on their own (retry, polls,
    /// approval and agent cards, the thread chip). The menu's actions are
    /// then custom actions on that element.
    private var accessibilityChildBehavior: AccessibilityChildBehavior {
        combinesAccessibilityChildren ? .combine : .contain
    }

    /// UI automation keeps descendants (as `RoomListRow` does) so it can
    /// reach the rendered body and the actions menu.
    private var combinesAccessibilityChildren: Bool {
        rowContainsAccessibleChildren == false
            && SynaraLaunchEnvironment.isUITest == false
    }

    private var rowContainsAccessibleChildren: Bool {
        TimelineRowAccessibility.containsChildren(
            deliveryStatus: item.presentedDeliveryStatus,
            kind: item.kind,
            replyCount: replyCount,
            // A question card's choices, field and Skip must stay reachable,
            // as an approval card's reactions do.
            hasApprovalPrompt: approvalPrompt != nil || item.agentQuestion != nil,
            hasInteractivePoll: item.poll != nil
        )
            // X embeds host interactive WebView controls; Facebook cards expose play and source buttons.
            || xPostLink != nil
            || facebookVideoLink != nil
    }

    /// The quick reactions as a row of emoji at the top of the menu (a
    /// "React" submenu before iOS 17, which has no palette menus). Each one
    /// toggles the user's reaction, as the pills do.
    @ViewBuilder
    private var quickReactionMenu: some View {
        if #available(iOS 17.0, *) {
            ControlGroup {
                quickReactionButtons
                    // Palette items keep the menu open by default; a
                    // reaction is a finished choice, like any other action.
                    .menuActionDismissBehavior(.enabled)
            }
            .controlGroupStyle(.palette)
        } else {
            Menu {
                quickReactionButtons
            } label: {
                Label("React", systemImage: "face.smiling")
            }
        }
    }

    private var addReactionPill: some View {
        Menu {
            quickReactionButtons
        } label: {
            Image(systemName: "face.smiling")
                .font(.system(size: reactionPillEmojiSize, weight: .regular))
                .foregroundStyle(SynaraColor.secondaryText)
                .padding(.horizontal, ReactionPill.horizontalPadding + 2)
                .frame(minHeight: reactionPillHeight)
                .background(ReactionPill.fill, in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(SynaraColor.controlOutline, lineWidth: 1)
                        .allowsHitTesting(false)
                )
                .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add Reaction")
        .accessibilityIdentifier("TimelineItemAddReaction-\(item.eventID)")
    }

    private var quickReactionButtons: some View {
        ForEach(quickReactions.keys, id: \.self) { key in
            let action = TimelineRowAccessibility.Action.toggleReaction(
                key: key,
                isOwn: item.reactionOwnership.contains(key)
            )
            Button {
                onToggleReaction(key)
            } label: {
                // The palette builds its items from the label: a label set
                // only on the Button is dropped there, and VoiceOver would
                // read the bare emoji name instead of the action.
                Text(key)
                    .accessibilityLabel(action.title)
            }
            .accessibilityLabel(action.title)
            .accessibilityIdentifier("QuickReaction-\(key)")
        }
    }

    private var accessibilityActionList: [TimelineRowAccessibility.Action] {
        guard rowContainsAccessibleChildren == false else { return [] }
        return TimelineRowAccessibility.actions(
            availability: availability,
            replyCount: replyCount,
            canCopy: TimelineMessageCopy.payload(for: item) != nil,
            canPinToNotes: TimelinePinActionAvailability.forItem(item).canPinToPrivateNotes,
            canSaveToLater: onSaveToLater != nil,
            reactions: item.reactions,
            ownReactions: item.reactionOwnership,
            quickReactions: quickReactions.keys,
            canViewReactions: onShowReactions != nil
        )
    }

    private func performAccessibilityAction(_ action: TimelineRowAccessibility.Action) {
        switch action {
        case .reply:
            onReply()
        case .replyInThread:
            onReplyInThread()
        case .openThread:
            onOpenThread()
        case .react:
            if let key = quickReactions.keys.first {
                onToggleReaction(key)
            }
        case let .toggleReaction(key, _):
            onToggleReaction(key)
        case .viewReactions:
            onShowReactions?(nil)
        case .edit:
            onEdit()
        case .copy:
            if let payload = TimelineMessageCopy.payload(for: item) {
                TimelineMessageCopy.copyToPasteboard(payload)
            }
        case .selectText:
            isSelectingText = true
        case .forward:
            onForward()
        case .saveToLater:
            onSaveToLater?()
        case .pinToNotes:
            onPinToNotes()
        case .declineCall:
            guard isDeclinePending == false else { return }
            isDeclinePending = true
            Task { @MainActor in
                _ = await onDeclineCall()
                isDeclinePending = false
            }
        case .report:
            onReport()
        case .redact:
            onRedact()
        }
    }

    private var accessibilityHint: String {
        if approvalPrompt != nil {
            return item.agentApprovalDecision == nil
                ? String(localized: "Review available approval reactions")
                : String(localized: "You already decided this approval")
        }
        if item.agentQuestion != nil {
            return String(localized: "Choose an answer to the agent's question")
        }

        if item.presentedDeliveryStatus == .failed {
            guard OutgoingSendPolicy.canRetry(item) else {
                return String(localized: "This message was not sent. Use the Discard action to remove it")
            }
            return availability.canEdit && item.isLocalPending
                ? String(localized: "Tap Retry to send this message again. Edit is also available.")
                : String(localized: "Tap Retry to send this message again")
        }

        switch item.kind {
        case .agentCard:
            return String(localized: "Review available agent actions")
        default:
            // A one-element row lists its actions in the VoiceOver actions rotor.
            return rowContainsAccessibleChildren
                ? String(localized: "Use the Message actions button or long press for message actions")
                : ""
        }
    }

    private var isOutgoing: Bool {
        item.senderID == currentUserID
    }

    private var approvalPrompt: SynaraAgentApprovalPrompt? {
        guard item.isAgentApproval else {
            return nil
        }
        return SynaraAgentApprovalPromptDetector.detect(in: item)
    }

    private var isCompactWidth: Bool {
        horizontalSizeClass == .compact
    }

    private var avatarSize: CGFloat {
        isCompactWidth ? 38 : 40
    }

    private var groupedLeadingGutter: CGFloat {
        avatarSize
    }

    private var rowHorizontalSpacing: CGFloat {
        SynaraSpacing.medium
    }

    /// The quoted message: a thin accent bar, the sender in bold and up to
    /// two lines of the original. Tapping it scrolls to that message.
    @ViewBuilder
    private func replyQuoteLabel(for replyToEventID: String) -> some View {
        let targetEventID = replyPreview?.eventID ?? replyToEventID
        if let onOpenReplyTarget, targetEventID.isEmpty == false {
            Button {
                onOpenReplyTarget(targetEventID)
            } label: {
                replyQuoteContent
            }
            .buttonStyle(.plain)
            .accessibilityHint(TimelineReplyQuoteCopy.openHint)
            .accessibilityIdentifier("ReplyQuote-\(item.eventID)")
        } else {
            replyQuoteContent
        }
    }

    private var replyQuoteContent: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let preview = replyPreview {
                Text(preview.senderName)
                    .font(SynaraTypography.messageTime.weight(.semibold))
                    .foregroundStyle(SynaraColor.primaryText)
                    .lineLimit(1)
                Text(preview.snippet)
                    .font(SynaraTypography.messageTime)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .lineLimit(2)
                    .truncationMode(.tail)
            } else {
                Label("Replying to a message", systemImage: "arrowshape.turn.up.left")
                    .font(SynaraTypography.messageTime)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .lineLimit(1)
            }
        }
        .padding(.leading, SynaraSpacing.small + 2)
        .padding(.vertical, 1)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(SynaraColor.accent)
                .frame(width: 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(replyQuoteAccessibilityLabel)
    }

    private var replyQuoteAccessibilityLabel: String {
        guard let preview = replyPreview else {
            return String(localized: "Replying to a message")
        }
        return String(localized: "Replying to \(preview.senderName): \(preview.snippet)")
    }

    private var senderDisplayName: String {
        guard item.senderID.hasPrefix("@") else {
            return item.senderID
        }

        // Your own messages carry your name, as everyone else sees them.
        return item.senderDisplayName
    }

    /// "👍, 3 reactions: Alice, Bob and you".
    private func reactionPillAccessibilityLabel(_ key: String) -> String {
        TimelineRowAccessibility.reactionPillLabel(
            key: key,
            count: item.reactions[key] ?? 0,
            includesYou: TimelineReactionSenders.includesCurrentUser(key: key, in: item, currentUserID: currentUserID),
            otherNames: TimelineReactionSenders.otherNames(
                key: key,
                in: item,
                currentUserID: currentUserID,
                names: reactorNames
            )
        )
    }
}

private struct MediaAttachmentCard: View {
    let resource: MediaResource
    var shouldLoadThumbnail: Bool = true
    @Environment(\.appEnvironment) private var environment
    @State private var thumbnailImage: UIImage?
    @State private var isLoadingThumbnail = false

    private let imageThumbnailHeight: CGFloat = 180

    var body: some View {
        Group {
            if resource.isImageMedia {
                imageAttachmentCard
            } else {
                fileAttachmentCard
            }
        }
        .task(id: thumbnailTaskID) {
            await loadThumbnailIfNeeded()
        }
    }

    @ViewBuilder
    private var imageAttachmentCard: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            imageThumbnailView
                .frame(maxWidth: .infinity)
                .frame(height: imageThumbnailHeight)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            mediaMetadataRow(showDownloadIcon: false)
        }
        .padding(.horizontal, SynaraSpacing.medium)
        .padding(.vertical, SynaraSpacing.small)
        .synaraCard(fill: SynaraColor.surface)
    }

    @ViewBuilder
    private var fileAttachmentCard: some View {
        HStack(spacing: SynaraSpacing.small) {
            Image(systemName: resource.safeDescription.localizedCaseInsensitiveContains(".pdf") ? "doc.richtext" : "doc.text")
                .font(.title3)
                .foregroundStyle(SynaraColor.secondaryText)
                .frame(minWidth: 30, minHeight: 30)
                .accessibilityHidden(true)

            mediaMetadataRow(showDownloadIcon: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, SynaraSpacing.medium)
        .padding(.vertical, SynaraSpacing.small)
        .synaraCard(fill: SynaraColor.surface)
    }

    @ViewBuilder
    private func mediaMetadataRow(showDownloadIcon: Bool) -> some View {
        HStack(spacing: SynaraSpacing.small) {
            VStack(alignment: .leading, spacing: 3) {
                Text(resource.safeDescription)
                    .font(SynaraTypography.emphasis)
                    .foregroundStyle(SynaraColor.primaryText)
                    .lineLimit(1)
                if let caption = resource.caption {
                    if let html = resource.formattedCaption, html.isEmpty == false {
                        MatrixFormattedMessageView(
                            fallbackBody: caption,
                            html: html,
                            font: SynaraTypography.messageBody
                        )
                    } else {
                        Text(caption)
                            .font(SynaraTypography.messageBody)
                            .foregroundStyle(SynaraColor.primaryText)
                    }
                }
                if let sizeText = MediaFormatting.formattedFileSize(resource.byteSize) {
                    Text(sizeText)
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                }
                if resource.isEncrypted {
                    Text("Encrypted media requires recovered keys")
                        .font(SynaraTypography.fineMeta)
                        .foregroundStyle(SynaraColor.warningText)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 0)

            if showDownloadIcon {
                Image(systemName: resource.isEncrypted ? "lock.fill" : "arrow.down.to.line")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(SynaraColor.secondaryText)
            }
        }
    }

    @ViewBuilder
    private var imageThumbnailView: some View {
        if resource.isEncrypted || resource.authenticatedURL == nil {
            unavailableImagePlaceholder
        } else if let thumbnailImage {
            if thumbnailImage.isAnimated {
                AnimatedImageView(image: thumbnailImage, contentMode: .scaleAspectFill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                Image(uiImage: thumbnailImage)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
        } else if isLoadingThumbnail {
            ZStack {
                unavailableImagePlaceholder
                ProgressView()
            }
        } else if shouldLoadThumbnail == false {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(SynaraColor.secondarySurface)
                VStack(spacing: SynaraSpacing.small) {
                    Image(systemName: "arrow.down.circle")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(SynaraColor.accentText)
                    Text("Load image")
                        .font(SynaraTypography.chipLabel)
                        .foregroundStyle(SynaraColor.primaryText)
                }
                .padding(SynaraSpacing.medium)
            }
        } else {
            unavailableImagePlaceholder
        }
    }

    private var unavailableImagePlaceholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(SynaraColor.secondarySurface)
            Image(systemName: resource.isEncrypted ? "lock.fill" : "photo")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(SynaraColor.secondaryText)
        }
    }

    private var thumbnailTaskID: String {
        "\(resource.id)|\(resource.authenticatedURL?.absoluteString ?? "unavailable")|\(resource.isEncrypted)|\(shouldLoadThumbnail)"
    }

    @MainActor
    private func loadThumbnailIfNeeded() async {
        thumbnailImage = nil
        isLoadingThumbnail = false

        guard shouldLoadThumbnail,
              resource.isImageMedia,
              resource.isEncrypted == false,
              resource.authenticatedURL != nil
        else {
            return
        }

        isLoadingThumbnail = true
        defer { isLoadingThumbnail = false }

        // A server thumbnail of a GIF is one still frame; play the original.
        if resource.isAnimatedImageMedia,
           (resource.byteSize ?? 0) <= MediaResource.maxAnimatedImageBytes,
           let data = await environment.mediaLoader.loadMediaData(for: resource),
           data.count <= MediaResource.maxAnimatedImageBytes,
           let image = await AnimatedImageDecoder.decode(data, limits: .inline)
        {
            thumbnailImage = image
            return
        }

        let pixelWidth = UInt64(max(1, Int(UIScreen.main.bounds.width * UIScreen.main.scale)))
        let pixelHeight = UInt64(max(1, Int(imageThumbnailHeight * UIScreen.main.scale)))
        if let data = await environment.mediaLoader.loadThumbnailData(
            for: resource,
            width: pixelWidth,
            height: pixelHeight
        ),
            let image = UIImage(data: data)
        {
            thumbnailImage = image
        }
    }
}

/// What a row shows for an event this app cannot display. User copy: never
/// the event's wire type.
enum TimelineUnavailableMessageCopy {
    static let text = String(localized: "This message can't be shown in Synara.")
}

/// What the "beginning of the conversation" block says about the room.
struct TimelineRoomStartInfo: Equatable {
    let name: String
    let topic: String?
    let glyph: SynaraRoomGlyph
    let avatarURL: URL?
    /// The peer's Matrix ID for a DM's fallback colour.
    var seed: String? = nil
}

/// The top of the room's history: its avatar, "This is the very beginning
/// of #room" and the topic. The empty room shows it with a "Say hello".
private struct TimelineRoomStartRow: View {
    let info: TimelineRoomStartInfo
    var showsSayHello = false

    private let avatarSize: CGFloat = 56

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            avatar
            Text(title)
                .font(SynaraTypography.dayHeader)
                .foregroundStyle(SynaraColor.headingText)
                .fixedSize(horizontal: false, vertical: true)
            if let topic = info.topic, topic.isEmpty == false {
                Text(topic)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showsSayHello {
                Text("Say hello to start the conversation.")
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.tertiaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, SynaraSpacing.xLarge)
        .padding(.bottom, SynaraSpacing.medium)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("TimelineRoomStart")
    }

    private var title: String {
        switch info.glyph {
        case .channel:
            return String(localized: "This is the very beginning of #\(info.name)")
        case .person:
            return String(localized: "This is the very beginning of your conversation with \(info.name)")
        }
    }

    @ViewBuilder
    private var avatar: some View {
        switch info.glyph {
        case .channel:
            Text("#")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(SynaraColor.secondaryText)
                .frame(width: avatarSize, height: avatarSize)
                .background(
                    SynaraColor.secondarySurface,
                    in: RoundedRectangle(cornerRadius: SynaraRadius.avatar(avatarSize), style: .continuous)
                )
                .accessibilityHidden(true)
        case let .person(initial):
            SynaraPersonGlyph(initial: initial, avatarURL: info.avatarURL, size: avatarSize, seed: info.seed)
                .accessibilityHidden(true)
        }
    }
}

/// The day the rows below belong to, in the unread divider's rule style.
private struct TimelineDayHeader: View {
    let day: Date
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let label = TimelineDayHeaderPolicy.label(for: day)
        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            Text(label)
                .font(SynaraTypography.dayHeader)
                .foregroundStyle(SynaraColor.headingText)
                .lineLimit(SynaraDynamicTypeLayout.ruleLabelLineLimit(dynamicTypeSize))
                .fixedSize(horizontal: false, vertical: true)
            Rectangle()
                .fill(SynaraColor.separator.opacity(0.7))
                .frame(height: 0.5)
        }
        .padding(.top, SynaraSpacing.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("TimelineDayHeader")
    }
}

/// A membership or room-state change ("Ada joined the room"): one quiet
/// centered line with no avatar or bubble, so it never reads as a message
/// from its sender.
private struct TimelineSystemNoticeRow: View {
    let text: String
    let timestamp: Date
    let eventID: String

    var body: some View {
        Text(text)
            .font(SynaraTypography.messageMeta)
            .foregroundStyle(SynaraColor.secondaryText)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, SynaraSpacing.xLarge)
            .padding(.vertical, SynaraSpacing.xSmall)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(text), \(timestamp.timelineTime)")
            .accessibilityIdentifier("TimelineSystemNotice-\(eventID)")
    }
}

struct UnreadMessagesDivider: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Slack's marker: "New messages" on a red-tinted rule, the same
        // words as desktop.
        HStack(spacing: SynaraSpacing.medium) {
            Rectangle()
                .fill(SynaraColor.critical.opacity(0.6))
                .frame(height: 1)
            // The label wins the width over the rules ("New…" at AX5).
            Text("New messages")
                .font(SynaraTypography.chipLabel)
                .foregroundStyle(SynaraColor.criticalText)
                .multilineTextAlignment(.center)
                .lineLimit(SynaraDynamicTypeLayout.ruleLabelLineLimit(dynamicTypeSize))
                .fixedSize(horizontal: dynamicTypeSize.isAccessibilitySize == false, vertical: true)
                .layoutPriority(1)
            Rectangle()
                .fill(SynaraColor.critical.opacity(0.6))
                .frame(height: 1)
        }
        .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : 46)
        // A heading, so the rotor can jump to where unread messages start.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("New messages")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("TimelineUnreadDivider")
    }
}

private struct TimelinePollCard: View {
    let poll: TimelinePollPresentation
    let canVote: Bool
    let onVote: ([String]) async -> Bool
    @State private var selectedAnswerIDs: Set<String>
    @State private var isSubmitting = false
    @State private var pendingAnswerIDs: Set<String>?
    @State private var pollDispatchSettled = false
    @State private var pendingProjectionObserved = false

    init(
        poll: TimelinePollPresentation,
        canVote: Bool,
        onVote: @escaping ([String]) async -> Bool
    ) {
        self.poll = poll
        self.canVote = canVote
        self.onVote = onVote
        _selectedAnswerIDs = State(initialValue: Set(poll.answers.filter(\.isOwn).map(\.id)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.small) {
                Image(systemName: "chart.bar.xaxis")
                    .foregroundStyle(SynaraColor.accent)
                Text(poll.question)
                    .font(SynaraTypography.emphasis)
                    .foregroundStyle(SynaraColor.headingText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(poll.answers) { answer in
                Button {
                    let next = TimelinePollSelectionPolicy.toggledSelection(
                        current: selectedAnswerIDs,
                        answerID: answer.id,
                        availableAnswerIDs: availableAnswerIDs,
                        maximumSelections: poll.maximumSelections
                    )
                    selectedAnswerIDs = next
                    if poll.maximumSelections == 1,
                       let submission = submission(for: next)
                    {
                        submit(submission)
                    }
                } label: {
                    HStack(spacing: SynaraSpacing.small) {
                        Image(systemName: selectedAnswerIDs.contains(answer.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(
                                selectedAnswerIDs.contains(answer.id)
                                    ? SynaraColor.accent
                                    : SynaraColor.secondaryText
                            )
                        Text(answer.text)
                            .font(SynaraTypography.messageBody)
                            .foregroundStyle(SynaraColor.primaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(answer.voteCount)")
                            .font(SynaraTypography.messageMeta)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, SynaraSpacing.small)
                    .padding(.vertical, SynaraSpacing.xSmall)
                    .background(
                        selectedAnswerIDs.contains(answer.id)
                            ? SynaraColor.accent.opacity(0.12)
                            : SynaraColor.elevatedSurface
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(canVote == false || poll.isClosed || isSubmitting)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(selectedAnswerIDs.contains(answer.id) ? .isSelected : [])
                .accessibilityLabel("\(answer.text), \(answer.voteCount) votes")
                .accessibilityIdentifier("TimelinePollAnswer-\(answer.id)")
            }

            if poll.maximumSelections > 1,
               let submission = submission(for: selectedAnswerIDs)
            {
                Button(submission.isEmpty ? "Clear vote" : "Submit vote") {
                    submit(submission)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSubmitting)
                .accessibilityIdentifier("TimelinePollSubmitVote")
            }

            Text(pollFooter)
                .font(SynaraTypography.messageMeta)
                .foregroundStyle(SynaraColor.secondaryText)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Poll: \(poll.question)")
        .onChange(of: poll) { updatedPoll in
            let authoritative = Set(updatedPoll.answers.filter(\.isOwn).map(\.id))
            selectedAnswerIDs = authoritative
            if pendingAnswerIDs == authoritative {
                pendingProjectionObserved = true
                finishPollSubmissionIfComplete()
            }
        }
    }

    private var availableAnswerIDs: Set<String> {
        Set(poll.answers.map(\.id))
    }

    private var originalAnswerIDs: Set<String> {
        Set(poll.answers.filter(\.isOwn).map(\.id))
    }

    private func submission(for selection: Set<String>) -> [String]? {
        TimelinePollSelectionPolicy.submission(
            selection: selection,
            original: originalAnswerIDs,
            availableAnswerIDs: availableAnswerIDs,
            maximumSelections: poll.maximumSelections,
            canVote: canVote,
            isClosed: poll.isClosed
        )
    }

    private func submit(_ answerIDs: [String]) {
        guard isSubmitting == false else { return }
        let requested = Set(answerIDs)
        pendingAnswerIDs = requested
        pollDispatchSettled = false
        pendingProjectionObserved = false
        isSubmitting = true
        Task { @MainActor in
            let accepted = await onVote(answerIDs)
            if accepted == false {
                resetPollSubmission()
            } else {
                pollDispatchSettled = true
                finishPollSubmissionIfComplete()
            }
        }
    }

    private func finishPollSubmissionIfComplete() {
        guard pollDispatchSettled, pendingProjectionObserved else { return }
        resetPollSubmission()
    }

    private func resetPollSubmission() {
        pendingAnswerIDs = nil
        pollDispatchSettled = false
        pendingProjectionObserved = false
        isSubmitting = false
    }

    private var pollFooter: String {
        if poll.isClosed {
            return String(localized: "Poll closed")
        }
        if poll.maximumSelections == 1 {
            return String(localized: "Choose one answer")
        }
        return String(localized: "Choose up to \(poll.maximumSelections) answers")
    }
}

private struct TimelineForwardSheet: View {
    private enum ForwardAlert: Identifiable {
        case confirmDowngrade(RoomSummary)
        case blocked(String)

        var id: String {
            switch self {
            case .confirmDowngrade(let target):
                "confirm-downgrade-\(target.id)"
            case .blocked(let message):
                "blocked-\(message)"
            }
        }
    }

    let sourceRoomID: String
    let sourceEncryption: SynaraRoomEncryptionStatus
    let sourceTransport: TimelineForwardTransport
    let roomList: any RoomListServicing
    let onForward: (String, Bool, Bool) async -> EventActionError?

    @Environment(\.dismiss) private var dismiss
    @State private var state: RoomListState = .loading
    @State private var query = ""
    @State private var asQuote = false
    @State private var forwardingRoomID: String?
    @State private var forwardAlert: ForwardAlert?

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .idle, .loading:
                    ProgressView("Loading rooms…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .empty:
                    VStack(spacing: SynaraSpacing.medium) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.title)
                            .foregroundStyle(SynaraColor.secondaryText)
                        Text("No Rooms Available")
                            .font(SynaraTypography.emphasis)
                        Text("Join another room before forwarding this message.")
                            .font(SynaraTypography.supporting)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .padding(SynaraSpacing.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let message):
                    SynaraErrorState(title: String(localized: "Could Not Load Rooms"), message: message) {
                        Task { await loadRooms() }
                    }
                case .loaded:
                    List {
                        if sourceTransport == .text {
                            Section {
                                Toggle("Forward as quote", isOn: $asQuote)
                            } footer: {
                                Text("Quotes include the original sender in the forwarded message.")
                            }
                        }
                        Section("Choose a room") {
                            ForEach(filteredRooms) { room in
                                Button {
                                    requestForward(to: room)
                                } label: {
                                    HStack(spacing: SynaraSpacing.small) {
                                        Image(systemName: room.kind == .directMessage ? "person" : "number")
                                            .foregroundStyle(SynaraColor.secondaryText)
                                        Text(room.name)
                                            .foregroundStyle(SynaraColor.primaryText)
                                        Spacer(minLength: SynaraSpacing.small)
                                        if room.encryptionStatus == .encrypted {
                                            Image(systemName: "lock.fill")
                                                .foregroundStyle(SynaraColor.secondaryText)
                                                .accessibilityLabel("Encrypted room")
                                        }
                                        if forwardingRoomID == room.id {
                                            ProgressView()
                                                .controlSize(.small)
                                        }
                                    }
                                }
                                .disabled(
                                    forwardingRoomID != nil
                                        || sourceEncryption == .unknown
                                        || sourceEncryption == .unavailable
                                        || room.encryptionStatus == .unknown
                                        || room.encryptionStatus == .unavailable
                                )
                                .accessibilityIdentifier("TimelineForwardRoom-\(room.id)")
                            }
                        }
                        if sourceEncryption == .unknown || sourceEncryption == .unavailable {
                            Section {
                                Label("Room encryption status is still loading.", systemImage: "lock.trianglebadge.exclamationmark")
                                    .foregroundStyle(SynaraColor.secondaryText)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .searchable(text: $query, prompt: "Search rooms")
                }
            }
            .navigationTitle("Forward Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(forwardingRoomID != nil)
                }
            }
        }
        .task { await loadRooms() }
        .alert(item: $forwardAlert) { alert in
            switch alert {
            case .confirmDowngrade(let target):
                Alert(
                    title: Text("Forward to an Unencrypted Room?"),
                    message: Text("The source room is encrypted, but this room is not. The forwarded copy will not be protected by room encryption."),
                    primaryButton: .destructive(Text("Forward Anyway")) {
                        forward(to: target, confirmedEncryptionDowngrade: true)
                    },
                    secondaryButton: .cancel()
                )
            case .blocked(let message):
                Alert(
                    title: Text("Cannot Forward"),
                    message: Text(message),
                    dismissButton: .cancel(Text("Dismiss"))
                )
            }
        }
        .accessibilityIdentifier("TimelineForwardSheet")
    }

    private var filteredRooms: [RoomSummary] {
        guard case .loaded(let rooms) = state else { return [] }
        let eligible = rooms.filter {
            $0.id != sourceRoomID && $0.membership == .joined
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            return eligible.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return eligible
            .filter { $0.name.localizedStandardContains(trimmed) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @MainActor
    private func loadRooms() async {
        state = .loading
        state = await roomList.loadRooms()
    }

    private func forward(
        to target: RoomSummary,
        confirmedEncryptionDowngrade: Bool = false
    ) {
        guard forwardingRoomID == nil else { return }
        forwardingRoomID = target.id
        Task { @MainActor in
            let error = await onForward(
                target.id,
                sourceTransport == .text && asQuote,
                confirmedEncryptionDowngrade
            )
            forwardingRoomID = nil
            switch error {
            case nil:
                dismiss()
            case .some(.forwardDowngradeNotConfirmed):
                forwardAlert = .confirmDowngrade(target)
            case .some(.forwardEncryptionUnavailable):
                forwardAlert = .blocked(
                    EventActionError.forwardEncryptionUnavailable.errorDescription
                        ?? String(localized: "Room encryption status is unavailable. Forwarding was not started.")
                )
            case .some(let error):
                forwardAlert = .blocked(error.errorDescription ?? String(localized: "Forwarding was not completed."))
            }
        }
    }

    private func requestForward(to target: RoomSummary) {
        guard forwardingRoomID == nil else { return }
        switch TimelineForwardSecurityPolicy.decision(
            sourceEncryption: sourceEncryption,
            targetEncryption: target.encryptionStatus
        ) {
        case .unavailable:
            forwardAlert = .blocked(
                String(localized: "Room encryption status is unavailable. Forwarding was not started.")
            )
            return
        case .confirmDowngrade:
            forwardAlert = .confirmDowngrade(target)
            return
        case .proceed:
            forward(to: target)
        }
    }

}

private struct ReactionPill: View {
    let title: String
    let count: Int
    var isSelected = false
    /// "👍, 3 reactions: Alice, Bob and you"; VoiceOver names the emoji.
    var accessibilityText: String
    var animationIndex = 0
    /// Adds or removes the user's reaction; nil when it cannot change.
    var onToggle: (() -> Void)?
    /// Opens the Reactions sheet on this emoji; nil when it is unavailable.
    var onShowSenders: (() -> Void)?

    private var reactionAnimationKey: String {
        "\(title)-\(count)"
    }

    var body: some View {
        if onToggle == nil, onShowSenders == nil {
            pill
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityText)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            // Tap toggles (or, when the reaction cannot change, shows who
            // reacted); a long press shows who reacted. Plain gestures, not a
            // Button, so finishing a long press never also toggles.
            pill
                .contentShape(Rectangle().inset(by: -8))
                .onTapGesture(perform: activate)
                .onLongPressGesture(minimumDuration: 0.4) {
                    onShowSenders?()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityText)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityHint(
                    onToggle == nil
                        ? TimelineRowAccessibility.showReactorsActionTitle
                        : TimelineRowAccessibility.reactionToggleHint(isOwn: isSelected)
                )
                .accessibilityAction { activate() }
                .modifier(ShowReactorsAccessibilityAction(onShowSenders: onShowSenders))
                .accessibilityIdentifier("ReactionPill-\(title)")
        }
    }

    private func activate() {
        if let onToggle {
            onToggle()
        } else {
            onShowSenders?()
        }
    }

    /// Desktop's pill: 28 tall (radius 14), 8 % label fill, 16 pt emoji,
    /// 13 pt semibold count; your own is accent 18 % with an accent border.
    static let baseHeight: CGFloat = 28
    static let baseEmojiSize: CGFloat = 16
    static let fill = SynaraColor.primaryText.opacity(0.08)
    static let horizontalPadding: CGFloat = 8
    @ScaledMetric(relativeTo: .footnote) private var height = ReactionPill.baseHeight
    @ScaledMetric(relativeTo: .body) private var emojiSize = ReactionPill.baseEmojiSize

    private var pill: some View {
        HStack(spacing: SynaraSpacing.xSmall) {
            Text(title)
                .font(.system(size: emojiSize))
            Text("\(count)")
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
        }
        .padding(.horizontal, Self.horizontalPadding)
        .frame(minHeight: height)
        .foregroundStyle(isSelected ? SynaraColor.accentText : SynaraColor.primaryText)
        .background(isSelected ? SynaraColor.accent.opacity(0.18) : Self.fill)
        .clipShape(Capsule())
        .overlay {
            Capsule()
                .strokeBorder(isSelected ? SynaraColor.accent : SynaraColor.controlOutline, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .synaraReactionPop(animationIndex: animationIndex, animationKey: reactionAnimationKey)
    }
}

/// Reaction pills flow onto new rows instead of squeezing into one.
private struct TimelineFlowLayout: Layout {
    var itemSpacing: CGFloat = SynaraSpacing.small
    var rowSpacing: CGFloat = 6

    struct Cache {
        var sizes: [CGSize] = []
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? cache.sizes.reduce(0) { $0 + $1.width + itemSpacing }
        let rows = arrange(in: width, sizes: cache.sizes)
        let height = rows.reduce(0) { $0 + $1.height } + rowSpacing * CGFloat(max(0, rows.count - 1))
        let widest = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var y = bounds.minY
        for row in arrange(in: bounds.width, sizes: cache.sizes) {
            var x = bounds.minX
            for index in row.indices {
                let size = cache.sizes[index]
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + itemSpacing
            }
            y += row.height + rowSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(in width: CGFloat, sizes: [CGSize]) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for (index, size) in sizes.enumerated() {
            let needed = current.indices.isEmpty ? size.width : current.width + itemSpacing + size.width
            if current.indices.isEmpty == false, needed > width {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + itemSpacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if current.indices.isEmpty == false {
            rows.append(current)
        }
        return rows
    }
}

/// The inline marker on an edited message; lowercase, as on desktop.
enum TimelineEditedMarker {
    static var text: String { String(localized: "(edited)") }
}

enum TimelineReplyQuoteCopy {
    static var openHint: String { String(localized: "Shows the original message") }
    static var openAction: String { String(localized: "Go to original message") }
}

/// "2 hours ago", "yesterday": the age of a thread's newest reply.
enum TimelineRelativeTime {
    static func text(for date: Date, now: Date = Date()) -> String {
        let elapsed = now.timeIntervalSince(date)
        if elapsed < 60 {
            return String(localized: "just now")
        }
        return date.formatted(.relative(presentation: .named, unitsStyle: .wide))
    }
}

/// "Go to original message" as the row's custom action, for a reply whose
/// quote can be followed.
private struct OpenReplyTargetAccessibilityAction: ViewModifier {
    let targetEventID: String?
    let onOpen: ((String) -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let targetEventID, targetEventID.isEmpty == false, let onOpen {
            content.accessibilityAction(named: Text(TimelineReplyQuoteCopy.openAction)) {
                onOpen(targetEventID)
            }
        } else {
            content
        }
    }
}

/// "Show who reacted" as a pill's custom action, where the sheet exists.
private struct ShowReactorsAccessibilityAction: ViewModifier {
    let onShowSenders: (() -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let onShowSenders {
            content.accessibilityAction(named: Text(TimelineRowAccessibility.showReactorsActionTitle)) {
                onShowSenders()
            }
        } else {
            content
        }
    }
}

/// Who reacted to a message: a tab per emoji with its count, and the people
/// behind it. Names fill in from the room's members once they load.
private struct TimelineReactionsSheet: View {
    let item: TimelineItem
    let initialKey: String?
    let currentUserID: String
    let roomID: String
    let directory: TimelineReactorDirectory
    let onDismiss: () -> Void
    @Environment(\.appEnvironment) private var environment
    @State private var selectedKey: String?
    @State private var members: [RoomMemberSummary] = []

    private var groups: [TimelineReactionGroup] {
        var directory = directory
        directory.merge(members: members)
        return TimelineReactionSenders.groups(for: item, currentUserID: currentUserID, directory: directory)
    }

    var body: some View {
        let groups = self.groups
        let selectedGroup = groups.first { $0.key == selectedKey } ?? groups.first
        NavigationStack {
            VStack(spacing: 0) {
                if let selectedGroup {
                    reactionTabs(groups, selectedKey: selectedGroup.key)
                    reactorList(selectedGroup)
                } else {
                    SynaraEmptyState(
                        title: String(localized: "No Reactions"),
                        systemImage: "face.smiling",
                        message: String(localized: "Nobody has reacted to this message.")
                    )
                    .frame(maxHeight: .infinity)
                }
            }
            .background(SynaraColor.surface)
            .navigationTitle("Reactions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDismiss)
                        .accessibilityIdentifier("TimelineReactionsDoneButton")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            if selectedKey == nil {
                selectedKey = TimelineReactionsSheetTarget(item: item, initialKey: initialKey).selectedKey(in: groups)
            }
        }
        .task(id: roomID) {
            members = await environment.roomManagement.roomDetails(roomID: roomID)?.members ?? []
        }
    }

    private func reactionTabs(_ groups: [TimelineReactionGroup], selectedKey: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SynaraSpacing.small) {
                ForEach(groups) { group in
                    let isSelected = group.key == selectedKey
                    let countText = String(localized: "\(group.count) reactions")
                    Button {
                        self.selectedKey = group.key
                    } label: {
                        HStack(spacing: SynaraSpacing.xSmall) {
                            Text(group.key)
                            Text("\(group.count)")
                                .monospacedDigit()
                        }
                        .font(SynaraTypography.chipLabel)
                        .foregroundStyle(isSelected ? SynaraColor.accentText : SynaraColor.primaryText)
                        .padding(.horizontal, SynaraSpacing.medium)
                        .frame(minHeight: SynaraHitTarget.minimum)
                        .background(isSelected ? SynaraColor.accent.opacity(0.14) : SynaraColor.secondarySurface)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "\(group.key), \(countText)"))
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                    .accessibilityIdentifier("TimelineReactionsTab-\(group.key)")
                }
            }
            .padding(.horizontal, SynaraSpacing.large)
            .padding(.vertical, SynaraSpacing.small)
        }
    }

    private func reactorList(_ group: TimelineReactionGroup) -> some View {
        List {
            ForEach(group.reactors) { reactor in
                HStack(spacing: SynaraSpacing.medium) {
                    TimelineAvatar(senderID: reactor.userID, avatarURL: reactor.avatarURL, size: SynaraAvatarSize.list)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(reactor.title)
                            .font(SynaraTypography.emphasis)
                            .foregroundStyle(SynaraColor.primaryText)
                            .lineLimit(1)
                        Text(reactor.userID)
                            .font(SynaraTypography.messageMeta)
                            .foregroundStyle(SynaraColor.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, SynaraSpacing.xSmall)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("TimelineReactor-\(reactor.userID)")
            }
            if group.unnamedCount > 0 {
                Text(String(localized: "\(group.unnamedCount) more people"))
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.secondaryText)
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier("TimelineReactorList")
    }
}

private struct AgentApprovalPromptTimelineCard: View {
    let prompt: SynaraAgentApprovalPrompt
    let eventID: String
    /// This account's own terminal reaction, projected by Core.
    let decision: SynaraAgentApprovalCardDecision?
    var expiresAt: Date? = nil
    var isBusy: Bool = false
    let onReaction: (String) -> Void
    @State private var confirmApproveAlways = false
    @State private var now = Date()

    private var isExpired: Bool {
        guard decision == nil, let expiresAt else { return false }
        return now >= expiresAt
    }

    private var countdownLabel: String? {
        guard decision == nil, let expiresAt else { return nil }
        let seconds = max(0, Int(ceil(expiresAt.timeIntervalSince(now))))
        if seconds == 0 { return String(localized: "Expired") }
        if seconds < 60 { return "\(seconds)s left" }
        let minutes = seconds / 60
        let rem = seconds % 60
        return rem == 0 ? "\(minutes)m left" : "\(minutes)m \(rem)s left"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.medium) {
            HStack(alignment: .top, spacing: SynaraSpacing.small) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isExpired ? SynaraColor.secondaryText : SynaraColor.critical)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                    HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.small) {
                        Text(prompt.title)
                            .font(SynaraTypography.emphasis)
                            .foregroundStyle(SynaraColor.primaryText)
                            .lineLimit(2)
                            .accessibilityIdentifier("AgentApprovalPromptTitle-\(eventID)")
                        Spacer(minLength: 0)
                        if let countdownLabel {
                            Text(countdownLabel)
                                .font(SynaraTypography.chipLabel)
                                .foregroundStyle(isExpired ? SynaraColor.secondaryText : SynaraColor.warningText)
                                .padding(.horizontal, SynaraSpacing.small)
                                .padding(.vertical, 2)
                                .background(
                                    (isExpired ? SynaraColor.mutedControl : SynaraColor.warning.opacity(0.16)),
                                    in: Capsule()
                                )
                                .accessibilityIdentifier("AgentApprovalPromptCountdown-\(eventID)")
                        }
                    }
                    Text(prompt.body)
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let command = prompt.command {
                sourceBlock(command)
            } else if let sourceContext = prompt.sourceContext, sourceContext.isEmpty == false {
                sourceBlock(sourceContext)
            }

            if let decision {
                HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.small) {
                    Image(systemName: decision.reaction.systemImage)
                        .font(SynaraTypography.emphasis)
                        .foregroundStyle(decision.reaction.tint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(decision.title)
                            .font(SynaraTypography.emphasis)
                            .foregroundStyle(SynaraColor.primaryText)
                        Text(decision.detail())
                            .font(SynaraTypography.messageMeta)
                            .foregroundStyle(SynaraColor.secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("AgentApprovalPromptDecision-\(eventID)")
            } else if isExpired {
                Text("This approval request has expired.")
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("AgentApprovalPromptExpired-\(eventID)")
            } else {
                if confirmApproveAlways {
                    VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                        HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.xSmall) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(SynaraTypography.messageMeta)
                                .foregroundStyle(SynaraColor.criticalText)
                                .accessibilityHidden(true)
                            Text("Approve always permanently trusts this command pattern. Confirm only if you intend to allow it without future prompts.")
                                .font(SynaraTypography.messageMeta)
                                .foregroundStyle(SynaraColor.criticalText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: SynaraSpacing.small) {
                            Button("Cancel") {
                                confirmApproveAlways = false
                            }
                            .buttonStyle(.bordered)
                            .tint(SynaraColor.secondaryText)
                            .frame(minHeight: SynaraHitTarget.minimum)
                            .disabled(isBusy)

                            Button("Confirm approve always", role: .destructive) {
                                confirmApproveAlways = false
                                onReaction(SynaraAgentApprovalPromptReaction.approveAlways.actionIdentifier)
                            }
                            .buttonStyle(.bordered)
                            .tint(SynaraColor.criticalText)
                            .frame(minHeight: SynaraHitTarget.minimum)
                            .disabled(isBusy)
                            .accessibilityIdentifier("AgentApprovalPromptConfirmApproveAlways-\(eventID)")
                        }
                    }
                }

                // One row when it fits; else Approve once above the other
                // choices (when offered); at large Dynamic Type, one full-width button each.
                if visibleActions.contains(.approveOnce) && visibleActions.count > 1 {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: SynaraSpacing.small) {
                            ForEach(visibleActions) { actionButton($0, stacked: false) }
                        }
                        VStack(spacing: SynaraSpacing.small) {
                            actionButton(.approveOnce, stacked: true)
                            HStack(spacing: SynaraSpacing.small) {
                                ForEach(visibleActions.filter { $0 != .approveOnce }) { actionButton($0, stacked: true) }
                            }
                        }
                        VStack(spacing: SynaraSpacing.small) {
                            ForEach(visibleActions) { actionButton($0, stacked: true) }
                        }
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: SynaraSpacing.small) {
                            ForEach(visibleActions) { actionButton($0, stacked: false) }
                        }
                        VStack(spacing: SynaraSpacing.small) {
                            ForEach(visibleActions) { actionButton($0, stacked: true) }
                        }
                    }
                }

                if prompt.offeredReactions.contains(.approveOnce)
                    && !prompt.offeredReactions.contains(.approveSession)
                    && prompt.replyInstructions?.localizedCaseInsensitiveContains("approve session") == true {
                    Text("To approve for the whole session, reply !approve session.")
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onChange(of: isExpired) { expired in
            if expired {
                confirmApproveAlways = false
            }
        }
        .task(id: expiresAt) {
            guard decision == nil, let expiresAt else { return }
            while Task.isCancelled == false, decision == nil {
                let current = Date()
                now = current
                let remaining = expiresAt.timeIntervalSince(current)
                if remaining <= 0 {
                    return
                }
                let step = min(remaining + 0.05, 1.0)
                try? await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
            }
        }
    }

    /// The command (or the full request when there is no command) shown
    /// once, as plain selectable text on a quiet inset.
    private func sourceBlock(_ text: String) -> some View {
        ScrollView(.vertical, showsIndicators: true) {
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(SynaraColor.primaryText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 160)
        .fixedSize(horizontal: false, vertical: true)
        .padding(SynaraSpacing.small)
        .synaraAccessibleSurfaceFill(
            SynaraColor.mutedControl.opacity(0.45),
            opaqueFill: SynaraColor.surface
        )
        .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.control, style: .continuous))
        .accessibilityIdentifier("AgentApprovalPromptSource-\(eventID)")
    }

    /// Approve always gives way to its confirmation while that is open.
    private var visibleActions: [SynaraAgentApprovalPromptReaction] {
        prompt.offeredReactions.filter { !(confirmApproveAlways && $0 == .approveAlways) }
    }

    /// In one row the labels keep one line so `ViewThatFits` can measure
    /// them; stacked they share the available width and may wrap.
    @ViewBuilder
    private func actionButton(_ action: SynaraAgentApprovalPromptReaction, stacked: Bool) -> some View {
        let button = Button {
            guard isBusy == false else { return }
            if action == .approveAlways {
                confirmApproveAlways = true
            } else {
                confirmApproveAlways = false
                onReaction(action.actionIdentifier)
            }
        } label: {
            HStack(spacing: SynaraSpacing.xSmall) {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
                Label(action.title, systemImage: action.systemImage)
                    .labelStyle(.titleAndIcon)
            }
                .font(.subheadline.weight(.semibold))
                .lineLimit(stacked ? 2 : 1)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: !stacked, vertical: false)
                .frame(maxWidth: stacked ? .infinity : nil, minHeight: SynaraHitTarget.minimum)
                .contentShape(Rectangle())
                .foregroundStyle(action == .approveOnce ? Color.white : action.labelTint)
        }
        .disabled(isBusy)
        .controlSize(.large)
        .tint(action == .approveOnce ? SynaraColor.accentFill : action.buttonTint)
        .accessibilityLabel(action.accessibilityTitle)
        .accessibilityIdentifier("AgentApprovalPromptReaction-\(action.accessibilityIdentifierSuffix)-\(eventID)")

        // Approve once is the expected path; the other two stay quieter.
        if action == .approveOnce {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}

private struct AgentApprovalButtonStyle: ViewModifier {
    let action: SynaraAgentCardAction

    func body(content: Content) -> some View {
        switch action.kind {
        case .some("approve"):
            content
                .buttonStyle(.borderedProminent)
                .tint(SynaraColor.accentFill)
        case .some("reject"):
            content
                .foregroundStyle(SynaraColor.criticalText)
                .buttonStyle(.bordered)
                .tint(SynaraColor.critical)
        default:
            content
                .buttonStyle(.borderedProminent)
                .tint(action.tint)
        }
    }
}

private struct AgentCardLinkPreview: View {
    let urlString: String

    var body: some View {
        HStack(spacing: SynaraSpacing.xSmall) {
            Image(systemName: "link")
                .font(SynaraTypography.messageMeta)
                .foregroundStyle(SynaraColor.secondaryText)
                .accessibilityHidden(true)
            Text(urlString)
                .font(SynaraTypography.messageMeta)
                .foregroundStyle(SynaraColor.accentText)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AgentCardTimelineRow: View {
    let card: SynaraAgentCard
    let onAction: (SynaraAgentCardAction) -> Void

    var body: some View {
        let visibleActions = card.actions.filter { SynaraAgentCardActionResolver.shouldRender($0) }

        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            VStack(alignment: .leading, spacing: 2) {
                Text(card.title)
                    .font(SynaraTypography.emphasis)
                    .foregroundStyle(SynaraColor.primaryText)
                    .lineLimit(2)
                    .accessibilityIdentifier("AgentCardTitle")
                if let status = card.status {
                    Text(status)
                        .font(SynaraTypography.messageMeta.weight(.medium))
                        .foregroundStyle(SynaraColor.agentText)
                        .lineLimit(1)
                }
            }

            if let summary = card.summary {
                Text(summary)
                    .font(SynaraTypography.body)
                    .foregroundStyle(SynaraColor.primaryText)
                    .lineLimit(3)
            }

            AgentApprovalDetails(card: card)

            if let linkAction = visibleActions.first(where: { $0.url != nil }),
               let previewURL = linkAction.url
            {
                AgentCardLinkPreview(urlString: previewURL)
            }

            if visibleActions.isEmpty == false {
                let approvalActions = visibleActions.filter(\.isApprovalDecision)
                let secondaryActions = visibleActions.filter { action in
                    action.isApprovalDecision == false && action.url != nil
                }

                ForEach(secondaryActions, id: \.id) { action in
                    Button {
                        onAction(action)
                    } label: {
                        HStack {
                            Text(action.title)
                                .font(SynaraTypography.body.weight(.medium))
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(SynaraTypography.messageMeta.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(SynaraColor.accent)
                    .accessibilityHint("Performs \(action.title)")
                    .accessibilityIdentifier("AgentCardAction-\(action.id)")
                }

                if approvalActions.isEmpty == false {
                    HStack(spacing: SynaraSpacing.small) {
                        ForEach(approvalActions, id: \.id) { action in
                            Button {
                                onAction(action)
                            } label: {
                                Label(action.title, systemImage: action.systemImage)
                                    .labelStyle(.titleAndIcon)
                                    .font(SynaraTypography.body.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .modifier(AgentApprovalButtonStyle(action: action))
                            .accessibilityHint("Performs \(action.title)")
                            .accessibilityIdentifier("AgentCardAction-\(action.id)")
                        }
                    }
                }
            }
        }
    }
}

/// Facts the card actually carries, as plain label/value rows. Rows
/// without data are left out rather than filled with placeholder text.
private struct AgentApprovalDetails: View {
    let card: SynaraAgentCard

    var body: some View {
        let rows = detailRows
        if rows.isEmpty == false {
            VStack(spacing: SynaraSpacing.xSmall) {
                ForEach(rows, id: \.title) { row in
                    AgentDetailRow(title: row.title, value: row.value)
                }
            }
            .padding(.vertical, SynaraSpacing.xSmall)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(SynaraColor.separator.opacity(0.6))
                    .frame(height: 0.5)
                    .accessibilityHidden(true)
            }
        }
    }

    private var detailRows: [(title: String, value: String)] {
        var rows: [(title: String, value: String)] = []
        if let target = card.artifacts.first?.title {
            rows.append((String(localized: "Target"), target))
        }
        let changes = card.artifacts.count + card.code.count + card.diffs.count
        if changes > 0 {
            rows.append((String(localized: "Changes"), String(localized: "\(changes) items changed")))
        }
        if card.logs.isEmpty == false {
            rows.append((String(localized: "Checks"), String(localized: "\(card.logs.count) passed")))
        }
        return rows
    }
}

private struct AgentDetailRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.medium) {
            Text(title)
                .font(SynaraTypography.messageMeta)
                .foregroundStyle(SynaraColor.secondaryText)
                .frame(width: 76, alignment: .leading)
            Text(value)
                .font(SynaraTypography.messageMeta)
                .foregroundStyle(SynaraColor.primaryText)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

private extension SynaraAgentCardAction {
    var systemImage: String {
        switch kind {
        case .some("approve"):
            return "checkmark"
        case .some("reject"):
            return "xmark"
        case .some("open"), .some("open_url"):
            return "safari"
        default:
            return "doc.on.doc"
        }
    }

    /// Approve and reject are styled by `AgentApprovalButtonStyle`.
    var tint: Color {
        SynaraColor.agent
    }
}

private extension SynaraAgentApprovalPromptReaction {
    /// Monochrome glyphs for the buttons and decision line. The emoji in
    /// `reactionKey` are protocol values that are sent, never shown.
    var systemImage: String {
        switch self {
        case .approveOnce:
            return "checkmark"
        case .approveSession:
            return "clock.arrow.circlepath"
        case .approveAlways:
            return "infinity"
        case .deny:
            return "xmark"
        }
    }

    var buttonTint: Color {
        self == .deny ? SynaraColor.critical : SynaraColor.accent
    }

    /// Label colour on the bordered (tinted) buttons; the AA text variants.
    var labelTint: Color {
        self == .deny ? SynaraColor.criticalText : SynaraColor.accentText
    }

    var accessibilityTitle: String {
        switch self {
        case .approveOnce:
            return String(localized: "Approve once")
        case .approveSession:
            return String(localized: "Approve for session")
        case .approveAlways:
            return String(localized: "Approve always")
        case .deny:
            return String(localized: "Deny")
        }
    }

    var tint: Color {
        switch self {
        case .approveOnce, .approveSession, .approveAlways:
            return SynaraColor.success
        case .deny:
            return SynaraColor.critical
        }
    }
}

private struct ComposerView: View {
    let roomID: String
    @Binding var text: String
    let placeholder: String
    let replyTarget: ComposerRelationTarget?
    let editTarget: ComposerRelationTarget?
    let uploadState: MediaUploadState
    let sendError: String?
    let onCancelRelation: () -> Void
    let onSend: (String) -> Void
    let onMockMediaUpload: (MediaUploadSource) -> Void
    let onFileURL: (URL) -> Void
    #if canImport(UIKit)
        let onCameraImage: (UIImage) -> Void
    #endif
    let onUploadFailed: (String) -> Void
    @Binding var selectedPhotos: [PhotosPickerItem]
    @Binding var attachmentDrafts: [ComposerAttachmentDraft]
    var isSending = false
    #if canImport(UIKit)
        var onPasteImages: ([UIImage]) -> Void = { _ in }
    #endif
    @Binding var isFocusedExternally: Bool
    /// The latest finished send; the composer drops what it sent and keeps
    /// what was typed since.
    var sentDraft: ComposerSentDraft?
    /// Sends a picked GIF as its provider link, with the composer's reply
    /// or thread relation; the typed draft is kept.
    var onSendGif: ((GifResult) -> Void)?
    /// People picked from the @ suggestions; the send turns them into pills.
    @Binding var mentions: [ComposerMention]
    var currentUserID = ""
    /// Sends a command's message (/me, /shrug, /spoiler...) with the
    /// composer's relation; the second value is the command as typed, which
    /// leaves the composer once the send is accepted. Without it, text
    /// starting with "/" is sent as typed.
    var onSendCommandMessage: ((SynaraCommandMessage, String) -> Void)?
    /// Sends a /poll with the composer's relation, as above.
    var onSendCommandPoll: ((SynaraCommandPoll, String) -> Void)?
    var isDirectRoom = false
    var onSendVoiceClip: ((RecordedVoiceClip, [String]) -> Void)? = nil
    @Environment(\.appEnvironment) private var environment
    @StateObject private var voiceRecorder = VoiceMessageRecorder()
    @ObservedObject private var voiceCoordinator = RoomVoiceCoordinator.shared
    @State private var configuredAgentUserIDs: [String] = []
    @State private var voiceRoomMembers: [RoomMemberSummary] = []
    @State private var voiceError: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.synaraOpenUserProfile) private var openUserProfile
    /// The room's members, loaded the first time "@" is typed.
    @State private var mentionMembers: [RoomMemberSummary]?
    /// Core's commands for the "/prefix" being typed.
    @State private var commandSuggestions: [SynaraCommandSuggestion] = []
    @State private var isRunningCommand = false
    /// Core's copy for a command it refused or could not finish.
    @State private var commandError: String?
    /// Core's short confirmation of a command that ran (/topic, /invite...).
    @State private var commandNotice: String?
    @State private var commandConfirmation: ComposerCommandConfirmation?
    @State private var commandHelp: ComposerCommandHelp?
    @State private var typingNotifier: ComposerTypingNotifier?
    @State private var isAttachmentSheetPresented = false
    @State private var gifPickerRequest: GifPickerRequest?
    /// The attachment sheet hands over to the GIF picker once it is gone.
    @State private var opensGifPickerAfterAttachmentSheet = false
    @State private var gifCommandError: String?
    @State private var isFileImporterPresented = false
    #if canImport(UIKit)
        @State private var isCameraPresented = false
    #endif
    @State private var isFormattingBarVisible = false
    @State private var composerSelection = ComposerTextSelection.empty
    @State private var formattingRevision = 0
    @State private var liveText: String?
    @State private var draftPublishTask: Task<Void, Never>?
    @State private var composerFieldHeight: CGFloat = {
        #if canImport(UIKit)
            ComposerTextMetrics.singleLineHeight(font: ComposerTextMetrics.font)
        #else
            34
        #endif
    }()

    #if canImport(UIKit)
        // The UIKit editor owns first-responder changes through its binding.
        // FocusState requires a SwiftUI .focused field, which this branch does not use.
        @State private var isComposerFocused = false
    #else
        @FocusState private var isComposerFocused: Bool
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
            if let replyTarget {
                ComposerRelationBanner(
                    target: replyTarget,
                    isCancelDisabled: isSending,
                    onCancel: onCancelRelation
                )
            }

            if let editTarget {
                ComposerRelationBanner(
                    target: editTarget,
                    isCancelDisabled: isSending,
                    onCancel: onCancelRelation
                )
            }

            if let sendError {
                Text(sendError)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.criticalText)
                    .accessibilityIdentifier("ComposerErrorText")
            }

            if let voiceError {
                Text(voiceError)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.criticalText)
                    .accessibilityIdentifier("ComposerVoiceErrorText")
            }

            if let gifCommandError {
                Text(gifCommandError)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.criticalText)
                    .accessibilityIdentifier("ComposerGifCommandError")
            }

            if let commandError {
                Text(verbatim: commandError)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.criticalText)
                    .accessibilityIdentifier("ComposerCommandError")
            }

            if let commandNotice {
                Label {
                    Text(verbatim: commandNotice)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(SynaraColor.accent)
                }
                .labelStyle(.titleAndIcon)
                .font(SynaraTypography.supporting)
                .foregroundStyle(SynaraColor.secondaryText)
                .transition(.opacity)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ComposerCommandNotice")
                .task(id: commandNotice) {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    guard Task.isCancelled == false else { return }
                    self.commandNotice = nil
                }
            }

            if attachmentDrafts.isEmpty == false {
                composerAttachmentDrafts
            }

            if mentionSuggestions.isEmpty == false {
                ComposerMentionSuggestions(members: mentionSuggestions, onPick: pickMention)
                    .transition(.opacity)
            }

            if visibleCommandSuggestions.isEmpty == false {
                ComposerCommandSuggestions(suggestions: visibleCommandSuggestions, onPick: pickCommand)
                    .transition(.opacity)
            }

            if isFormattingBarVisible {
                ComposerFormattingBar { format in
                    applyFormatting(format)
                }
                .padding(.vertical, SynaraSpacing.xSmall)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            composerControls

            if case let .uploading(progress) = uploadState {
                ProgressView(value: progress)
                    .accessibilityIdentifier("MediaUploadProgress")
            } else if case let .failed(message) = uploadState {
                Text(message)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.criticalText)
                    .accessibilityIdentifier("MediaUploadErrorText")
            }
        }
        .padding(.horizontal, SynaraSpacing.medium)
        .padding(.top, SynaraSpacing.xSmall)
        .padding(.bottom, SynaraSpacing.xSmall)
        // The timeline gives up height first; the composer shrinks (and its
        // field scrolls) only when the screen has no more to give.
        .layoutPriority(1)
        .animation(.easeInOut(duration: 0.18), value: isFormattingBarVisible)
        .animation(.easeOut(duration: 0.12), value: mentionSuggestions.map(\.userID))
        .animation(.easeOut(duration: 0.12), value: visibleCommandSuggestions.map(\.name))
        // Members load for the @ suggestions, and whenever the text holds an
        // "@" (pasted, or typed without a pick) so the send can resolve it.
        .task(id: needsMentionMembers ? roomID : "") {
            guard needsMentionMembers, mentionMembers == nil else { return }
            mentionMembers = await environment.roomManagement.roomDetails(roomID: roomID)?.members ?? []
        }
        .task(id: commandSuggestionTaskID) {
            guard let query = commandQuery else {
                commandSuggestions = []
                return
            }
            // Coalesce fast typing; a newer prefix cancels this request.
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard Task.isCancelled == false else { return }
            let suggestions = await environment.composerCommands.suggestions(roomID: roomID, prefix: query)
            guard Task.isCancelled == false, commandQuery == query else { return }
            commandSuggestions = suggestions
        }
        .onChange(of: isComposerFocused) { focused in
            isFocusedExternally = focused
            updateOutgoingTyping()
        }
        .onChange(of: currentText) { _ in
            updateOutgoingTyping()
            gifCommandError = nil
            commandError = nil
            voiceError = nil
        }
        .task(id: roomID) {
            if let prefs = try? await environment.matrix.agentNotificationPreferences() {
                configuredAgentUserIDs = prefs.agentUserIDs
            } else {
                configuredAgentUserIDs = []
            }
            if isDirectRoom == false, configuredAgentUserIDs.isEmpty == false {
                let members = await environment.roomManagement.roomDetails(roomID: roomID)?.members ?? []
                voiceRoomMembers = members.filter { $0.membership == .join || $0.membership == .invite }
            } else {
                voiceRoomMembers = []
            }
        }
        .onChange(of: roomID) { _ in
            voiceRecorder.cancel()
        }
        .onDisappear {
            voiceRecorder.cancel()
        }
        .onChange(of: text) { value in
            reconcileExternalText(value)
        }
        .onChange(of: sentDraft) { sent in
            if let sent {
                finishSentDraft(sent)
            }
        }
        .onChange(of: roomID) { _ in
            typingNotifier?.stop()
            typingNotifier = makeTypingNotifier()
        }
        .onAppear {
            if liveText == nil {
                liveText = text
            }
            if typingNotifier == nil {
                typingNotifier = makeTypingNotifier()
            }
            isFocusedExternally = isComposerFocused
            updateOutgoingTyping()
        }
        .onDisappear {
            flushExternalText()
            isFocusedExternally = false
            typingNotifier?.stop()
        }
        .sheet(isPresented: $isAttachmentSheetPresented, onDismiss: {
            if opensGifPickerAfterAttachmentSheet {
                opensGifPickerAfterAttachmentSheet = false
                gifPickerRequest = GifPickerRequest()
            }
        }) {
            AttachmentOptionsSheet(
                onMockMediaUpload: { source in
                    isAttachmentSheetPresented = false
                    onMockMediaUpload(source)
                },
                onFile: {
                    isAttachmentSheetPresented = false
                    guard remainingAttachmentSlots > 0 else {
                        onUploadFailed(ComposerAttachmentDraftList.userMessage(for: .limitReached))
                        return
                    }
                    isFileImporterPresented = true
                },
                onCamera: {
                    isAttachmentSheetPresented = false
                    guard remainingAttachmentSlots > 0 else {
                        onUploadFailed(ComposerAttachmentDraftList.userMessage(for: .limitReached))
                        return
                    }
                    #if canImport(UIKit)
                        if CameraCaptureSupport.isAvailable {
                            isCameraPresented = true
                        } else {
                            onUploadFailed(String(localized: "Camera is not available on this device."))
                        }
                    #endif
                },
                selectedPhotos: $selectedPhotos,
                maxSelectionCount: remainingAttachmentSlots,
                onGif: canOfferGifPicker ? {
                    opensGifPickerAfterAttachmentSheet = true
                    isAttachmentSheetPresented = false
                } : nil
            )
            .presentationDetents([
                .height(
                    CGFloat(
                        260
                            + (canOfferGifPicker ? 60 : 0)
                    )
                ),
            ])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $gifPickerRequest) { request in
            if let provider = gifSearch.provider {
                GifPickerSheet(provider: provider, initialQuery: request.initialQuery) { gif in
                    onSendGif?(gif)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(item: $commandHelp) { help in
            ComposerCommandHelpSheet(commands: help.commands)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .alert(
            commandConfirmation?.title ?? "",
            isPresented: Binding(
                get: { commandConfirmation != nil },
                set: { isPresented in
                    if isPresented == false {
                        commandConfirmation = nil
                    }
                }
            ),
            presenting: commandConfirmation
        ) { confirmation in
            Button(role: .destructive) {
                runCommand(confirmation.text, confirmed: true)
            } label: {
                Text(verbatim: confirmation.confirmLabel)
            }
            // No accessibility identifier: on an alert button it nests a
            // second copy of the button in the accessibility tree.
            // Cancel leaves the command in the composer, as typed.
            Button("Cancel", role: .cancel) {}
        } message: { confirmation in
            Text(verbatim: confirmation.message)
        }
        .onChange(of: selectedPhotos) { items in
            if items.isEmpty == false {
                isAttachmentSheetPresented = false
            }
        }
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                guard isSending == false, let url = urls.first else {
                    return
                }
                onFileURL(url)
            case .failure:
                onUploadFailed(String(localized: "Attachment could not be loaded. Try again."))
            }
        }
        #if canImport(UIKit)
        .fullScreenCover(isPresented: $isCameraPresented) {
            CameraImagePicker(
                onImage: { image in
                    isCameraPresented = false
                    onCameraImage(image)
                },
                onCancel: {
                    isCameraPresented = false
                }
            )
            .ignoresSafeArea()
        }
        #endif
    }

    private var sendButtonTint: Color {
        canSubmit && isBusy == false ? SynaraColor.accentFill : SynaraColor.secondarySurface
    }

    /// A send or a command in flight.
    private var isBusy: Bool {
        isSending || isRunningCommand
    }

    @ViewBuilder
    private var composerControls: some View {
        if voiceRecorder.isRecording {
            VoiceRecorderComposerBar(
                elapsedMilliseconds: voiceRecorder.elapsedMilliseconds,
                levels: voiceRecorder.liveLevels,
                isSending: isSending,
                mentionTargetLabel: voiceMentionTargetLabel,
                onCancel: {
                    voiceRecorder.cancel()
                    voiceError = nil
                },
                onSend: finishAndSendVoiceRecording
            )
        } else if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                composerInputSurface(showsFormattingToggle: false)

                HStack(spacing: SynaraSpacing.small) {
                    attachmentButton
                    formattingButton
                    Spacer(minLength: SynaraSpacing.small)
                    sendButton
                }
            }
        } else {
            HStack(alignment: .bottom, spacing: SynaraSpacing.xSmall) {
                composerInputSurface(showsFormattingToggle: true, showsAttachment: true)
                sendButton
            }
        }
    }

    private var voiceRoomAgents: [RoomVoiceAgent] {
        let ids = VoiceMessageLogic.roomAgentUserIDs(
            roomMemberIDs: voiceRoomMembers.map(\.userID),
            agentUserIDs: configuredAgentUserIDs,
            currentUserID: currentUserID
        )
        let byID = Dictionary(uniqueKeysWithValues: voiceRoomMembers.map { ($0.userID, $0.title) })
        return ids.map { userID in
            RoomVoiceAgent(userID: userID, displayName: byID[userID] ?? userID)
        }
    }

    private var voiceMentionUserIDs: [String] {
        VoiceMessageLogic.resolveMentionUserIDs(
            isDirect: isDirectRoom,
            roomMemberIDs: voiceRoomMembers.map(\.userID),
            agentUserIDs: configuredAgentUserIDs,
            currentUserID: currentUserID,
            selectedAgentID: voiceCoordinator.selectedAgentByRoom[roomID]
        )
    }

    private var voiceMentionTargetLabel: String? {
        guard let targetID = voiceMentionUserIDs.first else { return nil }
        if let agent = voiceRoomAgents.first(where: { $0.userID == targetID }) {
            return agent.displayName
        }
        return targetID
    }

    private func startVoiceRecording() {
        guard isBusy == false else { return }
        voiceError = nil
        Task {
            do {
                try await voiceRecorder.start()
            } catch {
                voiceError = error.localizedDescription
                SynaraHaptics.trigger(.warning)
            }
        }
    }

    private func finishAndSendVoiceRecording() {
        do {
            let clip = try voiceRecorder.stopAndFinalize()
            voiceError = nil
            onSendVoiceClip?(clip, voiceMentionUserIDs)
        } catch {
            voiceError = error.localizedDescription
            SynaraHaptics.trigger(.warning)
        }
    }

    private var attachmentButton: some View {
        Button {
            isAttachmentSheetPresented = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .regular))
                .frame(width: 34, height: 34)
                .background(SynaraColor.secondarySurface.opacity(0.7))
                .foregroundStyle(SynaraColor.primaryText)
                .clipShape(Circle())
                .frame(width: 44, height: 44)
        }
        .buttonStyle(SynaraTactileButtonStyle())
        .contentShape(Rectangle())
        .disabled(isSending)
        .accessibilityLabel("Attach")
        .accessibilityIdentifier("AttachmentButton")
    }

    private var formattingButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                isFormattingBarVisible.toggle()
            }
            isComposerFocused = true
        } label: {
            Image(systemName: isFormattingBarVisible ? "textformat.alt" : "textformat")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 28, height: 28)
                .foregroundStyle(isFormattingBarVisible ? SynaraColor.accent : SynaraColor.secondaryText)
                .background(isFormattingBarVisible ? SynaraColor.accent.opacity(0.12) : Color.clear)
                .clipShape(Circle())
                .frame(width: 44, height: 44)
        }
        .buttonStyle(SynaraTactileButtonStyle())
        .contentShape(Rectangle())
        .accessibilityLabel(isFormattingBarVisible ? "Hide formatting toolbar" : "Show formatting toolbar")
        .accessibilityAddTraits(isFormattingBarVisible ? .isSelected : [])
        .accessibilityIdentifier("ComposerFormattingToggle")
    }

    /// A fixed 44 pt slot, so the field's width never jumps; the button
    /// scales and fades in with the first character and out with the last.
    private var sendButton: some View {
        ZStack {
            if canSubmit {
                Button(action: submitMessage) {
                    ZStack {
                        Circle()
                            .fill(sendButtonTint)
                            .frame(width: 34, height: 34)
                        if isBusy {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Color.white)
                        } else {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color.white)
                        }
                    }
                    .frame(width: 44, height: 44)
                }
                .buttonStyle(SynaraTactileButtonStyle())
                .contentShape(Rectangle())
                .disabled(isBusy)
                .accessibilityLabel(editTarget == nil ? "Send" : "Save edit")
                .accessibilityHint(composerSendAccessibilityHint)
                .accessibilityIdentifier("ComposerSendButton")
                .transition(
                    reduceMotion
                        ? .opacity
                        : .scale(scale: 0.8).combined(with: .opacity)
                )
            } else if editTarget == nil, onSendVoiceClip != nil {
                Button(action: startVoiceRecording) {
                    ZStack {
                        Circle()
                            .fill(SynaraColor.secondarySurface.opacity(0.7))
                            .frame(width: 34, height: 34)
                        Image(systemName: "mic.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(SynaraColor.primaryText)
                    }
                    .frame(width: 44, height: 44)
                }
                .buttonStyle(SynaraTactileButtonStyle())
                .contentShape(Rectangle())
                .disabled(isBusy)
                .accessibilityLabel("Record voice message")
                .accessibilityIdentifier("ComposerVoiceRecordButton")
                .transition(.opacity)
            }
        }
        .frame(width: 44, height: 44)
        .animation(.easeOut(duration: 0.15), value: canSubmit)
    }

    private func composerInputSurface(showsFormattingToggle: Bool, showsAttachment: Bool = false) -> some View {
        HStack(alignment: .bottom, spacing: SynaraSpacing.xSmall) {
            if showsAttachment {
                attachmentButton
            }

            composerField
                .frame(minHeight: SynaraHitTarget.minimum)

            if showsFormattingToggle {
                formattingButton
            }
        }
        .padding(.leading, showsAttachment ? 0 : SynaraSpacing.small)
        .padding(.trailing, SynaraSpacing.xSmall)
        .padding(.vertical, 2)
        .synaraChromeGlass(
            in: RoundedRectangle(cornerRadius: SynaraRadius.composer + 2, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ComposerInputSurface")
    }

    private var canSubmit: Bool {
        if editTarget != nil {
            return currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }
        return ComposerAttachmentDraftList.canSend(text: currentText, drafts: attachmentDrafts)
    }

    private var resolvedPlaceholder: String {
        if let editTarget {
            return editTarget.isLocalPending
                ? String(localized: "Edit unsent message...")
                : String(localized: "Edit message...")
        }
        return placeholder
    }

    private var composerSendAccessibilityHint: String {
        if editTarget != nil {
            return isSending
                ? String(localized: "Saving the edited message")
                : String(localized: "Saves the edited message")
        }
        return isSending
            ? String(localized: "Sending the current message and attachments")
            : String(localized: "Sends the current message and attachments")
    }

    private var remainingAttachmentSlots: Int {
        max(0, ComposerAttachmentDraftList.maxCount - attachmentDrafts.count)
    }

    private var gifSearch: GifSearchAvailability {
        GifSearchAvailability.resolve(settings: environment.settings)
    }

    /// GIFs go out as new messages, so an edit never offers them.
    private var canOfferGifPicker: Bool {
        onSendGif != nil && editTarget == nil && gifSearch.provider != nil
    }

    /// `/gif` or `/gif <search>` as the whole message opens the picker with
    /// that search instead of sending. Returns whether it handled the text.
    private func handleGifCommand(_ messageBody: String) -> Bool {
        guard onSendGif != nil,
              editTarget == nil,
              let query = GifCommand.query(in: messageBody)
        else {
            return false
        }
        let availability = gifSearch
        guard availability.provider != nil else {
            gifCommandError = availability.commandUnavailableMessage
            return true
        }
        draftPublishTask?.cancel()
        liveText = ""
        composerSelection = .empty
        formattingRevision += 1
        text = ""
        gifCommandError = nil
        gifPickerRequest = GifPickerRequest(initialQuery: query)
        return true
    }

    private var composerAttachmentDrafts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SynaraSpacing.small) {
                ForEach(attachmentDrafts) { draft in
                    ComposerAttachmentDraftChip(draft: draft, isSending: isSending) {
                        guard isSending == false else {
                            return
                        }
                        attachmentDrafts = ComposerAttachmentDraftList.remove(
                            id: draft.id,
                            from: attachmentDrafts
                        )
                    }
                }
            }
            .padding(.horizontal, SynaraSpacing.xSmall)
            .padding(.vertical, SynaraSpacing.xSmall)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("ComposerAttachmentDraftList")
        }
    }

    @ViewBuilder
    private var composerField: some View {
        #if canImport(UIKit)
            ComposerTextView(
                text: composerTextBinding,
                selection: $composerSelection,
                height: $composerFieldHeight,
                placeholder: resolvedPlaceholder,
                formattingRevision: formattingRevision,
                isFocused: $isComposerFocused,
                onPasteImages: onPasteImages
            )
            // Flexible, not fixed: on a short screen (keyboard up) the field
            // takes the height it is offered and scrolls, instead of keeping
            // its full height and spilling past the composer's edges.
            .frame(
                minHeight: min(composerFieldHeight, ComposerTextMetrics.singleLineHeight(font: ComposerTextMetrics.font)),
                idealHeight: composerFieldHeight,
                maxHeight: composerFieldHeight
            )
        #else
            TextField(resolvedPlaceholder, text: composerTextBinding, axis: .vertical)
                .font(SynaraTypography.body)
                .focused($isComposerFocused)
                .lineLimit(1 ... 5)
                .frame(minHeight: composerFieldHeight)
                .accessibilityIdentifier("ComposerTextField")
                .onChange(of: currentText) { _ in
                    updateComposerFieldHeight()
                }
                .onChange(of: isComposerFocused) { _ in
                    updateComposerFieldHeight()
                }
        #endif
    }

    private func updateComposerFieldHeight() {
        #if canImport(UIKit)
            let singleLineHeight = ComposerTextMetrics.singleLineHeight(font: ComposerTextMetrics.font)
            if currentText.isEmpty, isComposerFocused == false {
                composerFieldHeight = singleLineHeight
                return
            }

            let lineCount = max(1, currentText.components(separatedBy: .newlines).count)
            let estimatedLineHeight = ComposerTextMetrics.font.lineHeight
            let estimatedHeight = ceil(estimatedLineHeight * CGFloat(lineCount))
                + ComposerTextMetrics.textContainerInset.top
                + ComposerTextMetrics.textContainerInset.bottom
            composerFieldHeight = min(
                max(estimatedHeight, singleLineHeight),
                ComposerTextMetrics.maxHeight
            )
        #endif
    }

    private func applyFormatting(_ format: ComposerMarkdownFormat) {
        #if canImport(UIKit)
            let targetSelection = ComposerTextInputRegistry.selectionForFormatting(
                format,
                fallback: composerSelection
            )
        #else
            let targetSelection = composerSelection
        #endif
        let result = ComposerMarkdown.apply(format, to: currentText, selection: targetSelection)
        setLiveText(result.text)
        composerSelection = result.selection
        formattingRevision += 1
        isComposerFocused = true
    }

    private var mentionQuery: ComposerMentions.Query? {
        guard composerSelection.length == 0 else { return nil }
        return ComposerMentions.query(in: currentText, cursor: composerSelection.location)
    }

    private var mentionSuggestions: [RoomMemberSummary] {
        guard let mentionQuery, let mentionMembers else { return [] }
        return ComposerMentions.suggestions(
            for: mentionQuery.text,
            members: mentionMembers,
            excluding: currentUserID
        )
    }

    /// Commands are offered for new messages only, not while editing.
    private var commandsAreAvailable: Bool {
        editTarget == nil && onSendCommandMessage != nil
    }

    private var commandQuery: String? {
        guard commandsAreAvailable else { return nil }
        return ComposerCommandInput.suggestionQuery(
            in: currentText,
            cursor: composerSelection.location,
            selectionLength: composerSelection.length
        )
    }

    /// Changes with the typed prefix, so a newer one cancels the request.
    private var commandSuggestionTaskID: String {
        commandQuery.map { "/" + $0 } ?? ""
    }

    private var visibleCommandSuggestions: [SynaraCommandSuggestion] {
        commandQuery == nil ? [] : commandSuggestions
    }

    private var needsMentionMembers: Bool {
        mentionQuery != nil || currentText.contains("@")
    }

    private func pickCommand(_ suggestion: SynaraCommandSuggestion) {
        let result = ComposerCommandInput.insert(suggestion, in: currentText)
        setLiveText(result.text)
        composerSelection = ComposerTextSelection(location: result.cursor, length: 0)
        formattingRevision += 1
        isComposerFocused = true
        commandSuggestions = []
    }

    /// "@Name" typed without picking a suggestion joins the picked mentions
    /// when Core finds exactly one member by that name, so the send links it.
    private func mergeTypedMentions(in body: String) {
        guard body.contains("@"), let members = mentionMembers, members.isEmpty == false else {
            return
        }
        let typed = environment.composerCommands.resolveMentions(
            text: body,
            members: members,
            ownUserID: currentUserID
        )
        guard typed.isEmpty == false else { return }
        let merged = ComposerTypedMentions.merge(typed, into: mentions)
        if merged != mentions {
            mentions = merged
        }
    }

    /// Asks Core to run the composer text as a command. The text stays in
    /// the composer until Core has answered, and stays on an error.
    private func runCommand(_ messageBody: String, confirmed: Bool) {
        guard isRunningCommand == false else { return }
        let commandText = messageBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let commands = environment.composerCommands
        let roomID = roomID
        let gifUnavailableMessage = canOfferGifPicker ? nil : gifSearch.commandUnavailableMessage
        commandError = nil
        commandNotice = nil
        isRunningCommand = true
        Task { @MainActor in
            let action: ComposerCommandAction
            do {
                let outcome = try await commands.run(roomID: roomID, text: commandText, confirmed: confirmed)
                action = ComposerCommandFlow.action(
                    for: outcome,
                    text: messageBody,
                    gifUnavailableMessage: gifUnavailableMessage
                )
            } catch {
                let message = error.localizedDescription
                action = .error(message.isEmpty ? SynaraCommandError.failed.message : message)
            }
            isRunningCommand = false
            applyCommandAction(action, sentText: messageBody)
        }
    }

    private func applyCommandAction(_ action: ComposerCommandAction, sentText: String) {
        if action.clearsComposerNow {
            finishSentDraft(ComposerSentDraft(id: 0, sentText: sentText))
        }
        switch action {
        case let .notice(message):
            commandNotice = message
        case let .confirm(confirmation):
            commandConfirmation = confirmation
        case let .sendMessage(message):
            onSendCommandMessage?(message, sentText)
        case let .sendPoll(poll):
            if let onSendCommandPoll {
                onSendCommandPoll(poll, sentText)
            } else {
                commandError = SynaraCommandError.pollFailed.message
            }
        case let .openGifPicker(query):
            gifPickerRequest = GifPickerRequest(initialQuery: query)
        case let .error(message):
            commandError = message
            SynaraHaptics.trigger(.warning)
        case let .navigate(roomID, eventID):
            environment.router.route(to: .room(id: roomID, eventID: eventID))
        case let .openProfile(userID):
            openUserProfile?(userID)
        case let .help(commands):
            commandHelp = ComposerCommandHelp(commands: commands)
        }
    }

    private func pickMention(_ member: RoomMemberSummary) {
        guard let mentionQuery else { return }
        let mention = ComposerMention(userID: member.userID, displayName: member.title)
        let result = ComposerMentions.insert(
            mention,
            replacing: mentionQuery,
            cursor: composerSelection.location,
            in: currentText
        )
        setLiveText(result.text)
        composerSelection = ComposerTextSelection(location: result.cursor, length: 0)
        formattingRevision += 1
        isComposerFocused = true
        if mentions.contains(mention) == false {
            mentions.append(mention)
        }
    }

    private func submitMessage() {
        guard isSending == false else {
            return
        }
        // The keyboard stays up after a send, as in Messages; the cleared
        // draft reaches the focused editor through `reconcileExternalText`.
        #if canImport(UIKit)
            ComposerTextInputRegistry.commitPendingInput()
        #endif
        typingNotifier?.stop()
        let messageBody = currentText
        if handleGifCommand(messageBody) {
            return
        }
        guard isRunningCommand == false else { return }
        text = messageBody
        mergeTypedMentions(in: messageBody)
        commandSuggestions = []
        // Slash commands go to Core first; with attachments the text stays
        // their caption on the plain send.
        if commandsAreAvailable,
           attachmentDrafts.isEmpty,
           ComposerCommandInput.isCommand(messageBody)
        {
            runCommand(messageBody, confirmed: false)
            return
        }
        onSend(messageBody)
    }

    private func updateOutgoingTyping() {
        let shouldType =
            isComposerFocused
            && currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            && SynaraSharedConstants.boolSetting(SynaraSharedConstants.hideActivityKey) == false
        typingNotifier?.update(isTyping: shouldType)
    }

    private func makeTypingNotifier() -> ComposerTypingNotifier {
        let matrix = environment.matrix
        let roomID = roomID
        return ComposerTypingNotifier(
            send: ComposerTypingNotifier.serialSender { typing in
                await matrix.setOutgoingTyping(roomID: roomID, typing: typing)
            }
        )
    }

    private var currentText: String {
        liveText ?? text
    }

    private var composerTextBinding: Binding<String> {
        Binding(
            get: { currentText },
            set: { setLiveText($0) }
        )
    }

    private func setLiveText(_ value: String) {
        liveText = value
        draftPublishTask?.cancel()
        draftPublishTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard Task.isCancelled == false, text != value else { return }
            text = value
        }
    }

    private func reconcileExternalText(_ value: String) {
        guard value != currentText else { return }
        draftPublishTask?.cancel()
        liveText = value
        // A focused editor keeps its own text; a revision bump makes it take
        // this one (a send clearing the draft, an edit loading its body).
        composerSelection = ComposerTextSelection(location: (value as NSString).length, length: 0)
        formattingRevision += 1
    }

    /// Works from the live editor text, not the debounced draft, so
    /// keystrokes from the last moment before the send finished survive.
    private func finishSentDraft(_ sent: ComposerSentDraft) {
        let remaining = ComposerSentDraft.remainingText(current: currentText, sent: sent.sentText)
        draftPublishTask?.cancel()
        if remaining != currentText {
            liveText = remaining
            composerSelection = ComposerTextSelection(location: (remaining as NSString).length, length: 0)
            formattingRevision += 1
        }
        if text != remaining {
            text = remaining
        }
    }

    private func flushExternalText() {
        draftPublishTask?.cancel()
        let value = currentText
        if text != value {
            text = value
        }
    }
}

/// Who "@" can mention: room members matching what follows it.
private struct ComposerMentionSuggestions: View {
    let members: [RoomMemberSummary]
    let onPick: (RoomMemberSummary) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(members) { member in
                Button {
                    onPick(member)
                } label: {
                    HStack(spacing: SynaraSpacing.medium) {
                        TimelineAvatar(senderID: member.userID, avatarURL: nil, size: SynaraAvatarSize.list)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(member.title)
                                .font(SynaraTypography.emphasis)
                                .foregroundStyle(SynaraColor.primaryText)
                                .lineLimit(1)
                            if member.title != member.userID {
                                Text(member.userID)
                                    .font(SynaraTypography.messageTime)
                                    .foregroundStyle(SynaraColor.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, SynaraSpacing.medium)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(member.title)
                .accessibilityHint(Text("Mentions \(member.userID)"))
                .accessibilityIdentifier("MentionSuggestion-\(member.userID)")
            }
        }
        .padding(.vertical, SynaraSpacing.xSmall)
        .synaraChromeGlass(in: RoundedRectangle(cornerRadius: SynaraRadius.composer, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("MentionSuggestions")
    }
}

private struct ComposerFormattingBar: View {
    let onFormat: (ComposerMarkdownFormat) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Keep every action at a 44-point hit target while the row scrolls
            // horizontally on compact devices.
            HStack(spacing: 2) {
                ForEach(ComposerMarkdownFormat.allCases) { format in
                    Button {
                        onFormat(format)
                    } label: {
                        Group {
                            if let headingLabel = format.headingLabel {
                                Text(headingLabel)
                                    .font(.system(size: 13, weight: .semibold))
                            } else {
                                Image(systemName: format.systemImage)
                                    .font(.system(size: 15, weight: .semibold))
                            }
                        }
                            .frame(width: 34, height: 34)
                            .background(SynaraColor.surface)
                            .foregroundStyle(SynaraColor.primaryText)
                            .clipShape(
                                RoundedRectangle(cornerRadius: SynaraRadius.control, style: .continuous)
                            )
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(SynaraTactileButtonStyle())
                    .contentShape(Rectangle())
                    .accessibilityLabel(format.accessibilityLabel)
                    .accessibilityIdentifier("ComposerFormat-\(format.rawValue)")
                }
            }
            .padding(.horizontal, SynaraSpacing.xSmall)
            .padding(.vertical, SynaraSpacing.xSmall)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: SynaraRadius.composer, style: .continuous)
                .fill(SynaraColor.secondarySurface)
        }
        .synaraDepth(.floating, cornerRadius: SynaraRadius.composer)
        .accessibilityIdentifier("ComposerFormattingBar")
    }
}

private struct AttachmentOptionsSheet: View {
    let onMockMediaUpload: (MediaUploadSource) -> Void
    let onFile: () -> Void
    let onCamera: () -> Void
    @Binding var selectedPhotos: [PhotosPickerItem]
    var maxSelectionCount: Int
    /// Opens GIF search; `nil` when this build or the user's settings do
    /// not offer it.
    var onGif: (() -> Void)?

    private var options: [AttachmentOption] {
        var result = Self.mediaOptions
        if onGif != nil {
            result.append(Self.gifOption)
        }
        return result
    }

    private static let gifOption = AttachmentOption(
        identifier: "GIF",
        title: String(localized: "GIF"),
        systemImage: "play.rectangle",
        kind: .gif
    )

    private static let mediaOptions: [AttachmentOption] = [
        AttachmentOption(
            identifier: "Photo or Video",
            title: String(localized: "Photo or Video"),
            systemImage: "photo",
            kind: .photo
        ),
        AttachmentOption(
            identifier: "File",
            title: String(localized: "File"),
            systemImage: "doc",
            kind: .file
        ),
        AttachmentOption(
            identifier: "Camera",
            title: String(localized: "Camera"),
            systemImage: "camera",
            kind: .camera
        ),
    ]

    private var isUITestEnvironment: Bool {
        SynaraLaunchEnvironment.isUITest
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: SynaraSpacing.small) {
                ForEach(options) { option in
                    attachmentButton(for: option)
                }
            }
            .padding(.horizontal, SynaraSpacing.medium)
            .padding(.top, SynaraSpacing.small)
            .padding(.bottom, SynaraSpacing.medium)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(SynaraColor.surface)
            .navigationTitle("Attach")
            .navigationBarTitleDisplayMode(.inline)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("AttachmentOptionsSheet")
    }

    @ViewBuilder
    private func attachmentButton(for option: AttachmentOption) -> some View {
        switch option.kind {
        case .photo:
            if isUITestEnvironment {
                Button {
                    onMockMediaUpload(.photoLibrary)
                } label: {
                    AttachmentOptionLabel(option: option)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("AttachmentOption-\(option.identifier)")
            } else if maxSelectionCount > 0 {
                PhotosPicker(
                    selection: $selectedPhotos,
                    maxSelectionCount: maxSelectionCount,
                    matching: .any(of: [.images, .videos])
                ) {
                    AttachmentOptionLabel(option: option)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("AttachmentOption-\(option.identifier)")
            } else {
                AttachmentOptionLabel(option: option)
                    .opacity(0.45)
                    .accessibilityIdentifier("AttachmentOption-\(option.identifier)")
            }
        case .file:
            Button {
                if maxSelectionCount == 0 {
                    return
                }
                if isUITestEnvironment {
                    onMockMediaUpload(.file)
                } else {
                    onFile()
                }
            } label: {
                AttachmentOptionLabel(option: option)
            }
            .buttonStyle(.plain)
            .disabled(maxSelectionCount == 0)
            .opacity(maxSelectionCount == 0 ? 0.45 : 1)
            .accessibilityIdentifier("AttachmentOption-\(option.identifier)")
        case .camera:
            Button {
                if maxSelectionCount == 0 {
                    return
                }
                if isUITestEnvironment {
                    onMockMediaUpload(.camera)
                } else {
                    onCamera()
                }
            } label: {
                AttachmentOptionLabel(option: option)
            }
            .buttonStyle(.plain)
            .disabled(maxSelectionCount == 0)
            .opacity(maxSelectionCount == 0 ? 0.45 : 1)
            .accessibilityIdentifier("AttachmentOption-\(option.identifier)")
        case .gif:
            // A GIF is a link message, not an attachment, so the attachment
            // limit does not apply.
            Button {
                onGif?()
            } label: {
                AttachmentOptionLabel(option: option)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Send a GIF"))
            .accessibilityHint(Text("Searches KLIPY for a GIF to send"))
            .accessibilityIdentifier("AttachmentOption-\(option.identifier)")
        }
    }
}

private struct ComposerAttachmentDraftChip: View {
    let draft: ComposerAttachmentDraft
    var isSending = false
    let onRemove: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            preview
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.control, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SynaraRadius.control, style: .continuous)
                        .stroke(SynaraColor.separator.opacity(0.45), lineWidth: 0.5)
                        .allowsHitTesting(false)
                )
                .accessibilityElement()
                .accessibilityLabel(draft.displayName)
                .accessibilityIdentifier("ComposerAttachmentDraft-\(draft.displayName)")

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.body.weight(.semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, Color.black.opacity(0.72))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle().inset(by: -11))
            }
            .buttonStyle(.plain)
            .disabled(isSending)
            .offset(x: 6, y: -6)
            .accessibilityLabel("Remove \(draft.displayName)")
            .accessibilityIdentifier("ComposerAttachmentDraftRemove-\(draft.displayName)")
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var preview: some View {
        #if canImport(UIKit)
            if draft.isImage, let image = UIImage(data: draft.data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        #else
            placeholder
        #endif
    }

    private var placeholder: some View {
        ZStack {
            SynaraColor.secondarySurface
            Image(systemName: draft.previewSystemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(SynaraColor.secondaryText)
        }
    }
}

private struct AttachmentOption: Identifiable {
    enum Kind {
        case photo
        case file
        case camera
        case gif
    }

    /// Stable English name for the accessibility identifier; `title` is localized.
    let identifier: String
    let title: String
    let systemImage: String
    let kind: Kind

    var id: String { identifier }
}

private struct AttachmentOptionLabel: View {
    let option: AttachmentOption

    var body: some View {
        HStack(spacing: SynaraSpacing.medium) {
            icon
                .frame(width: 30, height: 30)
                .foregroundStyle(SynaraColor.secondaryText)

            Text(option.title)
                .font(SynaraTypography.supporting.weight(.semibold))
                .foregroundStyle(SynaraColor.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
                .allowsTightening(true)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .padding(.horizontal, SynaraSpacing.medium)
        .background(SynaraColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(SynaraColor.controlOutline, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    /// SF Symbols has no GIF glyph; the GIF entry shows the word instead.
    @ViewBuilder
    private var icon: some View {
        if option.kind == .gif {
            Text(verbatim: "GIF")
                .font(SynaraTypography.fineMetaBold)
                .accessibilityHidden(true)
        } else {
            Image(systemName: option.systemImage)
                .font(.headline)
        }
    }
}

private struct ComposerToolIcon: View {
    let title: String?
    let systemImage: String?

    init(title: String) {
        self.title = title
        systemImage = nil
    }

    init(systemImage: String) {
        title = nil
        self.systemImage = systemImage
    }

    var body: some View {
        Group {
            if let title {
                Text(title)
                    .font(SynaraTypography.messageBody.weight(.medium))
            } else if let systemImage {
                Image(systemName: systemImage)
                    .font(SynaraTypography.messageBody.weight(.medium))
            }
        }
        .foregroundStyle(SynaraColor.secondaryText)
        .accessibilityHidden(true)
    }
}

private struct ComposerRelationBanner: View {
    let target: ComposerRelationTarget
    let isCancelDisabled: Bool
    let onCancel: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: SynaraSpacing.small) {
            VStack(alignment: .leading, spacing: 2) {
                Label(target.bannerTitle, systemImage: target.kind == .edit ? "pencil" : "arrowshape.turn.up.left")
                    .font(SynaraTypography.supporting.weight(.semibold))
                    .foregroundStyle(SynaraColor.primaryText)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(target.snippet)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .lineLimit(2)
            }
            Spacer(minLength: SynaraSpacing.small)
            Button("Cancel", action: onCancel)
                .disabled(isCancelDisabled)
                .accessibilityLabel(target.kind == .edit ? "Cancel editing" : "Cancel reply")
        }
        .padding(SynaraSpacing.small)
        .synaraCard(fill: SynaraColor.secondarySurface)
        .accessibilityIdentifier(target.kind == .edit ? "ComposerEditBanner" : "ComposerReplyBanner")
    }
}

private struct MediaViewer: View {
    let resource: MediaResource
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appEnvironment) private var environment
    @State private var image: UIImage?
    @State private var previewFileURL: URL?
    @State private var previewTempDirURL: URL?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        NavigationStack {
            Group {
                if let errorMessage {
                    mediaErrorView(message: errorMessage)
                } else if let image {
                    ZoomableMediaImage(image: image, scale: $scale, lastScale: $lastScale)
                } else if let previewFileURL {
                    QuickLookMediaPreview(url: previewFileURL)
                        .ignoresSafeArea(edges: .bottom)
                } else if isLoading {
                    VStack(spacing: SynaraSpacing.medium) {
                        ProgressView()
                        Text("Loading media…")
                            .font(SynaraTypography.supporting)
                            .foregroundStyle(SynaraColor.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    mediaErrorView(message: String(localized: "Media could not be loaded."))
                }
            }
            .navigationTitle(resource.safeDescription)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
                if let previewFileURL {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: previewFileURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share or save file")
                    }
                }
            }
        }
        .task(id: resource.id) {
            await loadMedia()
        }
        .accessibilityIdentifier("MediaViewer")
    }

    @ViewBuilder
    private func mediaErrorView(message: String) -> some View {
        VStack(spacing: SynaraSpacing.large) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle.weight(.semibold))
                .foregroundStyle(SynaraColor.warning)
            Text(message)
                .font(SynaraTypography.supporting)
                .foregroundStyle(SynaraColor.secondaryText)
                .multilineTextAlignment(.center)
            Button("Retry") {
                guard isLoading == false else { return }
                Task { await loadMedia() }
            }
            .buttonStyle(.bordered)
            .disabled(isLoading)
            .frame(minHeight: SynaraHitTarget.minimum)
        }
        .padding(SynaraSpacing.xLarge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static func pruneStalePreviewDirectories() {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory
        guard let entries = try? fm.contentsOfDirectory(
            at: tempRoot,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-600)
        for url in entries where url.lastPathComponent.hasPrefix("synara-media-preview-") {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if modified < cutoff {
                try? fm.removeItem(at: url)
            }
        }
    }

    private func resolvedPreviewFilename() -> String {
        let raw = (resource.filename as NSString).lastPathComponent
        let baseName = raw.isEmpty ? "synara-attachment" : raw
        let existingExt = (baseName as NSString).pathExtension
        if existingExt.isEmpty == false {
            return baseName
        }
        if let mimeType = resource.resolvedMimeType,
           let ext = UTType(mimeType: mimeType)?.preferredFilenameExtension,
           ext.isEmpty == false {
            return "\(baseName).\(ext)"
        }
        return baseName
    }

    @MainActor
    private func loadMedia() async {
        guard isLoading == false else { return }
        image = nil
        if let previousDir = previewTempDirURL {
            try? FileManager.default.removeItem(at: previousDir)
            previewTempDirURL = nil
            previewFileURL = nil
        }
        Self.pruneStalePreviewDirectories()
        errorMessage = nil
        scale = 1
        lastScale = 1

        guard resource.isEncrypted == false else {
            errorMessage = String(localized: "Encrypted media requires recovered keys before it can be opened.")
            return
        }

        guard resource.authenticatedURL != nil else {
            errorMessage = String(localized: "Media is unavailable.")
            return
        }

        isLoading = true
        defer { isLoading = false }

        guard let data = await environment.mediaLoader.loadMediaData(for: resource) else {
            errorMessage = String(localized: "Media could not be loaded.")
            return
        }

        let fileName = resolvedPreviewFilename()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("synara-media-preview-\(UUID().uuidString)", isDirectory: true)
        let tempURL = tempDir.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            try data.write(to: tempURL, options: .atomic)
            previewTempDirURL = tempDir
            previewFileURL = tempURL
        } catch {
            try? FileManager.default.removeItem(at: tempDir)
            // Non-fatal for image display; fallback handled below for non-image files.
        }

        if resource.isImageMedia {
            let loadedImage: UIImage?
            if resource.isAnimatedImageMedia {
                loadedImage = await AnimatedImageDecoder.decode(data, limits: .fullScreen)
            } else {
                loadedImage = UIImage(data: data)
            }
            if let loadedImage {
                image = loadedImage
                return
            }
        }

        if previewFileURL == nil {
            errorMessage = String(localized: "This file could not be opened.")
        }
    }
}

private struct QuickLookMediaPreview: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            uiViewController.reloadData()
        }
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL

        init(url: URL) {
            self.url = url
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            1
        }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            url as NSURL
        }
    }
}

private struct ZoomableMediaImage: View {
    let image: UIImage
    @Binding var scale: CGFloat
    @Binding var lastScale: CGFloat

    @ViewBuilder
    private var zoomedImage: some View {
        if image.isAnimated {
            AnimatedImageView(image: image, contentMode: .scaleAspectFit)
        } else {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
        }
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView([.horizontal, .vertical], showsIndicators: false) {
                zoomedImage
                    .frame(
                        width: geometry.size.width * max(scale, 1),
                        height: geometry.size.height * max(scale, 1)
                    )
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = max(1, lastScale * value)
                            }
                            .onEnded { value in
                                lastScale = max(1, lastScale * value)
                                scale = lastScale
                            }
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The inline thread beneath a root message: the latest replies from the
/// thread's own stream, a way to reveal earlier ones, and entry points to
/// reply or open the full thread.
private struct InlineThreadReplies: View {
    let roomID: String
    let rootEventID: String
    let replyCount: Int
    let onReplyInThread: () -> Void
    let onOpenThread: () -> Void
    @Environment(\.appEnvironment) private var environment
    @State private var replies: [TimelineItem] = []
    @State private var limit = InlineThreadWindow.initialReplies
    @State private var isLoading = true
    @State private var isLoadingEarlier = false
    @State private var reachedStart = false
    @State private var failed = false
    @State private var updatesTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            if isLoading && replies.isEmpty {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Loading replies")
            } else if failed && replies.isEmpty {
                Text("Replies could not be loaded.")
                    .font(SynaraTypography.messageMeta)
                    .foregroundStyle(SynaraColor.secondaryText)
            }

            if hasEarlier {
                Button(action: showEarlier) {
                    Group {
                        if isLoadingEarlier {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Show earlier replies")
                        }
                    }
                    .frame(minWidth: SynaraHitTarget.minimum, minHeight: SynaraHitTarget.minimum, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .font(SynaraTypography.chipLabel)
                .foregroundStyle(SynaraColor.accentText)
                .buttonStyle(.plain)
                .disabled(isLoadingEarlier)
                .accessibilityIdentifier("InlineThreadEarlier-\(rootEventID)")
            }

            ForEach(InlineThreadWindow.visible(replies, limit: limit)) { reply in
                InlineThreadReplyRow(item: reply)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onOpenThread)
            }

            HStack(spacing: SynaraSpacing.medium) {
                Button(action: onReplyInThread) {
                    Label("Reply in thread", systemImage: "arrowshape.turn.up.left")
                        .frame(minHeight: SynaraHitTarget.minimum)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("InlineThreadReply-\(rootEventID)")
                Button(action: onOpenThread) {
                    Label("Open thread", systemImage: "arrow.up.left.and.arrow.down.right")
                        .frame(minHeight: SynaraHitTarget.minimum)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("InlineThreadOpen-\(rootEventID)")
            }
            .font(SynaraTypography.chipLabel)
            .foregroundStyle(SynaraColor.accentText)
            .buttonStyle(.plain)
        }
        .padding(.leading, SynaraSpacing.medium)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(SynaraColor.accent.opacity(0.35))
                .frame(width: 2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("InlineThread-\(rootEventID)")
        .task(id: roomID + rootEventID) {
            await load()
            startUpdates()
        }
        .onDisappear {
            updatesTask?.cancel()
            updatesTask = nil
            environment.timeline.closeThreadTimeline(roomID: roomID, rootEventID: rootEventID)
        }
    }

    private var hasEarlier: Bool {
        replies.count > limit || (reachedStart == false && replies.count < replyCount)
    }

    private func load() async {
        let outcome = await environment.timeline.loadThreadTimeline(roomID: roomID, rootEventID: rootEventID)
        apply(outcome)
        isLoading = false
    }

    private func startUpdates() {
        updatesTask?.cancel()
        updatesTask = Task {
            for await outcome in environment.timeline.threadTimelineUpdates(
                roomID: roomID,
                rootEventID: rootEventID
            ) {
                guard Task.isCancelled == false else { return }
                await MainActor.run { apply(outcome) }
            }
        }
    }

    @MainActor
    private func apply(_ outcome: TimelineLoadOutcome) {
        switch outcome {
        case let .loaded(items):
            replies = InlineThreadWindow.replies(in: items, rootEventID: rootEventID)
            reachedStart = reachedStart || items.contains { $0.eventID == rootEventID }
            failed = false
        case .empty:
            break
        case .failed:
            failed = true
        }
    }

    private func showEarlier() {
        if replies.count > limit {
            limit += InlineThreadWindow.revealStep
            return
        }
        isLoadingEarlier = true
        Task {
            let outcome = await environment.timeline.loadOlderThreadTimeline(
                roomID: roomID,
                rootEventID: rootEventID
            )
            await MainActor.run {
                if case .empty = outcome {
                    reachedStart = true
                }
                apply(outcome)
                limit += InlineThreadWindow.revealStep
                isLoadingEarlier = false
            }
        }
    }
}

private struct InlineThreadReplyRow: View {
    let item: TimelineItem

    var body: some View {
        HStack(alignment: .top, spacing: SynaraSpacing.small) {
            TimelineAvatar(senderID: item.senderID, avatarURL: item.senderAvatarURL, size: SynaraAvatarSize.dense)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.small) {
                    Text(item.senderDisplayName)
                        .font(SynaraTypography.emphasis)
                        .foregroundStyle(SynaraColor.headingText)
                        .lineLimit(1)
                    Text(item.timestamp.timelineTime)
                        .font(SynaraTypography.messageMeta)
                        .foregroundStyle(SynaraColor.secondaryText)
                }
                Text(item.threadTitle)
                    .font(SynaraTypography.body)
                    .foregroundStyle(SynaraColor.primaryText)
                    .lineLimit(4)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("InlineThreadItem-\(item.eventID)")
    }
}

private extension Date {
    var timelineTime: String {
        SynaraTimeFormatting.clockTime(self)
    }
}

private extension TimelineItem {
    var threadTitle: String {
        switch kind {
        case let .text(body):
            return body
        case let .formattedText(body, _):
            return body
        case let .mediaPlaceholder(resource):
            return resource.safeDescription
        case let .agentCard(card):
            return card.title
        case .redacted:
            return String(localized: "Deleted message")
        case .encryptedPlaceholder:
            return String(localized: "Encrypted message")
        case let .systemNotice(text):
            return text
        case .unknown:
            return TimelineUnavailableMessageCopy.text
        }
    }
}

#if canImport(UIKit)
/// Attaches a native UIKit press-and-hold `UIMenu` across a timeline message
/// body without lifting a message preview card. One `UIContextMenuInteraction`
/// is shared per enclosing cell/scroll host so long-press works over text,
/// links, formatted blocks, and horizontal tables without stealing taps or
/// scrolling.
private struct TimelineMessageLongPressMenuModifier: ViewModifier {
    let buildMenu: () -> UIMenu?

    func body(content: Content) -> some View {
        content.background {
            TimelineMessageContextMenuBridge(buildMenu: buildMenu)
        }
    }
}

private struct TimelineMessageContextMenuBridge: UIViewRepresentable {
    let buildMenu: () -> UIMenu?

    func makeUIView(context _: Context) -> TimelineMessageContextMenuBridgeView {
        let view = TimelineMessageContextMenuBridgeView()
        view.buildMenu = buildMenu
        return view
    }

    func updateUIView(_ uiView: TimelineMessageContextMenuBridgeView, context _: Context) {
        uiView.buildMenu = buildMenu
        uiView.reattachIfNeeded()
    }

    static func dismantleUIView(_ uiView: TimelineMessageContextMenuBridgeView, coordinator _: ()) {
        uiView.detachFromHost()
    }
}

private final class TimelineMessageContextMenuBridgeView: UIView {
    var buildMenu: () -> UIMenu? = { nil }
    let anchorView: UIView = {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }()

    private weak var attachedHostView: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        addSubview(anchorView)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            reattachIfNeeded()
        } else {
            detachFromHost()
        }
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        if superview != nil, window != nil {
            reattachIfNeeded()
        } else if superview == nil {
            detachFromHost()
        }
    }

    func reattachIfNeeded() {
        guard window != nil, let resolvedHost = resolveMenuHostView() else {
            detachFromHost()
            return
        }
        if attachedHostView === resolvedHost {
            return
        }
        detachFromHost()
        TimelineMessageContextMenuHostCoordinator.register(self, on: resolvedHost)
        attachedHostView = resolvedHost
    }

    func detachFromHost() {
        if let host = attachedHostView {
            TimelineMessageContextMenuHostCoordinator.unregister(self, from: host)
            attachedHostView = nil
        }
    }

    private func resolveMenuHostView() -> UIView? {
        var cursor = superview
        var fallbackScrollView: UIView?
        while let view = cursor {
            if let cell = view as? UITableViewCell {
                return cell.contentView
            }
            if fallbackScrollView == nil, view is UIScrollView {
                fallbackScrollView = view
            }
            cursor = view.superview
        }
        return fallbackScrollView ?? superview
    }
}

@MainActor
private final class TimelineMessageContextMenuHostCoordinator: NSObject, UIContextMenuInteractionDelegate {
    private static let coordinators = NSMapTable<UIView, TimelineMessageContextMenuHostCoordinator>.weakToStrongObjects()

    private weak var hostView: UIView?
    private lazy var interaction = UIContextMenuInteraction(delegate: self)
    private let targets = NSHashTable<TimelineMessageContextMenuBridgeView>.weakObjects()
    private weak var activeAnchorView: UIView?

    private init(hostView: UIView) {
        self.hostView = hostView
        super.init()
        hostView.addInteraction(interaction)
    }

    static func register(_ target: TimelineMessageContextMenuBridgeView, on hostView: UIView) {
        let coordinator: TimelineMessageContextMenuHostCoordinator
        if let existing = coordinators.object(forKey: hostView) {
            coordinator = existing
        } else {
            coordinator = TimelineMessageContextMenuHostCoordinator(hostView: hostView)
            coordinators.setObject(coordinator, forKey: hostView)
        }
        coordinator.targets.add(target)
    }

    static func unregister(_ target: TimelineMessageContextMenuBridgeView, from hostView: UIView) {
        guard let coordinator = coordinators.object(forKey: hostView) else {
            return
        }
        coordinator.targets.remove(target)
        if coordinator.targets.allObjects.isEmpty {
            hostView.removeInteraction(coordinator.interaction)
            coordinators.removeObject(forKey: hostView)
        }
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let hostView = interaction.view else {
            return nil
        }
        for target in targets.allObjects {
            guard target.window != nil,
                  target.isHidden == false,
                  target.alpha > 0.01,
                  target.bounds.isEmpty == false
            else {
                continue
            }
            let localPoint = target.convert(location, from: hostView)
            guard target.bounds.contains(localPoint) else {
                continue
            }
            guard let menu = target.buildMenu() else {
                continue
            }
            let clampedX = min(max(localPoint.x, 1), max(1, target.bounds.width - 1))
            let clampedY = min(max(localPoint.y, 1), max(1, target.bounds.height - 1))
            target.anchorView.center = CGPoint(x: clampedX, y: clampedY)
            activeAnchorView = target.anchorView
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                menu
            }
        }
        return nil
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        makeInvisiblePreview()
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        makeInvisiblePreview()
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        activeAnchorView = nil
    }

    private func makeInvisiblePreview() -> UITargetedPreview? {
        guard let anchor = activeAnchorView, anchor.window != nil else {
            return nil
        }
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.shadowPath = UIBezierPath()
        parameters.visiblePath = UIBezierPath(rect: anchor.bounds)
        return UITargetedPreview(view: anchor, parameters: parameters)
    }
}
#else
private struct TimelineMessageLongPressMenuModifier: ViewModifier {
    let buildMenu: () -> Void

    func body(content: Content) -> some View {
        content
    }
}
#endif

struct RoomTimelineView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            RoomTimelineView(roomID: "!project:matrix.org", roomTitle: "Project")
        }
        .environment(\.appEnvironment, AppEnvironment.mock())
    }
}
