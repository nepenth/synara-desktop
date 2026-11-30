import SwiftUI
#if canImport(UIKit)
    import UIKit

    enum StableScrollAnchoringFeatureFlag {
        static let environmentKey = "SYNARA_STABLE_SCROLL_ANCHORING"
        static let userDefaultsKey = "stableScrollAnchoring"

        /// Resolved once per launch: it is read on every timeline body pass,
        /// and the render path must not switch under an open room.
        static let isEnabled: Bool = resolve(
            environmentValue: ProcessInfo.processInfo.environment[environmentKey],
            persistedValue: UserDefaults.standard.object(forKey: userDefaultsKey) as? Bool
        )

        static func resolve(environmentValue: String?, persistedValue: Bool?) -> Bool {
            if let environmentValue {
                switch environmentValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "0", "false", "no", "off":
                    return false
                case "1", "true", "yes", "on":
                    return true
                default:
                    break
                }
            }
            return persistedValue ?? true
        }
    }

    enum StableTimelineViewportPolicy {
        enum AnimatedCommandSettlement {
            case noOp
            case animationEnded
            case userInterrupted
            case timeout
        }

        enum PaginationRequest: Equatable {
            /// The user scrolled within the threshold of the oldest row.
            case nearOldest
            /// The rows do not fill the viewport plus the threshold, so no
            /// scroll can reach the threshold: page without waiting for one.
            case fillShortContent
        }

        static let maximumMissingTargetAttempts = 3
        static let maximumReadMarkerSettlementAttempts = 6
        /// Pages requested to fill short content, per generation and per drag.
        static let maximumShortContentPaginationRequests = 4

        static func shouldDeferSnapshot(isDragging: Bool, isDecelerating: Bool) -> Bool {
            isDragging || isDecelerating
        }

        static func shouldFollowNewest(isLive: Bool, wasConfirmedPinned: Bool) -> Bool {
            isLive && wasConfirmedPinned
        }

        static func shouldRestoreAnchor(isDragging: Bool, isDecelerating: Bool, hasAnchor: Bool) -> Bool {
            hasAnchor && shouldDeferSnapshot(isDragging: isDragging, isDecelerating: isDecelerating) == false
        }

        static func restoredContentOffset(
            currentContentOffset: CGFloat,
            previousAnchorMinY: CGFloat,
            updatedAnchorMinY: CGFloat
        ) -> CGFloat {
            currentContentOffset - (updatedAnchorMinY - previousAnchorMinY)
        }

        static func shouldRequestPagination(
            contentOffset: CGFloat,
            contentHeight: CGFloat,
            viewportHeight: CGFloat,
            thresholdScreens: CGFloat = 1.5,
            hasUserInteracted: Bool,
            isPaginating: Bool,
            requestInFlight: Bool,
            shortContentRequestCount: Int = 0
        ) -> Bool {
            paginationRequest(
                contentOffset: contentOffset,
                contentHeight: contentHeight,
                viewportHeight: viewportHeight,
                thresholdScreens: thresholdScreens,
                hasUserInteracted: hasUserInteracted,
                isPaginating: isPaginating,
                requestInFlight: requestInFlight,
                shortContentRequestCount: shortContentRequestCount
            ) != nil
        }

        static func paginationRequest(
            contentOffset: CGFloat,
            contentHeight: CGFloat,
            viewportHeight: CGFloat,
            thresholdScreens: CGFloat = 1.5,
            hasUserInteracted: Bool,
            isPaginating: Bool,
            requestInFlight: Bool,
            shortContentRequestCount: Int
        ) -> PaginationRequest? {
            guard isPaginating == false,
                  requestInFlight == false,
                  viewportHeight > 0
            else {
                return nil
            }
            let threshold = max(viewportHeight, viewportHeight * thresholdScreens)
            if contentHeight <= viewportHeight + threshold {
                // Bounded: a window of hidden events can take several pages
                // to produce rows, and Core may keep reporting more history.
                return shortContentRequestCount < maximumShortContentPaginationRequests
                    ? .fillShortContent
                    : nil
            }
            guard hasUserInteracted else {
                return nil
            }
            return contentOffset + viewportHeight >= contentHeight - threshold ? .nearOldest : nil
        }

        /// A read marker is placed when the first unread row reaches the top,
        /// or when it is on screen and the newer rows are too short to scroll
        /// it there: the inverted table is clamped at its newest edge.
        static func readMarkerPlaced(
            isTargetAtVisualTop: Bool,
            isTargetVisible: Bool,
            isClampedAtNewestEdge: Bool
        ) -> Bool {
            isTargetAtVisualTop || (isTargetVisible && isClampedAtNewestEdge)
        }

        static func boundedVisibleCellUpperBound(
            viewportHeight: CGFloat,
            minimumEstimatedRowHeight: CGFloat,
            reuseOverscan: Int = 8
        ) -> Int {
            guard viewportHeight > 0, minimumEstimatedRowHeight > 0 else {
                return reuseOverscan
            }
            return Int(ceil(viewportHeight / minimumEstimatedRowHeight)) + reuseOverscan
        }

        static func shouldScheduleCommandRetry(
            firedRetryCount: Int,
            hasScheduledRetry: Bool,
            maximumAttempts: Int = maximumMissingTargetAttempts
        ) -> Bool {
            hasScheduledRetry == false && firedRetryCount < maximumAttempts
        }

        static func nextFiredCommandRetryCount(_ firedRetryCount: Int) -> Int {
            firedRetryCount + 1
        }

        static func shouldReplaceScheduledCommandRetry(
            scheduledCommandID: UInt64?,
            currentCommandID: UInt64
        ) -> Bool {
            scheduledCommandID.map { $0 != currentCommandID } ?? false
        }

        static func shouldAbandonPendingNonAnimatedCommandRetry(
            hasScheduledRetry: Bool,
            scheduledCommandID: UInt64?,
            currentCommandID: UInt64?,
            currentCommandIsAnimated: Bool
        ) -> Bool {
            guard hasScheduledRetry,
                  currentCommandIsAnimated == false,
                  let currentCommandID
            else {
                return false
            }
            return scheduledCommandID == currentCommandID
        }

        static func commandRetryMayExecute(retryID: UUID, installedRetryID: UUID?) -> Bool {
            retryID == installedRetryID
        }

        static func animatedCommandSucceeded(
            settlement _: AnimatedCommandSettlement,
            targetsLatest: Bool,
            isTargetVisible: Bool,
            isConfirmedPinned: Bool
        ) -> Bool {
            commandSucceeded(
                targetsLatest: targetsLatest,
                isTargetVisible: isTargetVisible,
                isConfirmedPinned: isConfirmedPinned
            )
        }

        static func commandSucceeded(
            targetsLatest: Bool,
            isTargetVisible: Bool,
            isConfirmedPinned: Bool
        ) -> Bool {
            targetsLatest ? isConfirmedPinned : isTargetVisible
        }

        /// Keeps the first row for each identifier. The diffable snapshot and
        /// the row lookup both trap on a duplicate identifier, so a duplicate
        /// from upstream (two queued uploads once shared an empty event id)
        /// must cost one hidden row, not the app.
        static func uniqueRows<Row: Identifiable>(_ rows: [Row]) -> (rows: [Row], duplicateCount: Int) {
            var seen = Set<Row.ID>()
            seen.reserveCapacity(rows.count)
            let unique = rows.filter { seen.insert($0.id).inserted }
            return (unique, rows.count - unique.count)
        }

        static func changedIdentifiers<ID: Hashable, Value: Equatable>(
            currentIDs: Set<ID>,
            currentValues: [ID: Value],
            incomingValues: [(id: ID, value: Value)]
        ) -> [ID] {
            incomingValues.compactMap { incoming in
                guard currentIDs.contains(incoming.id),
                      currentValues[incoming.id] != incoming.value
                else {
                    return nil
                }
                return incoming.id
            }
        }
    }

    enum TimelineTimestampRevealGesturePolicy {
        enum Intent: Equatable {
            case pending
            /// Leftward: shows a grouped row's timestamp.
            case reveal
            /// Rightward: swipe to reply.
            case reply
            case reject
        }

        static let activationDistance: CGFloat = 12
        static let directionDominance: CGFloat = 1.15

        /// Swipe-to-reply geometry: the row follows the finger up to
        /// `replyMaxTranslation`; passing `replyArmDistance` arms the reply.
        static let replyArmDistance: CGFloat = 40
        static let replyMaxTranslation: CGFloat = 56
        /// A drag that starts this close to the leading edge is the
        /// navigation swipe back, never a reply.
        static let replyLeadingEdgeExclusion: CGFloat = 28

        static func allowsReply(originX: CGFloat, exclusion: CGFloat = replyLeadingEdgeExclusion) -> Bool {
            originX >= exclusion
        }

        static func intent(
            translation: CGPoint,
            hasLockedHorizontalIntent: Bool = false,
            lockedIntent: Intent? = nil,
            activationDistance: CGFloat = activationDistance,
            directionDominance: CGFloat = directionDominance
        ) -> Intent {
            if hasLockedHorizontalIntent {
                return lockedIntent ?? .reveal
            }
            let horizontalDistance = abs(translation.x)
            let verticalDistance = abs(translation.y)
            guard max(horizontalDistance, verticalDistance) >= activationDistance else {
                return .pending
            }
            guard horizontalDistance > verticalDistance * directionDominance else {
                return .reject
            }
            return translation.x < 0 ? .reveal : .reply
        }

        /// How far the row moves for a rightward drag: the finger's distance,
        /// eased past the arm point and capped. Reduce Motion keeps the row
        /// still and shows the glyph alone.
        static func replyTranslation(for translationX: CGFloat, reduceMotion: Bool) -> CGFloat {
            guard reduceMotion == false, translationX > 0 else { return 0 }
            if translationX <= replyArmDistance {
                return translationX
            }
            let overshoot = translationX - replyArmDistance
            return min(replyMaxTranslation, replyArmDistance + overshoot * 0.35)
        }

        /// 0...1 progress toward the arm point, for the glyph's fade and scale.
        static func replyProgress(for translationX: CGFloat) -> CGFloat {
            min(1, max(0, translationX / replyArmDistance))
        }

        static func isReplyArmed(translationX: CGFloat) -> Bool {
            translationX >= replyArmDistance
        }

        static func ownsSingleTouch(activeTouchCount: Int, isTrackedTouch: Bool) -> Bool {
            activeTouchCount == 1 && isTrackedTouch
        }

        static func cancellationState(
            from state: UIGestureRecognizer.State
        ) -> UIGestureRecognizer.State? {
            switch state {
            case .possible:
                return .failed
            case .began, .changed:
                return .cancelled
            case .ended, .cancelled, .failed:
                return nil
            @unknown default:
                return nil
            }
        }

        static func sessionMatchesAppliedSnapshot(
            sessionRevision: UInt64,
            appliedRevision: UInt64?
        ) -> Bool {
            appliedRevision == sessionRevision
        }
    }

    /// A narrow gesture recognizer for the secondary timestamp affordance.
    ///
    /// Unlike SwiftUI's broad `DragGesture`, this recognizer remains possible until
    /// direction is known and fails as soon as the movement is vertical or rightward.
    /// The enclosing table's pan recognizer therefore retains ownership of ordinary
    /// timeline scrolling.
    private final class TimelineTimestampRevealGestureRecognizer: UIGestureRecognizer {
        private var initialLocation: CGPoint?
        private weak var trackedTouch: UITouch?
        /// The direction this recognition locked to at `.began`.
        private(set) var recognizedIntent: TimelineTimestampRevealGesturePolicy.Intent?
        var onRecognitionAborted: (() -> Void)?
        var onReset: (() -> Void)?

        var isTrackingTouch: Bool {
            trackedTouch != nil
        }

        var translation: CGPoint {
            guard let initialLocation, let view else { return .zero }
            let currentLocation = location(in: view)
            return CGPoint(
                x: currentLocation.x - initialLocation.x,
                y: currentLocation.y - initialLocation.y
            )
        }

        func initialLocation(in targetView: UIView) -> CGPoint? {
            guard let initialLocation, let view else { return nil }
            return view.convert(initialLocation, to: targetView)
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            let activeTouchCount = event.allTouches?.reduce(into: 0) { count, touch in
                if touch.phase == .began || touch.phase == .moved || touch.phase == .stationary {
                    count += 1
                }
            } ?? touches.count
            guard trackedTouch == nil,
                  touches.count == 1,
                  activeTouchCount == 1,
                  let touch = touches.first,
                  let view
            else {
                cancelRecognition()
                return
            }
            trackedTouch = touch
            initialLocation = touch.location(in: view)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            let activeTouchCount = event.allTouches?.reduce(into: 0) { count, touch in
                if touch.phase == .began || touch.phase == .moved || touch.phase == .stationary {
                    count += 1
                }
            } ?? touches.count
            let movedTouch = touches.count == 1 ? touches.first : nil
            guard TimelineTimestampRevealGesturePolicy.ownsSingleTouch(
                activeTouchCount: activeTouchCount,
                isTrackedTouch: movedTouch === trackedTouch
            ) else {
                cancelRecognition()
                return
            }
            let intent = TimelineTimestampRevealGesturePolicy.intent(
                translation: translation,
                hasLockedHorizontalIntent: state == .began || state == .changed,
                lockedIntent: recognizedIntent
            )
            switch intent {
            case .pending:
                break
            case .reveal, .reply:
                if state == .possible {
                    recognizedIntent = intent
                    state = .began
                } else {
                    state = .changed
                }
            case .reject:
                cancelRecognition()
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            guard touches.count == 1, touches.first === trackedTouch else {
                cancelRecognition()
                return
            }
            switch state {
            case .began, .changed:
                state = .ended
            default:
                cancelRecognition()
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            cancelRecognition()
        }

        func cancelRecognition() {
            guard let cancellationState = TimelineTimestampRevealGesturePolicy.cancellationState(from: state) else {
                return
            }
            state = cancellationState
            onRecognitionAborted?()
        }

        override func reset() {
            super.reset()
            initialLocation = nil
            trackedTouch = nil
            recognizedIntent = nil
            onReset?()
        }
    }

    /// Serializes diffable-data-source mutations while retaining only the
    /// newest requested state. UIKit rejects reentrant snapshot application,
    /// which can otherwise occur when a cell's synchronous layout spins the
    /// main run loop before the current apply has completed.
    struct StableTimelineSnapshotApplyGate<Value> {
        struct Request {
            let value: Value
            let resetPosition: Bool
        }

        private(set) var isApplying = false
        private var pending: Request?

        mutating func schedule(value: Value, resetPosition: Bool) -> Request? {
            let request = Request(value: value, resetPosition: resetPosition)
            guard isApplying else {
                isApplying = true
                return request
            }

            pending = .init(
                value: value,
                resetPosition: resetPosition || (pending?.resetPosition ?? false)
            )
            return nil
        }

        mutating func complete() -> Request? {
            precondition(isApplying, "A timeline snapshot cannot complete without an active apply")
            isApplying = false
            defer { pending = nil }
            return pending
        }

        mutating func discardPending() {
            pending = nil
        }
    }

    enum StableTimelineViewportItemID: Hashable {
        case event(String)
        /// Keyed by the day, so paging in more of the same day moves the
        /// header instead of replacing it.
        case dayHeader(String)
        case unreadDivider(String)
        case cryptoBanner
        case pagination
        /// The "beginning of the conversation" block above the oldest row.
        case roomStart
    }

    struct StableTimelineViewportEventRow: Equatable {
        let item: TimelineItem
        let isGroupedWithPrevious: Bool
        let isTimestampRevealed: Bool
        let animateSend: Bool
        let replyPreview: TimelineReplyPreview?
        let replyCount: Int
        let availability: EventActionAvailability
        /// Part of the row value so expanding or collapsing an inline thread
        /// reconfigures the cell; cells only redraw when their row changes.
        var isInlineThreadMode: Bool = false
        var isThreadExpanded: Bool = false
        /// The clock time, formatted once by the row builder. Part of the row
        /// value so a 24-hour clock change reconfigures the cell.
        var timeText: String = ""
        /// Display names of this row's reaction senders; part of the row so
        /// a sender's rename reconfigures the cell.
        var reactorNames: [String: String] = [:]
        /// Display names of the users this row's message mentions; part of
        /// the row so a rename reconfigures the cell.
        var mentionNames: [String: String] = [:]
        /// The thread chip's people and recency, from the loaded window.
        var threadParticipants: [TimelineThreadParticipant] = []
        var lastReplyAt: Date? = nil
        /// This account's latest loaded reply to this row's question card;
        /// part of the row so the card settles when the reply arrives.
        var ownQuestionReply: String? = nil
    }

    struct StableTimelineViewportRow: Equatable, Identifiable {
        enum Content: Equatable {
            case event(StableTimelineViewportEventRow)
            case dayHeader(Date)
            case unreadDivider
            case cryptoBanner(RoomCryptoStatus)
            case pagination
            case roomStart(TimelineRoomStartInfo)
        }

        let id: StableTimelineViewportItemID
        let content: Content

        var eventID: String? {
            guard case let .event(eventRow) = content else {
                return nil
            }
            return eventRow.item.eventID
        }

        var serverEventID: String? {
            guard case let .event(eventRow) = content else {
                return nil
            }
            return eventRow.item.serverEventID
        }
    }

    struct StableTimelineViewportCommand: Equatable {
        enum Kind: Equatable {
            case latest(animated: Bool)
            case readMarker(eventID: String)
            case focused(eventID: String, animated: Bool)

            var isAnimated: Bool {
                switch self {
                case let .latest(animated), let .focused(_, animated):
                    return animated
                case .readMarker:
                    return false
                }
            }
        }

        let id: UInt64
        let routeID: String
        let sessionGeneration: UInt64
        let kind: Kind
    }

    struct StableTimelineViewport: UIViewControllerRepresentable {
        typealias UIViewControllerType = StableTimelineViewController

        let routeID: String
        let sessionGeneration: UInt64
        let rows: [StableTimelineViewportRow]
        let command: StableTimelineViewportCommand?
        let isLive: Bool
        let isPaginating: Bool
        let backgroundColor: UIColor
        let rowContent: (StableTimelineViewportRow) -> AnyView
        let onBottomPinnedChanged: (String, UInt64, Bool, String?) -> Void
        let onUserInteractionChanged: (String, UInt64, Bool) -> Void
        /// Route, generation, anchor event, and whether the request only fills
        /// short content (no user scroll asked for it).
        let onPaginationThresholdReached: (String, UInt64, String?, Bool) -> Bool
        let onTimestampRevealRequested: (String, UInt64, String) -> Void
        let onCommandCompleted: (String, UInt64, StableTimelineViewportCommand, Bool, String?) -> Void
        var lastReadMarkerEventID: String?
        var paginationCompletions: UInt64 = 0
        /// Whether the last-read row or the unread divider is on screen.
        var onLastReadMarkerVisibilityChanged: (String, UInt64, Bool) -> Void = { _, _, _ in }
        /// A rightward swipe on a message row released past its arm point:
        /// route, generation, event id.
        var onReplyRequested: (String, UInt64, String) -> Void = { _, _, _ in }

        func makeCoordinator() -> Coordinator {
            Coordinator(parent: self)
        }

        func makeUIViewController(context: Context) -> StableTimelineViewController {
            StableTimelineViewController(coordinator: context.coordinator)
        }

        func updateUIViewController(_ uiViewController: StableTimelineViewController, context: Context) {
            context.coordinator.update(parent: self)
            // Rows are hosted by UIKit cells: carry a scoped color scheme
            // (agent rooms are dark) into their trait collection.
            let style: UIUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
            if uiViewController.overrideUserInterfaceStyle != style {
                uiViewController.overrideUserInterfaceStyle = style
            }
            uiViewController.update(
                configuration: .init(
                    routeID: routeID,
                    sessionGeneration: sessionGeneration,
                    rows: rows,
                    command: command,
                    isLive: isLive,
                    isPaginating: isPaginating,
                    backgroundColor: backgroundColor,
                    lastReadMarkerEventID: lastReadMarkerEventID,
                    paginationCompletions: paginationCompletions
                )
            )
        }

        final class Coordinator {
            private(set) var parent: StableTimelineViewport

            init(parent: StableTimelineViewport) {
                self.parent = parent
            }

            func update(parent: StableTimelineViewport) {
                self.parent = parent
            }

            func content(for row: StableTimelineViewportRow) -> AnyView {
                parent.rowContent(row)
            }

            func bottomPinnedChanged(routeID: String, generation: UInt64, isPinned: Bool, newestEventID: String?) {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onBottomPinnedChanged(routeID, generation, isPinned, newestEventID)
                }
            }

            func userInteractionChanged(routeID: String, generation: UInt64, isInteracting: Bool) {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onUserInteractionChanged(routeID, generation, isInteracting)
                }
            }

            func paginationThresholdReached(
                routeID: String,
                generation: UInt64,
                anchorEventID: String?,
                fillsShortContent: Bool
            ) -> Bool {
                parent.onPaginationThresholdReached(routeID, generation, anchorEventID, fillsShortContent)
            }

            func lastReadMarkerVisibilityChanged(routeID: String, generation: UInt64, isVisible: Bool) {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onLastReadMarkerVisibilityChanged(routeID, generation, isVisible)
                }
            }

            func timestampRevealRequested(routeID: String, generation: UInt64, eventID: String) {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onTimestampRevealRequested(routeID, generation, eventID)
                }
            }

            func replyRequested(routeID: String, generation: UInt64, eventID: String) {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onReplyRequested(routeID, generation, eventID)
                }
            }

            func commandCompleted(
                routeID: String,
                generation: UInt64,
                command: StableTimelineViewportCommand,
                success: Bool,
                targetEventID: String?
            ) {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onCommandCompleted(routeID, generation, command, success, targetEventID)
                }
            }
        }
    }

    /// The flipped timeline table, read by VoiceOver in chronological order.
    ///
    /// Row 0 is the newest message drawn at the bottom, so UIKit's own
    /// index-path order would read newest to oldest, bottom to top. This
    /// table lists its on-screen cells top to bottom (oldest first) instead.
    /// Because only on-screen cells are listed, a focused cell at either edge
    /// is scrolled toward the middle so the next one comes on screen.
    final class StableTimelineTableView: UITableView {
        private var focusObserver: NSObjectProtocol?

        override init(frame: CGRect, style: UITableView.Style) {
            super.init(frame: frame, style: style)
            focusObserver = NotificationCenter.default.addObserver(
                forName: UIAccessibility.elementFocusedNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                self?.accessibilityFocusChanged(notification)
            }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) is unavailable")
        }

        deinit {
            if let focusObserver {
                NotificationCenter.default.removeObserver(focusObserver)
            }
        }

        override var accessibilityElements: [Any]? {
            get { chronologicalCells }
            set {}
        }

        override func accessibilityElementCount() -> Int {
            chronologicalCells.count
        }

        override func accessibilityElement(at index: Int) -> Any? {
            let cells = chronologicalCells
            return cells.indices.contains(index) ? cells[index] : nil
        }

        override func index(ofAccessibilityElement element: Any) -> Int {
            guard let cell = element as? UITableViewCell else {
                return NSNotFound
            }
            return chronologicalCells.firstIndex(of: cell) ?? NSNotFound
        }

        /// On-screen cells, top to bottom.
        var chronologicalCells: [UITableViewCell] {
            StableTimelineAccessibilityOrder.topToBottom(
                visibleCells.map { ($0, $0.convert($0.bounds, to: nil).minY) }
            )
        }

        private func accessibilityFocusChanged(_ notification: Notification) {
            guard UIAccessibility.isVoiceOverRunning,
                  let element = notification.userInfo?[UIAccessibility.focusedElementUserInfoKey],
                  let cell = Self.containingCell(of: element),
                  cell.superview != nil,
                  cell.isDescendant(of: self),
                  let indexPath = indexPath(for: cell)
            else {
                return
            }
            let cells = chronologicalCells
            guard cell === cells.first || cell === cells.last else {
                return
            }
            scrollToRow(at: indexPath, at: .middle, animated: false)
        }

        private static let containerSelector = NSSelectorFromString("accessibilityContainer")

        private static func containingCell(of element: Any) -> UITableViewCell? {
            var current: Any? = element
            while let candidate = current {
                if let cell = candidate as? UITableViewCell {
                    return cell
                }
                if let view = candidate as? UIView {
                    current = view.superview
                } else if let element = candidate as? UIAccessibilityElement {
                    current = element.accessibilityContainer
                } else if let object = candidate as? NSObject,
                          object.responds(to: containerSelector)
                {
                    // SwiftUI's accessibility nodes are not UIAccessibilityElements.
                    current = object.perform(containerSelector)?.takeUnretainedValue()
                } else {
                    current = nil
                }
            }
            return nil
        }
    }

    enum StableTimelineAccessibilityOrder {
        /// Elements sorted by their on-screen top edge (window coordinates,
        /// so the table's flip is already applied).
        static func topToBottom<Element>(_ elements: [(Element, CGFloat)]) -> [Element] {
            elements.sorted { $0.1 < $1.1 }.map(\.0)
        }
    }

    final class StableTimelineViewController: UIViewController, UITableViewDelegate, UIGestureRecognizerDelegate {
        struct Configuration {
            let routeID: String
            let sessionGeneration: UInt64
            let rows: [StableTimelineViewportRow]
            let command: StableTimelineViewportCommand?
            let isLive: Bool
            let isPaginating: Bool
            let backgroundColor: UIColor
            /// The last-read event a "Jump to Last Read" action points at.
            var lastReadMarkerEventID: String?
            /// Counts finished older-history requests. A fast page can finish
            /// before SwiftUI publishes `isPaginating`, so this, not that flag,
            /// releases the in-flight request.
            var paginationCompletions: UInt64 = 0

            func withRows(_ rows: [StableTimelineViewportRow]) -> Configuration {
                Configuration(
                    routeID: routeID,
                    sessionGeneration: sessionGeneration,
                    rows: rows,
                    command: command,
                    isLive: isLive,
                    isPaginating: isPaginating,
                    backgroundColor: backgroundColor,
                    lastReadMarkerEventID: lastReadMarkerEventID,
                    paginationCompletions: paginationCompletions
                )
            }
        }

        private enum Section {
            case main
        }

        private struct LayoutAnchor {
            let id: StableTimelineViewportItemID
            let frame: CGRect
        }

        private struct PendingAnimatedCommand {
            let command: StableTimelineViewportCommand
            let targetID: StableTimelineViewportItemID
            let targetEventID: String?
            let timeout: DispatchWorkItem
        }

        private struct TimestampRevealGestureSession {
            let routeID: String
            let generation: UInt64
            let snapshotRevision: UInt64
            let itemID: StableTimelineViewportItemID
            let eventID: String
            let intent: TimelineTimestampRevealGesturePolicy.Intent
            /// Swipe-to-reply passed its arm point (haptic played once).
            var isReplyArmed = false
        }

        private final class Cell: UITableViewCell {
            var stableID: StableTimelineViewportItemID?
            /// The swipe-to-reply glyph, revealed at the leading edge while
            /// the hosted content follows a rightward drag.
            private var replyGlyphView: UIImageView?
            private var replyTranslation: CGFloat = 0

            override func prepareForReuse() {
                super.prepareForReuse()
                stableID = nil
                contentConfiguration = nil
                resetReplySwipe()
            }

            override func layoutSubviews() {
                super.layoutSubviews()
                guard let replyGlyphView else { return }
                let size: CGFloat = 28
                let lane = TimelineTimestampRevealGesturePolicy.replyMaxTranslation
                replyGlyphView.bounds = CGRect(x: 0, y: 0, width: size, height: size)
                replyGlyphView.center = CGPoint(x: lane / 2, y: contentView.bounds.midY)
            }

            /// The hosted SwiftUI content; the glyph is not part of it.
            private var hostedContentViews: [UIView] {
                contentView.subviews.filter { $0 !== replyGlyphView }
            }

            private func makeReplyGlyphView() -> UIImageView {
                let configuration = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
                let view = UIImageView(image: UIImage(systemName: "arrowshape.turn.up.left", withConfiguration: configuration))
                view.contentMode = .center
                view.tintColor = tintColor
                view.alpha = 0
                view.isAccessibilityElement = false
                contentView.insertSubview(view, at: 0)
                replyGlyphView = view
                setNeedsLayout()
                return view
            }

            /// Follows a rightward drag: content translation and glyph reveal.
            func updateReplySwipe(translationX: CGFloat, reduceMotion: Bool) {
                let glyph = replyGlyphView ?? makeReplyGlyphView()
                let progress = TimelineTimestampRevealGesturePolicy.replyProgress(for: translationX)
                let translation = TimelineTimestampRevealGesturePolicy.replyTranslation(
                    for: translationX,
                    reduceMotion: reduceMotion
                )
                replyTranslation = translation
                for view in hostedContentViews {
                    view.transform = CGAffineTransform(translationX: translation, y: 0)
                }
                glyph.alpha = progress
                let scale = reduceMotion ? 1 : 0.6 + 0.4 * progress
                glyph.transform = CGAffineTransform(scaleX: scale, y: scale)
            }

            /// Returns the content to rest; a short spring with no overshoot.
            func settleReplySwipe(animated: Bool) {
                guard replyGlyphView != nil || replyTranslation != 0 else { return }
                let reset = { [self] in
                    for view in hostedContentViews {
                        view.transform = .identity
                    }
                    replyGlyphView?.alpha = 0
                    replyGlyphView?.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
                }
                replyTranslation = 0
                if animated, UIAccessibility.isReduceMotionEnabled == false {
                    UIView.animate(
                        withDuration: 0.28,
                        delay: 0,
                        usingSpringWithDamping: 1,
                        initialSpringVelocity: 0,
                        options: [.beginFromCurrentState, .allowUserInteraction],
                        animations: reset
                    )
                } else {
                    UIView.animate(withDuration: animated ? 0.15 : 0, animations: reset)
                }
            }

            private func resetReplySwipe() {
                replyTranslation = 0
                for view in hostedContentViews {
                    view.transform = .identity
                }
                replyGlyphView?.removeFromSuperview()
                replyGlyphView = nil
            }
        }

        private let coordinator: StableTimelineViewport.Coordinator
        private let tableView = StableTimelineTableView(frame: .zero, style: .plain)
        private lazy var timestampRevealGesture: TimelineTimestampRevealGestureRecognizer = {
            let recognizer = TimelineTimestampRevealGestureRecognizer(
                target: self,
                action: #selector(handleTimestampRevealGesture(_:))
            )
            recognizer.onRecognitionAborted = { [weak self] in
                guard let self else { return }
                // An aborted reply swipe lets go of the row before the
                // session is forgotten; the cancelled action has no session.
                settleReplySwipe(for: timestampRevealGestureSession?.itemID, animated: true)
                timestampRevealGestureSession = nil
            }
            recognizer.onReset = { [weak self] in
                self?.timestampRevealGestureSession = nil
            }
            return recognizer
        }()
        private var timestampRevealGestureSession: TimestampRevealGestureSession?
        private var timestampRevealAppliedRouteID: String?
        private var timestampRevealAppliedGeneration: UInt64?
        private var timestampRevealAppliedSnapshotRevision: UInt64?
        private var dataSource: UITableViewDiffableDataSource<Section, StableTimelineViewportItemID>!
        private let logger = AppLogger()
        private var rowsByID: [StableTimelineViewportItemID: StableTimelineViewportRow] = [:]
        private var visualRows: [StableTimelineViewportRow] = []
        private var configuration: Configuration?
        private var pendingConfiguration: Configuration?
        private var pendingConfigurationResetsPosition = false
        private var snapshotApplyGate = StableTimelineSnapshotApplyGate<Configuration>()
        private var updateSerial: UInt64 = 0
        private var lastExecutedCommandID: UInt64?
        private var pendingAnimatedCommand: PendingAnimatedCommand?
        private var pendingCommandRetry: DispatchWorkItem?
        private var pendingCommandRetryID: UUID?
        private var pendingCommandRetryCommandID: UInt64?
        private var pendingReadMarkerSettlementCommandID: UInt64?
        private var missingTargetAttempts: [UInt64: Int] = [:]
        private var isDragging = false
        private var isDecelerating = false
        private var hasUserInteracted = false
        private var paginationRequestInFlight = false
        private var shortContentPaginationRequests = 0
        private var lastReportedPinned: Bool?
        private var lastReportedMarkerVisible: Bool?
        /// UI-test diagnostics: the events the latest content-only change
        /// redrew in place (an edit, a variable-height replacement).
        private var lastReconfiguredEventIDs: [String] = []

        init(coordinator: StableTimelineViewport.Coordinator) {
            self.coordinator = coordinator
            super.init(nibName: nil, bundle: nil)
            configureTableView()
            configureDataSource()
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) is unavailable")
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.addSubview(tableView)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            tableView.frame = view.bounds
            if let command = configuration?.command,
               lastExecutedCommandID != command.id
            {
                _ = executeCommandIfNeeded(command)
            }
            updateDiagnostics()
        }

        func update(configuration proposedConfiguration: Configuration) {
            let unique = StableTimelineViewportPolicy.uniqueRows(proposedConfiguration.rows)
            let newConfiguration: Configuration
            if unique.duplicateCount > 0 {
                logger.error(
                    "stable-viewport dropped duplicate row ids count=\(unique.duplicateCount)",
                    category: .timeline
                )
                newConfiguration = proposedConfiguration.withRows(unique.rows)
            } else {
                newConfiguration = proposedConfiguration
            }
            if let configuration,
               configuration.routeID == newConfiguration.routeID,
               newConfiguration.sessionGeneration < configuration.sessionGeneration
            {
                return
            }

            tableView.backgroundColor = newConfiguration.backgroundColor
            view.backgroundColor = newConfiguration.backgroundColor

            let isNewRoute = configuration?.routeID != newConfiguration.routeID
            let isNewGeneration = isNewRoute || configuration?.sessionGeneration != newConfiguration.sessionGeneration
            if isNewGeneration {
                timestampRevealGesture.cancelRecognition()
                timestampRevealGestureSession = nil
                timestampRevealAppliedRouteID = nil
                timestampRevealAppliedGeneration = nil
                timestampRevealAppliedSnapshotRevision = nil
                pendingConfiguration = nil
                pendingConfigurationResetsPosition = false
                snapshotApplyGate.discardPending()
                cancelPendingAnimatedCommand()
                pendingCommandRetry?.cancel()
                pendingCommandRetry = nil
                pendingCommandRetryID = nil
                pendingCommandRetryCommandID = nil
                pendingReadMarkerSettlementCommandID = nil
                missingTargetAttempts.removeAll()
                lastExecutedCommandID = nil
                paginationRequestInFlight = false
                shortContentPaginationRequests = 0
                hasUserInteracted = false
                lastReportedPinned = nil
                lastReportedMarkerVisible = nil
                lastReconfiguredEventIDs = []
            }

            if configuration?.isPaginating == true, newConfiguration.isPaginating == false {
                paginationRequestInFlight = false
            }
            if let configuration, configuration.paginationCompletions != newConfiguration.paginationCompletions {
                paginationRequestInFlight = false
            }

            configuration = newConfiguration
            if StableTimelineViewportPolicy.shouldDeferSnapshot(
                isDragging: isDragging,
                isDecelerating: isDecelerating
            ) {
                pendingConfiguration = newConfiguration
                pendingConfigurationResetsPosition = pendingConfigurationResetsPosition
                    || isNewRoute
                    || (isNewGeneration && newConfiguration.command != nil)
                return
            }

            scheduleSnapshot(
                configuration: newConfiguration,
                resetPosition: isNewRoute || (isNewGeneration && newConfiguration.command != nil)
            )
        }

        private func configureTableView() {
            tableView.register(Cell.self, forCellReuseIdentifier: "StableTimelineCell")
            tableView.separatorStyle = .none
            tableView.allowsSelection = false
            tableView.keyboardDismissMode = .interactive
            tableView.rowHeight = UITableView.automaticDimension
            tableView.estimatedRowHeight = 88
            tableView.delegate = self
            tableView.transform = CGAffineTransform(scaleX: 1, y: -1)
            tableView.accessibilityIdentifier = "TimelineList"
            tableView.accessibilityLabel = String(localized: "Room timeline")
            timestampRevealGesture.delegate = self
            timestampRevealGesture.cancelsTouchesInView = false
            timestampRevealGesture.delaysTouchesBegan = false
            timestampRevealGesture.delaysTouchesEnded = false
            tableView.addGestureRecognizer(timestampRevealGesture)
        }

        @objc private func handleTimestampRevealGesture(
            _ recognizer: TimelineTimestampRevealGestureRecognizer
        ) {
            if recognizer.state == .began {
                timestampRevealGestureSession = timestampRevealSession(
                    at: recognizer.initialLocation(in: tableView),
                    intent: recognizer.recognizedIntent
                )
                if timestampRevealGestureSession == nil {
                    recognizer.cancelRecognition()
                }
                return
            }
            let session = timestampRevealGestureSession
            if recognizer.state == .ended || recognizer.state == .cancelled || recognizer.state == .failed {
                timestampRevealGestureSession = nil
            }
            guard let session,
                  let configuration,
                  configuration.routeID == session.routeID,
                  configuration.sessionGeneration == session.generation,
                  TimelineTimestampRevealGesturePolicy.sessionMatchesAppliedSnapshot(
                      sessionRevision: session.snapshotRevision,
                      appliedRevision: timestampRevealAppliedSnapshotRevision
                  ),
                  let row = rowsByID[session.itemID],
                  case let .event(eventRow) = row.content,
                  eventRow.item.eventID == session.eventID
            else {
                settleReplySwipe(for: session?.itemID, animated: true)
                return
            }
            switch session.intent {
            case .reveal:
                guard recognizer.state == .ended, eventRow.isGroupedWithPrevious else { return }
                coordinator.timestampRevealRequested(
                    routeID: session.routeID,
                    generation: session.generation,
                    eventID: session.eventID
                )
            case .reply:
                handleReplySwipe(recognizer, session: session, itemID: session.itemID)
            case .pending, .reject:
                return
            }
        }

        /// Swipe to reply: the row follows the finger, the reply glyph scales
        /// in, one selection tick at the arm point, and a release while armed
        /// asks for the reply. Any other end springs the row back.
        private func handleReplySwipe(
            _ recognizer: TimelineTimestampRevealGestureRecognizer,
            session: TimestampRevealGestureSession,
            itemID: StableTimelineViewportItemID
        ) {
            let translationX = recognizer.translation.x
            switch recognizer.state {
            case .changed:
                guard let cell = replySwipeCell(for: itemID) else { return }
                cell.updateReplySwipe(
                    translationX: translationX,
                    reduceMotion: UIAccessibility.isReduceMotionEnabled
                )
                let armed = TimelineTimestampRevealGesturePolicy.isReplyArmed(translationX: translationX)
                if armed != session.isReplyArmed {
                    if armed {
                        SynaraHaptics.trigger(.selection)
                    }
                    timestampRevealGestureSession?.isReplyArmed = armed
                }
            case .ended:
                settleReplySwipe(for: itemID, animated: true)
                guard TimelineTimestampRevealGesturePolicy.isReplyArmed(translationX: translationX) else { return }
                coordinator.replyRequested(
                    routeID: session.routeID,
                    generation: session.generation,
                    eventID: session.eventID
                )
            case .cancelled, .failed:
                settleReplySwipe(for: itemID, animated: true)
            default:
                return
            }
        }

        private func replySwipeCell(for itemID: StableTimelineViewportItemID) -> Cell? {
            guard let indexPath = dataSource.indexPath(for: itemID) else { return nil }
            return tableView.cellForRow(at: indexPath) as? Cell
        }

        private func settleReplySwipe(for itemID: StableTimelineViewportItemID?, animated: Bool) {
            guard let itemID else { return }
            replySwipeCell(for: itemID)?.settleReplySwipe(animated: animated)
        }

        /// Whether a row answers a horizontal gesture in `intent`'s direction:
        /// grouped rows reveal their timestamp leftward; any replyable message
        /// (never a system notice) replies rightward. `nil` intent: either.
        private func rowAcceptsRowGesture(
            _ eventRow: StableTimelineViewportEventRow,
            intent: TimelineTimestampRevealGesturePolicy.Intent?
        ) -> Bool {
            let acceptsReveal = eventRow.isGroupedWithPrevious
            let acceptsReply = eventRow.availability.canReply && eventRow.item.isSystemNotice == false
            switch intent {
            case .reveal:
                return acceptsReveal
            case .reply:
                return acceptsReply
            case .none:
                return acceptsReveal || acceptsReply
            case .pending, .reject:
                return false
            }
        }

        private func timestampRevealSession(
            at origin: CGPoint?,
            intent: TimelineTimestampRevealGesturePolicy.Intent?
        ) -> TimestampRevealGestureSession? {
            guard let origin,
                  let intent,
                  let configuration,
                  let snapshotRevision = timestampRevealAppliedSnapshotRevision,
                  timestampRevealAppliedRouteID == configuration.routeID,
                  timestampRevealAppliedGeneration == configuration.sessionGeneration,
                  let indexPath = tableView.indexPathForRow(at: origin),
                  let itemID = dataSource.itemIdentifier(for: indexPath),
                  let row = rowsByID[itemID],
                  case let .event(eventRow) = row.content,
                  rowAcceptsRowGesture(eventRow, intent: intent),
                  intent != .reply || TimelineTimestampRevealGesturePolicy.allowsReply(originX: origin.x)
            else {
                return nil
            }
            return .init(
                routeID: configuration.routeID,
                generation: configuration.sessionGeneration,
                snapshotRevision: snapshotRevision,
                itemID: itemID,
                eventID: eventRow.item.eventID,
                intent: intent
            )
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard gestureRecognizer === timestampRevealGesture else {
                return true
            }
            if timestampRevealGesture.isTrackingTouch {
                // Receive additional touches so the recognizer rejects the
                // entire interaction instead of silently continuing one-finger recognition.
                return true
            }
            guard let configuration,
                  timestampRevealAppliedRouteID == configuration.routeID,
                  timestampRevealAppliedGeneration == configuration.sessionGeneration,
                  let indexPath = tableView.indexPathForRow(at: touch.location(in: tableView)),
                  let itemID = dataSource.itemIdentifier(for: indexPath),
                  let row = rowsByID[itemID],
                  case let .event(eventRow) = row.content,
                  rowAcceptsRowGesture(eventRow, intent: nil)
            else {
                return false
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            gestureRecognizer === timestampRevealGesture || otherGestureRecognizer === timestampRevealGesture
        }

        /// Pans owned by the table's ancestors (the navigation controller's
        /// swipe back, which on current iOS starts anywhere) wait for the row
        /// gesture to fail, so a rightward swipe on a message replies instead
        /// of leaving the room. Gestures inside the cells (taps, the long
        /// press menu) and the table's own scroll are not held up.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard gestureRecognizer === timestampRevealGesture,
                  otherGestureRecognizer is UIPanGestureRecognizer,
                  let otherView = otherGestureRecognizer.view,
                  otherView !== tableView
            else {
                return false
            }
            return tableView.isDescendant(of: otherView)
        }

        private func configureDataSource() {
            dataSource = UITableViewDiffableDataSource<Section, StableTimelineViewportItemID>(
                tableView: tableView
            ) { [weak self] tableView, indexPath, itemID in
                let cell = tableView.dequeueReusableCell(withIdentifier: "StableTimelineCell", for: indexPath)
                guard let self, let cell = cell as? Cell, let row = rowsByID[itemID] else {
                    return cell
                }

                cell.stableID = itemID
                cell.backgroundColor = .clear
                cell.contentView.backgroundColor = .clear
                cell.contentConfiguration = UIHostingConfiguration { [coordinator] in
                    coordinator.content(for: row)
                }
                .margins(.all, 0)
                .minSize(height: 1)
                .background(Color.clear)
                cell.contentView.transform = CGAffineTransform(scaleX: 1, y: -1)
                return cell
            }
            dataSource.defaultRowAnimation = UIAccessibility.isReduceMotionEnabled ? .none : .fade
        }

        private func scheduleSnapshot(configuration: Configuration, resetPosition: Bool) {
            // SwiftUI also updates this controller for typing, connection and
            // command state. An unchanged table must not remeasure estimated
            // heights or move its anchor on those updates.
            if snapshotApplyGate.isApplying == false,
               resetPosition == false,
               timestampRevealAppliedRouteID == configuration.routeID,
               timestampRevealAppliedGeneration == configuration.sessionGeneration,
               visualRows == configuration.rows
            {
                if executeCommandIfNeeded(configuration.command) == false {
                    reportBottomPinnedIfChanged()
                    requestPaginationIfNeeded()
                }
                reportLastReadMarkerVisibilityIfChanged()
                updateDiagnostics()
                return
            }
            guard let request = snapshotApplyGate.schedule(
                value: configuration,
                resetPosition: resetPosition
            ) else {
                return
            }
            applySnapshot(request)
        }

        private func applySnapshot(_ request: StableTimelineSnapshotApplyGate<Configuration>.Request) {
            let configuration = request.value
            let resetPosition = request.resetPosition
            pendingConfiguration = nil
            pendingConfigurationResetsPosition = false
            let incomingIDs = Set(configuration.rows.map(\.id))
            let wasConfirmedPinned = isConfirmedPinned()
            let anchor = resetPosition ? nil : snapshotLayout(retaining: incomingIDs)
            let currentRows = rowsByID
            let previousVisualRows = visualRows

            // A gesture may remain in `.possible` while SwiftUI publishes a
            // content-only update for this same room generation. Invalidate it
            // before replacing row identity so the eventual finger-up can never
            // act on a row captured from an earlier snapshot.
            if timestampRevealGesture.isTrackingTouch {
                timestampRevealGesture.cancelRecognition()
            }
            timestampRevealGestureSession = nil
            timestampRevealAppliedRouteID = nil
            timestampRevealAppliedGeneration = nil
            timestampRevealAppliedSnapshotRevision = nil

            visualRows = configuration.rows
            // Rows arrive deduplicated; keep the lookup total regardless.
            rowsByID = Dictionary(configuration.rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

            var snapshot = NSDiffableDataSourceSnapshot<Section, StableTimelineViewportItemID>()
            snapshot.appendSections([.main])
            snapshot.appendItems(configuration.rows.reversed().map(\.id), toSection: .main)

            let currentIDs = Set(dataSource.snapshot().itemIdentifiers)
            let changedIDs = StableTimelineViewportPolicy.changedIdentifiers(
                currentIDs: currentIDs,
                currentValues: currentRows,
                incomingValues: configuration.rows.map { (id: $0.id, value: $0) }
            )
            if changedIDs.isEmpty == false {
                snapshot.reconfigureItems(changedIDs)
            }
            let reconfiguredEventIDs = SynaraLaunchEnvironment.isUITest
                ? changedIDs.compactMap { id -> String? in
                    guard case let .event(eventID) = id else { return nil }
                    return eventID
                }
                : []

            updateSerial &+= 1
            let serial = updateSerial
            let newestChanged = newestEventID(in: previousVisualRows) != newestEventID(in: configuration.rows)
            let shouldAnimate = configuration.isLive
                && wasConfirmedPinned
                && newestChanged
                && UIAccessibility.isReduceMotionEnabled == false

            dataSource.apply(snapshot, animatingDifferences: shouldAnimate) { [weak self] in
                guard let self else { return }
                let nextRequest = snapshotApplyGate.complete()

                if serial == updateSerial,
                   self.configuration?.routeID == configuration.routeID,
                   self.configuration?.sessionGeneration == configuration.sessionGeneration
                {
                    timestampRevealAppliedRouteID = configuration.routeID
                    timestampRevealAppliedGeneration = configuration.sessionGeneration
                    timestampRevealAppliedSnapshotRevision = serial
                    tableView.layoutIfNeeded()
                    if executeCommandIfNeeded(configuration.command) == false {
                        if StableTimelineViewportPolicy.shouldFollowNewest(
                            isLive: configuration.isLive,
                            wasConfirmedPinned: wasConfirmedPinned
                        ) {
                            scrollToNewest(animated: shouldAnimate)
                        } else if StableTimelineViewportPolicy.shouldRestoreAnchor(
                            isDragging: isDragging,
                            isDecelerating: isDecelerating,
                            hasAnchor: anchor != nil
                        ), let anchor {
                            restoreLayout(anchor)
                        }

                        reportBottomPinnedIfChanged(force: true)
                        requestPaginationIfNeeded()
                    }
                    if reconfiguredEventIDs.isEmpty == false {
                        // Published only after the anchor is restored, so a
                        // UI test reading it sees the settled position.
                        lastReconfiguredEventIDs = reconfiguredEventIDs
                    }
                    reportLastReadMarkerVisibilityIfChanged()
                    updateDiagnostics()
                }

                if let nextRequest {
                    if StableTimelineViewportPolicy.shouldDeferSnapshot(
                        isDragging: isDragging,
                        isDecelerating: isDecelerating
                    ) {
                        pendingConfiguration = nextRequest.value
                        pendingConfigurationResetsPosition = nextRequest.resetPosition
                    } else {
                        scheduleSnapshot(
                            configuration: nextRequest.value,
                            resetPosition: nextRequest.resetPosition
                        )
                    }
                }
            }
        }

        private func applyPendingConfigurationIfPossible() {
            guard StableTimelineViewportPolicy.shouldDeferSnapshot(
                isDragging: isDragging,
                isDecelerating: isDecelerating
            ) == false,
                let pendingConfiguration
            else {
                return
            }
            scheduleSnapshot(
                configuration: pendingConfiguration,
                resetPosition: pendingConfigurationResetsPosition
            )
        }

        @discardableResult
        private func executeCommandIfNeeded(_ command: StableTimelineViewportCommand?) -> Bool {
            guard let command,
                  lastExecutedCommandID != command.id,
                  command.routeID == configuration?.routeID,
                  command.sessionGeneration == configuration?.sessionGeneration
            else {
                return false
            }
            if StableTimelineViewportPolicy.shouldReplaceScheduledCommandRetry(
                scheduledCommandID: pendingCommandRetryCommandID,
                currentCommandID: command.id
            ) {
                cancelPendingCommandRetry()
            }

            let target: (StableTimelineViewportItemID, String?, UITableView.ScrollPosition, Bool)?
            switch command.kind {
            case let .latest(animated):
                target = newestEventRow().map { ($0.id, $0.eventID, .top, animated) }
            case let .readMarker(markerEventID):
                target = rowAfterReadMarker(markerEventID).map { ($0.id, $0.eventID, .bottom, false) }
            case let .focused(eventID, animated):
                target = eventRow(eventID: eventID).map { ($0.id, $0.eventID, .bottom, animated) }
            }

            guard let target,
                  let indexPath = dataSource.indexPath(for: target.0)
            else {
                retryOrCompleteCommand(command, targetEventID: nil)
                return true
            }
            guard tableView.bounds.width > 0, tableView.bounds.height > 0 else {
                // SwiftUI may deliver the data snapshot before assigning this
                // representable a frame. Keep the command pending without
                // consuming its missing-target retry budget; the next layout
                // pass will execute it against real viewport dimensions.
                return true
            }

            let targetsReadMarker: Bool
            if case .readMarker = command.kind {
                targetsReadMarker = true
            } else {
                targetsReadMarker = false
            }
            let firedRetryCount = missingTargetAttempts[command.id] ?? 0
            if targetsReadMarker,
               firedRetryCount > 0,
               isReadMarkerPlaced(target.0)
            {
                completeCommand(command, success: true, targetEventID: target.1)
                reportBottomPinnedIfChanged(force: true)
                return true
            }
            if targetsReadMarker,
               pendingReadMarkerSettlementCommandID == command.id,
               pendingCommandRetryCommandID == command.id
            {
                return true
            }

            if target.3 {
                cancelPendingCommandRetry()
                missingTargetAttempts.removeValue(forKey: command.id)
                lastExecutedCommandID = command.id
                beginAnimatedCommand(command, targetID: target.0, targetEventID: target.1)
                tableView.scrollToRow(at: indexPath, at: target.2, animated: true)
                DispatchQueue.main.async { [weak self] in
                    guard let self,
                          let pending = pendingAnimatedCommand,
                          pending.command.id == command.id
                    else {
                        return
                    }
                    let success = animatedCommandSucceeded(pending, settlement: .noOp)
                    if success {
                        finishPendingAnimatedCommand(success: true)
                    }
                }
            } else {
                tableView.scrollToRow(at: indexPath, at: target.2, animated: false)
                tableView.layoutIfNeeded()
                let targetsLatest: Bool
                if case .latest = command.kind {
                    targetsLatest = true
                } else {
                    targetsLatest = false
                }
                let succeeded = StableTimelineViewportPolicy.commandSucceeded(
                    targetsLatest: targetsLatest,
                    isTargetVisible: targetsReadMarker ? isReadMarkerPlaced(target.0) : isRowVisible(target.0),
                    isConfirmedPinned: isConfirmedPinned()
                )
                if succeeded,
                   targetsReadMarker,
                   firedRetryCount < StableTimelineViewportPolicy.maximumReadMarkerSettlementAttempts
                {
                    // Self-sizing cells update their measured heights after
                    // the first scroll. The delayed retry must first observe
                    // that this placement stayed stable before completing it.
                    pendingReadMarkerSettlementCommandID = command.id
                    scheduleMissingTargetRetry(command)
                } else if succeeded {
                    completeCommand(command, success: true, targetEventID: target.1)
                } else {
                    retryOrCompleteCommand(command, targetEventID: target.1)
                }
                reportBottomPinnedIfChanged(force: true)
            }
            return true
        }

        private func retryOrCompleteCommand(
            _ command: StableTimelineViewportCommand,
            targetEventID: String?
        ) {
            let firedRetryCount = missingTargetAttempts[command.id] ?? 0
            if StableTimelineViewportPolicy.shouldScheduleCommandRetry(
                firedRetryCount: firedRetryCount,
                hasScheduledRetry: pendingCommandRetry != nil
                    && pendingCommandRetryCommandID == command.id
            ) {
                scheduleMissingTargetRetry(command)
            } else if firedRetryCount >= StableTimelineViewportPolicy.maximumMissingTargetAttempts {
                completeCommand(command, success: false, targetEventID: targetEventID)
            }
        }

        private func completeCommand(
            _ command: StableTimelineViewportCommand,
            success: Bool,
            targetEventID: String?
        ) {
            cancelPendingCommandRetry()
            missingTargetAttempts.removeValue(forKey: command.id)
            lastExecutedCommandID = command.id
            notifyCommandCompleted(command, success: success, targetEventID: targetEventID)
        }

        private func scheduleMissingTargetRetry(_ command: StableTimelineViewportCommand) {
            guard pendingCommandRetry == nil else {
                return
            }
            let retryID = UUID()
            let retry = DispatchWorkItem { [weak self] in
                guard let self,
                      StableTimelineViewportPolicy.commandRetryMayExecute(
                          retryID: retryID,
                          installedRetryID: pendingCommandRetryID
                      )
                else {
                    return
                }
                pendingCommandRetry = nil
                pendingCommandRetryID = nil
                pendingCommandRetryCommandID = nil
                pendingReadMarkerSettlementCommandID = nil
                guard configuration?.command?.id == command.id,
                      configuration?.routeID == command.routeID,
                      configuration?.sessionGeneration == command.sessionGeneration
                else {
                    missingTargetAttempts.removeValue(forKey: command.id)
                    return
                }
                missingTargetAttempts[command.id] = StableTimelineViewportPolicy.nextFiredCommandRetryCount(
                    missingTargetAttempts[command.id] ?? 0
                )
                _ = executeCommandIfNeeded(command)
            }
            pendingCommandRetry = retry
            pendingCommandRetryID = retryID
            pendingCommandRetryCommandID = command.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: retry)
        }

        private func cancelPendingCommandRetry() {
            let abandonedCommandID = pendingCommandRetryCommandID
            pendingCommandRetryID = nil
            pendingCommandRetryCommandID = nil
            pendingReadMarkerSettlementCommandID = nil
            pendingCommandRetry?.cancel()
            pendingCommandRetry = nil
            if let abandonedCommandID {
                missingTargetAttempts.removeValue(forKey: abandonedCommandID)
            }
        }

        private func abandonPendingNonAnimatedCommandRetryForUserDrag() {
            guard let command = configuration?.command,
                  StableTimelineViewportPolicy.shouldAbandonPendingNonAnimatedCommandRetry(
                      hasScheduledRetry: pendingCommandRetry != nil,
                      scheduledCommandID: pendingCommandRetryCommandID,
                      currentCommandID: command.id,
                      currentCommandIsAnimated: command.kind.isAnimated
                  )
            else {
                return
            }

            cancelPendingCommandRetry()
            missingTargetAttempts.removeValue(forKey: command.id)
            lastExecutedCommandID = command.id
            notifyCommandCompleted(command, success: false, targetEventID: nil)
        }

        private func beginAnimatedCommand(
            _ command: StableTimelineViewportCommand,
            targetID: StableTimelineViewportItemID,
            targetEventID: String?
        ) {
            cancelPendingAnimatedCommand()
            let timeout = DispatchWorkItem { [weak self] in
                guard let self,
                      let pending = pendingAnimatedCommand,
                      pending.command.id == command.id
                else {
                    return
                }
                finishPendingAnimatedCommand(success: animatedCommandSucceeded(
                    pending,
                    settlement: .timeout
                ))
            }
            pendingAnimatedCommand = PendingAnimatedCommand(
                command: command,
                targetID: targetID,
                targetEventID: targetEventID,
                timeout: timeout
            )
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.25, execute: timeout)
        }

        private func finishPendingAnimatedCommand(success: Bool) {
            guard let pendingAnimatedCommand else {
                return
            }
            self.pendingAnimatedCommand = nil
            pendingAnimatedCommand.timeout.cancel()
            notifyCommandCompleted(
                pendingAnimatedCommand.command,
                success: success,
                targetEventID: pendingAnimatedCommand.targetEventID
            )
        }

        private func animatedCommandSucceeded(
            _ pending: PendingAnimatedCommand,
            settlement: StableTimelineViewportPolicy.AnimatedCommandSettlement
        ) -> Bool {
            let targetsLatest: Bool
            if case .latest = pending.command.kind {
                targetsLatest = true
            } else {
                targetsLatest = false
            }
            return StableTimelineViewportPolicy.animatedCommandSucceeded(
                settlement: settlement,
                targetsLatest: targetsLatest,
                isTargetVisible: isRowVisible(pending.targetID),
                isConfirmedPinned: isConfirmedPinned()
            )
        }

        private func cancelPendingAnimatedCommand() {
            pendingAnimatedCommand?.timeout.cancel()
            pendingAnimatedCommand = nil
        }

        private func notifyCommandCompleted(
            _ command: StableTimelineViewportCommand,
            success: Bool,
            targetEventID: String?
        ) {
            guard let configuration else {
                return
            }
            coordinator.commandCompleted(
                routeID: configuration.routeID,
                generation: configuration.sessionGeneration,
                command: command,
                success: success,
                targetEventID: targetEventID
            )
        }

        private func scrollToNewest(animated: Bool) {
            guard let newest = newestEventRow(), let indexPath = dataSource.indexPath(for: newest.id) else {
                return
            }
            tableView.scrollToRow(at: indexPath, at: .top, animated: animated)
            if animated == false {
                tableView.layoutIfNeeded()
                reportBottomPinnedIfChanged(force: true)
            }
        }

        private func newestEventRow() -> StableTimelineViewportRow? {
            visualRows.reversed().first { $0.eventID != nil }
        }

        private func newestEventID(in rows: [StableTimelineViewportRow]) -> String? {
            rows.reversed().compactMap(\.eventID).first
        }

        private func eventRow(eventID: String) -> StableTimelineViewportRow? {
            visualRows.first { row in
                guard case let .event(eventRow) = row.content else {
                    return false
                }
                return eventRow.item.eventID == eventID || eventRow.item.id == eventID
            }
        }

        private func rowAfterReadMarker(_ markerEventID: String) -> StableTimelineViewportRow? {
            guard let markerIndex = visualRows.firstIndex(where: { row in
                guard case let .event(eventRow) = row.content else {
                    return false
                }
                return eventRow.item.eventID == markerEventID || eventRow.item.id == markerEventID
            }) else {
                return nil
            }

            return visualRows.dropFirst(markerIndex + 1).first { $0.eventID != nil }
                ?? visualRows[markerIndex]
        }

        private func snapshotLayout(retaining incomingIDs: Set<StableTimelineViewportItemID>) -> LayoutAnchor? {
            let candidates = tableView.visibleCells.compactMap { cell -> (Cell, CGRect)? in
                guard let cell = cell as? Cell,
                      let stableID = cell.stableID,
                      incomingIDs.contains(stableID),
                      case .event = stableID
                else {
                    return nil
                }
                return (cell, cell.convert(cell.bounds, to: view))
            }
            guard let candidate = candidates.min(by: { $0.1.minY < $1.1.minY }),
                  let id = candidate.0.stableID
            else {
                return nil
            }
            return LayoutAnchor(id: id, frame: candidate.1)
        }

        private func restoreLayout(_ anchor: LayoutAnchor) {
            guard isDragging == false,
                  isDecelerating == false,
                  let indexPath = dataSource.indexPath(for: anchor.id)
            else {
                return
            }

            // Most retained anchors are still visible. Repositioning them
            // first makes UIKit replace measured heights with estimates and
            // creates a visible jump before the correction below.
            if frame(for: anchor.id) == nil {
                tableView.scrollToRow(at: indexPath, at: .bottom, animated: false)
                tableView.layoutIfNeeded()
            }
            guard let newFrame = frame(for: anchor.id) else {
                return
            }
            let restoredOffset = StableTimelineViewportPolicy.restoredContentOffset(
                currentContentOffset: tableView.contentOffset.y,
                previousAnchorMinY: anchor.frame.minY,
                updatedAnchorMinY: newFrame.minY
            )
            let pixel = 1 / (view.window?.screen.scale ?? UIScreen.main.scale)
            if abs(restoredOffset - tableView.contentOffset.y) >= pixel {
                tableView.contentOffset.y = restoredOffset
                tableView.layoutIfNeeded()
            }
        }

        private func frame(for id: StableTimelineViewportItemID) -> CGRect? {
            tableView.visibleCells.compactMap { cell -> CGRect? in
                guard let cell = cell as? Cell, cell.stableID == id else {
                    return nil
                }
                return cell.convert(cell.bounds, to: view)
            }.first
        }

        private func isRowVisible(_ id: StableTimelineViewportItemID) -> Bool {
            guard let indexPath = dataSource.indexPath(for: id) else {
                return false
            }
            return tableView.indexPathsForVisibleRows?.contains(indexPath) == true
        }

        private func isRowAtVisualTop(_ id: StableTimelineViewportItemID) -> Bool {
            guard let rowFrame = frame(for: id) else {
                return false
            }
            let viewportTop = tableView.convert(tableView.bounds, to: view).minY
            return abs(rowFrame.minY - viewportTop) <= 4
        }

        private func isReadMarkerPlaced(_ id: StableTimelineViewportItemID) -> Bool {
            StableTimelineViewportPolicy.readMarkerPlaced(
                isTargetAtVisualTop: isRowAtVisualTop(id),
                isTargetVisible: isRowVisible(id),
                isClampedAtNewestEdge: isClampedAtNewestEdge()
            )
        }

        private func isClampedAtNewestEdge() -> Bool {
            let bottomTolerance: CGFloat = 2
            return tableView.contentOffset.y <= -tableView.adjustedContentInset.top + bottomTolerance
        }

        private func isConfirmedPinned() -> Bool {
            guard let newest = newestEventRow(),
                  isRowVisible(newest.id)
            else {
                return false
            }
            return isClampedAtNewestEdge()
        }

        private func reportLastReadMarkerVisibilityIfChanged() {
            guard let configuration, let markerEventID = configuration.lastReadMarkerEventID else {
                lastReportedMarkerVisible = nil
                return
            }
            let isVisible = tableView.visibleCells.contains { cell in
                guard let cell = cell as? Cell, let stableID = cell.stableID else {
                    return false
                }
                switch stableID {
                case let .event(eventID):
                    return eventID == markerEventID
                case .unreadDivider:
                    return true
                case .dayHeader, .cryptoBanner, .pagination, .roomStart:
                    return false
                }
            }
            guard lastReportedMarkerVisible != isVisible else {
                return
            }
            lastReportedMarkerVisible = isVisible
            coordinator.lastReadMarkerVisibilityChanged(
                routeID: configuration.routeID,
                generation: configuration.sessionGeneration,
                isVisible: isVisible
            )
        }

        private func reportBottomPinnedIfChanged(force: Bool = false) {
            guard let configuration else {
                return
            }
            let isPinned = isConfirmedPinned()
            guard force || lastReportedPinned != isPinned else {
                return
            }
            lastReportedPinned = isPinned
            coordinator.bottomPinnedChanged(
                routeID: configuration.routeID,
                generation: configuration.sessionGeneration,
                isPinned: isPinned,
                newestEventID: visualRows.reversed().compactMap(\.serverEventID).first
            )
        }

        private func requestPaginationIfNeeded() {
            guard let configuration,
                  let request = StableTimelineViewportPolicy.paginationRequest(
                      contentOffset: tableView.contentOffset.y,
                      contentHeight: tableView.contentSize.height,
                      viewportHeight: tableView.bounds.height,
                      hasUserInteracted: hasUserInteracted,
                      isPaginating: configuration.isPaginating,
                      requestInFlight: paginationRequestInFlight,
                      shortContentRequestCount: shortContentPaginationRequests
                  )
            else {
                return
            }

            let anchorEventID = visuallyTopmostVisibleEventID()
            paginationRequestInFlight = coordinator.paginationThresholdReached(
                routeID: configuration.routeID,
                generation: configuration.sessionGeneration,
                anchorEventID: anchorEventID,
                fillsShortContent: request == .fillShortContent
            )
            if paginationRequestInFlight, request == .fillShortContent {
                shortContentPaginationRequests += 1
            }
        }

        private func visuallyTopmostVisibleEventID() -> String? {
            tableView.visibleCells.compactMap { cell -> (String, CGFloat)? in
                guard let cell = cell as? Cell,
                      let stableID = cell.stableID,
                      case let .event(eventID) = stableID
                else {
                    return nil
                }
                return (eventID, cell.convert(cell.bounds, to: view).minY)
            }.min(by: { $0.1 < $1.1 })?.0
        }

        private func updateDiagnostics() {
            guard SynaraLaunchEnvironment.isUITest,
                  let configuration
            else {
                return
            }
            let renderedEvents = visualRows.filter { $0.eventID != nil }.count
            let topEventID = visuallyTopmostVisibleEventID() ?? "none"
            let revealedTimestampEventID = visualRows.compactMap { row -> String? in
                guard case let .event(eventRow) = row.content,
                      eventRow.isTimestampRevealed
                else {
                    return nil
                }
                return eventRow.item.eventID
            }.first ?? "none"
            let reconfiguredEvents = lastReconfiguredEventIDs.isEmpty
                ? "none"
                : lastReconfiguredEventIDs.sorted().joined(separator: ",")
            tableView.accessibilityValue = "routeID=\(configuration.routeID);generation=\(configuration.sessionGeneration);renderedEvents=\(renderedEvents);visibleCells=\(tableView.visibleCells.count);topEvent=\(topEventID);newestEvent=\(newestEventRow()?.eventID ?? "none");pinned=\(isConfirmedPinned());revealedTimestamp=\(revealedTimestampEventID);reconfiguredEvents=\(reconfiguredEvents)"
        }

        func scrollViewDidScroll(_: UIScrollView) {
            reportBottomPinnedIfChanged()
            requestPaginationIfNeeded()
            reportLastReadMarkerVisibilityIfChanged()
            updateDiagnostics()
        }

        func scrollViewWillBeginDragging(_: UIScrollView) {
            abandonPendingNonAnimatedCommandRetryForUserDrag()
            if let pendingAnimatedCommand {
                finishPendingAnimatedCommand(success: animatedCommandSucceeded(
                    pendingAnimatedCommand,
                    settlement: .userInterrupted
                ))
            }
            isDragging = true
            isDecelerating = false
            hasUserInteracted = true
            // A pull on short content asks for history again.
            shortContentPaginationRequests = 0
            if let configuration {
                coordinator.userInteractionChanged(
                    routeID: configuration.routeID,
                    generation: configuration.sessionGeneration,
                    isInteracting: true
                )
            }
        }

        func scrollViewDidEndDragging(_: UIScrollView, willDecelerate decelerate: Bool) {
            isDragging = false
            isDecelerating = decelerate
            if decelerate == false {
                finishUserScroll()
            }
        }

        func scrollViewDidEndDecelerating(_: UIScrollView) {
            isDecelerating = false
            finishUserScroll()
        }

        func scrollViewDidEndScrollingAnimation(_: UIScrollView) {
            if let pendingAnimatedCommand {
                finishPendingAnimatedCommand(success: animatedCommandSucceeded(
                    pendingAnimatedCommand,
                    settlement: .animationEnded
                ))
            }
            reportBottomPinnedIfChanged(force: true)
            updateDiagnostics()
        }

        private func finishUserScroll() {
            if let configuration {
                coordinator.userInteractionChanged(
                    routeID: configuration.routeID,
                    generation: configuration.sessionGeneration,
                    isInteracting: false
                )
            }
            applyPendingConfigurationIfPossible()
            reportBottomPinnedIfChanged(force: true)
            requestPaginationIfNeeded()
            updateDiagnostics()
        }
    }
#endif
