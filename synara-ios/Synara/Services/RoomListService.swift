import Foundation
import SynaraCore

struct RoomSummary: Identifiable, Equatable {
    enum RoomKind: Equatable {
        case room
        case directMessage
        /// A space room. Spaces are navigation (the space chips), never a
        /// channel row, matching desktop's room list.
        case space
    }

    enum Membership: Equatable {
        case joined
        case invited
    }

    let id: String
    let name: String
    let lastMessagePreview: String
    let lastMessageIsAgentApproval: Bool
    let unreadCount: Int
    let hasHighlight: Bool
    let isMarkedUnread: Bool
    let kind: RoomKind
    let membership: Membership
    let lastActivityAt: Date
    let parentSpaces: [SpaceSummary]
    let avatarURL: URL?
    let hasAgentActivity: Bool
    let latestAgentCard: SynaraAgentCard?
    let latestAgentCardEventID: String?
    let pendingAgentApprovals: [PendingAgentCardRef]
    let isFavorite: Bool
    /// Tagged `m.lowpriority`; listed in its own section after the others.
    let isLowPriority: Bool
    let isCall: Bool
    let hasActiveCall: Bool
    let activeCallParticipantCount: Int
    let directUserId: String?
    /// Authoritative Core tri-state. Security decisions must consume this value.
    let encryptionStatus: SynaraRoomEncryptionStatus
    /// Core's per-room push override; `.mute` dims the row and flips the
    /// swipe action to Unmute.
    let notificationMode: SynaraRoomNotificationMode
    /// Unread events that notify under the room's push rules (Core's
    /// `notification_count`), apart from `unreadCount`, which also counts
    /// plain messages. Only the app-icon rule reads it.
    let unreadNotificationCount: Int
    /// The user's room folder holding this room (`in.synara.room_folders`),
    /// from Core. Set only for joined rooms that are neither DMs nor spaces;
    /// favorites keep theirs. Which section shows the room is Core's
    /// `roomSectionPlacement`, not this field alone.
    let folderID: String?
    /// Core's highlight (mention) count; `hasHighlight` is `highlightCount > 0`
    /// for Core rows. Rows built without it count one mention when highlighted.
    let highlightCount: Int

    /// Legacy display convenience. Unknown never becomes authoritative cleartext.
    var isEncrypted: Bool { encryptionStatus == .encrypted }

    var isMuted: Bool { notificationMode == .mute }

    init(
        id: String,
        name: String,
        lastMessagePreview: String,
        lastMessageIsAgentApproval: Bool = false,
        unreadCount: Int,
        hasHighlight: Bool,
        isMarkedUnread: Bool = false,
        kind: RoomKind,
        membership: Membership,
        lastActivityAt: Date,
        parentSpaces: [SpaceSummary] = [],
        avatarURL: URL? = nil,
        hasAgentActivity: Bool = false,
        latestAgentCard: SynaraAgentCard? = nil,
        latestAgentCardEventID: String? = nil,
        pendingAgentApprovals: [PendingAgentCardRef] = [],
        isFavorite: Bool = false,
        isLowPriority: Bool = false,
        isCall: Bool = false,
        hasActiveCall: Bool = false,
        activeCallParticipantCount: Int = 0,
        directUserId: String? = nil,
        isEncrypted: Bool? = nil,
        encryptionStatus: SynaraRoomEncryptionStatus? = nil,
        notificationMode: SynaraRoomNotificationMode = .default,
        unreadNotificationCount: Int = 0,
        folderID: String? = nil,
        highlightCount: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.lastMessagePreview = lastMessagePreview
        self.lastMessageIsAgentApproval = lastMessageIsAgentApproval
        self.unreadCount = unreadCount
        self.hasHighlight = hasHighlight
        self.isMarkedUnread = isMarkedUnread
        self.kind = kind
        self.membership = membership
        self.lastActivityAt = lastActivityAt
        self.parentSpaces = parentSpaces
        self.avatarURL = avatarURL
        self.hasAgentActivity = hasAgentActivity
        self.latestAgentCard = latestAgentCard
        self.latestAgentCardEventID = latestAgentCardEventID
        self.pendingAgentApprovals = pendingAgentApprovals
        self.isFavorite = isFavorite
        self.isLowPriority = isLowPriority
        self.isCall = isCall
        self.hasActiveCall = hasActiveCall
        self.activeCallParticipantCount = activeCallParticipantCount
        self.directUserId = directUserId
        self.notificationMode = notificationMode
        self.unreadNotificationCount = unreadNotificationCount
        self.folderID = folderID
        self.highlightCount = max(0, highlightCount ?? (hasHighlight ? 1 : 0))
        if let encryptionStatus {
            self.encryptionStatus = encryptionStatus
        } else if let isEncrypted {
            self.encryptionStatus = isEncrypted ? .encrypted : .notEncrypted
        } else {
            self.encryptionStatus = .unknown
        }
    }

    var liveCallChipLabel: String {
        activeCallParticipantCount > 1
            ? String(localized: "\(activeCallParticipantCount) live")
            : String(localized: "In a call")
    }

    var isAgentRoom: Bool {
        hasAgentActivity || pendingAgentApprovals.isEmpty == false || latestAgentCard != nil
    }

    var hasUnreadActivity: Bool {
        unreadCount > 0 || hasHighlight || isMarkedUnread
    }

    var unreadBadgeCount: Int {
        max(unreadCount, hasHighlight ? 1 : 0, isMarkedUnread ? 1 : 0)
    }

    var requiresAgentApproval: Bool {
        latestAgentCard?.requiresUserApproval == true
    }

    var primaryParentSpace: SpaceSummary? {
        parentSpaces.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }.first
    }

    var parentSpaceID: String? {
        primaryParentSpace?.id
    }

    var spaceName: String? {
        primaryParentSpace?.name
    }

    /// The same row filed in `folderID` (nil: unfiled).
    func withFolderID(_ folderID: String?) -> RoomSummary {
        RoomSummary(
            id: id,
            name: name,
            lastMessagePreview: lastMessagePreview,
            lastMessageIsAgentApproval: lastMessageIsAgentApproval,
            unreadCount: unreadCount,
            hasHighlight: hasHighlight,
            isMarkedUnread: isMarkedUnread,
            kind: kind,
            membership: membership,
            lastActivityAt: lastActivityAt,
            parentSpaces: parentSpaces,
            avatarURL: avatarURL,
            hasAgentActivity: hasAgentActivity,
            latestAgentCard: latestAgentCard,
            latestAgentCardEventID: latestAgentCardEventID,
            pendingAgentApprovals: pendingAgentApprovals,
            isFavorite: isFavorite,
            isLowPriority: isLowPriority,
            isCall: isCall,
            hasActiveCall: hasActiveCall,
            activeCallParticipantCount: activeCallParticipantCount,
            directUserId: directUserId,
            encryptionStatus: encryptionStatus,
            notificationMode: notificationMode,
            unreadNotificationCount: unreadNotificationCount,
            folderID: folderID,
            highlightCount: highlightCount
        )
    }
}

struct SpaceSummary: Identifiable, Equatable, Hashable {
    let id: String
    let name: String
}

enum RoomListSortSection: String {
    case favorites
    case rooms
    case directs

    var storageKey: String { "synara.roomListSort.\(rawValue)" }
}

enum RoomListSortOrder: String, CaseIterable, Identifiable {
    /// Legacy device-local chrome. Same key as older desktop `synara.roomListSort`.
    /// Section keys (`synara.roomListSort.favorites` / `.rooms` / `.directs`) win
    /// when present; this key is the fallback for all sections.
    static let storageKey = "synara.roomListSort"
    static let defaultOrder: RoomListSortOrder = .recent

    case recent
    case name

    var id: String { rawValue }

    static func stored(
        for section: RoomListSortSection,
        defaults: UserDefaults = .standard
    ) -> RoomListSortOrder {
        if let raw = defaults.string(forKey: section.storageKey),
           let order = RoomListSortOrder(rawValue: raw) {
            return order
        }
        if let raw = defaults.string(forKey: storageKey),
           let order = RoomListSortOrder(rawValue: raw) {
            return order
        }
        return defaultOrder
    }

    static func persist(
        _ order: RoomListSortOrder,
        for section: RoomListSortSection,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(order.rawValue, forKey: section.storageKey)
    }

    /// One order for the whole list. Reads the shared key first, then any
    /// per-section key an earlier build wrote, so a stored choice survives.
    static func storedShared(defaults: UserDefaults = .standard) -> RoomListSortOrder {
        if let raw = defaults.string(forKey: storageKey),
           let order = RoomListSortOrder(rawValue: raw) {
            return order
        }
        return stored(for: .rooms, defaults: defaults)
    }

    /// Writes the shared key and every section key, so the per-section
    /// readers agree with the single control.
    static func persistShared(_ order: RoomListSortOrder, defaults: UserDefaults = .standard) {
        defaults.set(order.rawValue, forKey: storageKey)
        for section in [RoomListSortSection.favorites, .rooms, .directs] {
            persist(order, for: section, defaults: defaults)
        }
    }

    var title: String {
        title(for: nil)
    }

    func title(for section: String?) -> String {
        switch self {
        case .recent:
            if let section, section.isEmpty == false {
                return String(localized: "Sort \(section) by recent activity")
            }
            return String(localized: "Sort by recent activity")
        case .name:
            if let section, section.isEmpty == false {
                return String(localized: "Sort \(section) by name")
            }
            return String(localized: "Sort by name")
        }
    }

    var shortTitle: String {
        switch self {
        case .recent:
            return String(localized: "Recent")
        case .name:
            return String(localized: "Name")
        }
    }

    var systemImage: String {
        switch self {
        case .recent:
            return "clock"
        case .name:
            return "textformat"
        }
    }
}

enum RoomListSettings {
    static let recentPinnedEnabledKey = "synara.settings.recentPinnedEnabled"
    static let recentPinnedDaysKey = "synara.settings.recentPinnedDays"
    static let minRecentPinnedDays = 1
    static let maxRecentPinnedDays = 14
    static let defaultRecentPinnedDays = 7

    static func clampDays(_ value: Int) -> Int {
        min(maxRecentPinnedDays, max(minRecentPinnedDays, value))
    }

    static func recentPinnedEnabled(in settings: SettingsStoring) -> Bool {
        settings.bool(for: recentPinnedEnabledKey)
    }

    static func recentPinnedDays(in settings: SettingsStoring) -> Int {
        guard let raw = settings.string(for: recentPinnedDaysKey),
              let parsed = Int(raw)
        else {
            return defaultRecentPinnedDays
        }
        return clampDays(parsed)
    }

    static func setRecentPinnedDays(_ days: Int, in settings: SettingsStoring) {
        settings.setString(String(clampDays(days)), for: recentPinnedDaysKey)
    }
}

enum RoomListFavorites {
    struct Partition: Equatable {
        let favorites: [RoomSummary]
        let remaining: [RoomSummary]
    }

    struct Sections: Equatable {
        let favorites: [RoomSummary]
        let channels: [RoomSummary]
        let directs: [RoomSummary]
        let lowPriority: [RoomSummary]
        /// Rows Core places in a folder, by folder id, unsorted. They are in
        /// none of the default sections above.
        var filed: [String: [RoomSummary]] = [:]
    }

    /// Rows per section. Spaces are navigation (the space chips) and get no row,
    /// as on desktop.
    ///
    /// Top section (`favorites`) is a non-destructive lens:
    /// - When `recentPinnedEnabled` is false: pinned (`m.favourite`) rooms only,
    ///   ordered by `sortOrder`.
    /// - When `recentPinnedEnabled` is true: pinned rooms first (ordered by
    ///   `sortOrder`), followed by unpinned joined rooms with activity within
    ///   `recentPinnedDays` (1–14 days), excluding `m.lowpriority` rooms,
    ///   ordered by `.recent`. Unread rooms outside the window are not included
    ///   unless pinned.
    ///
    /// Directory sections (`filed`, `channels`, `directs`, `lowPriority`) retain
    /// all rooms including pinned and recent rooms so a room never leaves its
    /// folder or home section (at most two appearances total).
    static func sections(
        from rooms: [RoomSummary],
        folders: [RoomFolderSection] = [],
        recentPinnedEnabled: Bool = false,
        recentPinnedDays: Int = RoomListSettings.defaultRecentPinnedDays,
        sortOrder: RoomListSortOrder = .recent,
        now: Date = Date()
    ) -> Sections {
        let knownFolderIDs = Set(folders.map(\.id))
        var pinned: [RoomSummary] = []
        var pinnedIDs: Set<String> = []
        var filed: [String: [RoomSummary]] = [:]
        var remaining: [RoomSummary] = []
        var nonSpaceRooms: [RoomSummary] = []

        for room in rooms where room.kind != .space {
            nonSpaceRooms.append(room)
            if room.membership == .joined && room.isFavorite {
                pinned.append(room)
                pinnedIDs.insert(room.id)
            }
            switch RoomListFolders.placement(of: room) {
            case .folder(let folderID) where knownFolderIDs.contains(folderID):
                filed[folderID, default: []].append(room)
            case .favorites, .folder, .default:
                remaining.append(room)
            }
        }

        let sortedPinned = sorted(pinned, order: sortOrder)
        let topRooms: [RoomSummary]
        if recentPinnedEnabled {
            let days = RoomListSettings.clampDays(recentPinnedDays)
            let nowMs = Int64((now.timeIntervalSince1970 * 1000.0).rounded())
            let cutoffMs = nowMs - Int64(days) * 86_400_000
            let unpinnedRecent = nonSpaceRooms.filter { room in
                let activityMs = Int64((room.lastActivityAt.timeIntervalSince1970 * 1000.0).rounded())
                return room.membership == .joined
                    && pinnedIDs.contains(room.id) == false
                    && room.isLowPriority == false
                    && activityMs > 0
                    && activityMs >= cutoffMs
            }
            topRooms = sortedPinned + sorted(unpinnedRecent, order: .recent)
        } else {
            topRooms = sortedPinned
        }

        let lowPriority = remaining.filter { $0.membership == .joined && $0.isLowPriority }
        let rest = remaining.filter { $0.membership != .joined || $0.isLowPriority == false }
        return Sections(
            favorites: topRooms,
            channels: rest.filter { $0.kind == .room },
            directs: rest.filter { $0.kind == .directMessage },
            lowPriority: lowPriority,
            filed: filed
        )
    }

    static func partition(from rooms: [RoomSummary]) -> Partition {
        Partition(
            favorites: rooms.filter { $0.membership == .joined && $0.isFavorite },
            remaining: rooms.filter { $0.membership != .joined || $0.isFavorite == false }
        )
    }

    /// Core owns section ordering and name normalization
    /// (`room_list::presentation::order_room_ids`), shared with desktop.
    /// Pending invites lead their section, as in `RoomListScopeFilter`:
    /// stripped invite state usually has no timestamp, so recency order
    /// would otherwise bury them at the end.
    static func sorted(_ rooms: [RoomSummary], order: RoomListSortOrder) -> [RoomSummary] {
        let byID = Dictionary(rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = orderRoomIds(
            rooms: rooms.map(Self.orderInput),
            order: order == .name ? .name : .recent
        )
        let ordered = ids.compactMap { byID[$0] }
        return ordered.filter { $0.membership == .invited } + ordered.filter { $0.membership != .invited }
    }

    static func orderInput(_ room: RoomSummary) -> RoomOrderInput {
        // `.distantPast` (and anything before 1970) means the SDK has no
        // latest-event time; Core sorts those rooms last.
        let seconds = room.lastActivityAt.timeIntervalSince1970
        let milliseconds = seconds > 0 ? UInt64(seconds * 1000) : nil
        return RoomOrderInput(
            roomId: room.id,
            name: room.name,
            lastActivityMs: milliseconds,
            isLowPriority: room.isLowPriority
        )
    }
}

/// One user room folder as the room list shows it, from Core's room-list
/// snapshot (`RoomListSnapshotDto.folders`, `docs/design/room-folders.md`).
/// Core already applied the section rule: `roomIDs` holds the folder's rooms
/// that show in it (joined, listed, not DMs or spaces, favorites excluded),
/// and the orders and unread rollup are over those rooms.
struct RoomFolderSection: Identifiable, Equatable {
    let id: String
    let name: String
    let roomIDs: [String]
    let recentOrder: [String]
    let nameOrder: [String]
    let unreadHighlight: Int
    let unreadTotal: Int
    let unreadRoomIDs: [String]

    init(
        id: String,
        name: String,
        roomIDs: [String] = [],
        recentOrder: [String]? = nil,
        nameOrder: [String]? = nil,
        unreadHighlight: Int = 0,
        unreadTotal: Int = 0,
        unreadRoomIDs: [String] = []
    ) {
        self.id = id
        self.name = name
        self.roomIDs = roomIDs
        self.recentOrder = recentOrder ?? roomIDs
        self.nameOrder = nameOrder ?? roomIDs
        self.unreadHighlight = unreadHighlight
        self.unreadTotal = unreadTotal
        self.unreadRoomIDs = unreadRoomIDs
    }

    init(_ dto: RoomFolderSectionDto) {
        self.init(
            id: dto.id,
            name: dto.name,
            roomIDs: dto.roomIds,
            recentOrder: dto.recentOrder,
            nameOrder: dto.nameOrder,
            unreadHighlight: Int(dto.unreadHighlight),
            unreadTotal: Int(dto.unreadTotal),
            unreadRoomIDs: dto.unreadRoomIds
        )
    }
}

/// Room folder sections of the Rooms list. Core decides which rooms belong
/// to a folder and their orders; this only picks the rows the open view
/// lists and which folders show.
enum RoomListFolders {
    /// Unread of a folder section, for its header while collapsed.
    struct Unread: Equatable {
        let highlight: Int
        let total: Int

        static let none = Unread(highlight: 0, total: 0)

        var hasUnread: Bool { highlight > 0 || total > 0 }
    }

    struct Section: Identifiable, Equatable {
        let folder: RoomFolderSection
        /// Position among all folders (display order), for Move up / Move down.
        let index: Int
        let folderCount: Int
        /// The rows this view lists, in the list's sort order.
        let rooms: [RoomSummary]
        let unread: Unread

        var id: String { folder.id }
        var key: String { RoomListSectionKey.folder(folder.id) }
    }

    /// Core's section rule (`room_section_placement`), shared with desktop.
    static func placement(of room: RoomSummary) -> RoomSectionPlacement {
        roomSectionPlacement(input: RoomSectionInput(
            isJoined: room.membership == .joined,
            isDirect: room.kind == .directMessage,
            isSpace: room.kind == .space,
            isFavorite: room.isFavorite,
            folderId: room.folderID
        ))
    }

    /// Core files joined rooms that are neither DMs nor spaces; favorites
    /// too. Gates the "Move to folder" menu.
    static func canFile(_ room: RoomSummary) -> Bool {
        room.membership == .joined && room.kind == .room
    }

    /// One section per folder, in folder order.
    ///
    /// - `filed`: the rows of this view (space and filter chip applied) that
    ///   Core places in each folder (`RoomListFavorites.Sections.filed`).
    /// - `isFiltered`: a filter chip other than All, or a search, is active.
    ///   A folder with no matching rows is then hidden, like any section.
    /// - Otherwise a folder with no rows here shows (as "No rooms"): always
    ///   with no space selected; in a space only when the folder holds no
    ///   rooms anywhere, so a new folder is visible (desktop's rule).
    static func sections(
        folders: [RoomFolderSection],
        filed: [String: [RoomSummary]],
        order: RoomListSortOrder,
        selectedSpaceID: String?,
        isFiltered: Bool
    ) -> [Section] {
        folders.enumerated().compactMap { index, folder in
            let rows = filed[folder.id] ?? []
            if rows.isEmpty {
                if isFiltered {
                    return nil
                }
                if selectedSpaceID != nil, folder.roomIDs.isEmpty == false {
                    return nil
                }
            }
            return Section(
                folder: folder,
                index: index,
                folderCount: folders.count,
                rooms: ordered(rows, in: folder, order: order),
                unread: unread(of: folder, rows: rows)
            )
        }
    }

    /// Core's Recent or Name order for the folder (the list's shared sort).
    /// A row Core did not order (none expected) follows, in Core's general
    /// order.
    static func ordered(_ rows: [RoomSummary], in folder: RoomFolderSection, order: RoomListSortOrder) -> [RoomSummary] {
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = order == .name ? folder.nameOrder : folder.recentOrder
        let ordered = ids.compactMap { byID[$0] }
        guard ordered.count < byID.count else {
            return ordered
        }
        let placed = Set(ordered.map(\.id))
        return ordered + RoomListFavorites.sorted(rows.filter { placed.contains($0.id) == false }, order: order)
    }

    /// Core's rollup when the section lists every room of the folder;
    /// otherwise (a space or a filter shows some of them) the same rooms'
    /// counts over the rows shown. Which rooms carry attention (muted rooms
    /// none) is Core's `unreadRoomIDs` in both cases.
    static func unread(of folder: RoomFolderSection, rows: [RoomSummary]) -> Unread {
        let shown = Set(rows.map(\.id))
        if shown == Set(folder.roomIDs) {
            return Unread(highlight: folder.unreadHighlight, total: folder.unreadTotal)
        }
        let attention = Set(folder.unreadRoomIDs)
        var highlight = 0
        var total = 0
        for row in rows where attention.contains(row.id) {
            highlight += row.highlightCount
            total += max(row.unreadBadgeCount, row.highlightCount)
        }
        return Unread(highlight: highlight, total: total)
    }
}

enum RoomActivityTimestamp {
    static func resolve(latest: Date?, previous: Date?) -> Date {
        switch (latest, previous) {
        case let (latest?, previous?):
            return max(latest, previous)
        case let (latest?, nil):
            return latest
        case let (nil, previous?):
            return previous
        case (nil, nil):
            return .distantPast
        }
    }
}

enum RoomListState: Equatable {
    case idle
    case loading
    case empty
    case failed(String)
    case loaded([RoomSummary])
}

protocol RoomListServicing: AnyObject {
    func loadRooms() async -> RoomListState
    func roomUpdates() -> AsyncStream<RoomListState>
    func roomDisplayName(roomID: String) -> String?
    func isAgentRoom(roomID: String) -> Bool
    func hasUnreadMessages(roomID: String) -> Bool
    /// The last listed summary of a room, if the list has it.
    func roomSummary(roomID: String) -> RoomSummary?
    /// The room folders of the last room-list snapshot (Core's
    /// `RoomListSnapshotDto.folders`), in display order. Read with each
    /// delivered state: a rename changes no room row, so the state alone
    /// can be unchanged.
    func roomFolderSections() -> [RoomFolderSection]
    func clearCache()
}

extension RoomListServicing {
    func roomUpdates() -> AsyncStream<RoomListState> {
        AsyncStream { continuation in
            let task = Task {
                continuation.yield(await loadRooms())
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func roomDisplayName(roomID: String) -> String? {
        nil
    }

    func isAgentRoom(roomID: String) -> Bool {
        false
    }

    func hasUnreadMessages(roomID: String) -> Bool {
        false
    }

    func roomSummary(roomID: String) -> RoomSummary? {
        nil
    }

    func roomFolderSections() -> [RoomFolderSection] {
        []
    }
}

enum RoomDisplayNameLookup {
    static func names(from state: RoomListState) -> [String: String] {
        guard case .loaded(let rooms) = state else {
            return [:]
        }

        return Dictionary(uniqueKeysWithValues: rooms.map { ($0.id, $0.name) })
    }

    static func resolve(roomID: String, names: [String: String]) -> String {
        guard roomID.isEmpty == false else {
            return String(localized: "Unknown room")
        }

        return names[roomID] ?? roomID
    }
}

enum RoomMembershipError: LocalizedError, Equatable {
    case signedOut
    case failed

    var errorDescription: String? {
        switch self {
        case .signedOut:
            return String(localized: "Sign in before changing room membership.")
        case .failed:
            return String(localized: "Could not update the room invite. Try again.")
        }
    }
}

protocol RoomMembershipServicing: AnyObject {
    func acceptInvite(roomID: String) async throws
    func rejectInvite(roomID: String) async throws
}

enum RoomListFixtures {
    private static let baseTimestamp: TimeInterval = 1_700_000_000

    static var now: Date {
        Date(timeIntervalSince1970: baseTimestamp)
    }

    static func pendingAgentApprovalCard(title: String = "Deploy approval required") -> SynaraAgentCard {
        try! SynaraAgentCard(
            title: title,
            status: "pending",
            summary: "Review the proposed deployment before it runs.",
            actions: [
                try! SynaraAgentCardAction(
                    id: "approve-deploy",
                    title: "Approve",
                    kind: "approve",
                    prompt: "approve"
                ),
                try! SynaraAgentCardAction(
                    id: "reject-deploy",
                    title: "Reject",
                    kind: "reject",
                    prompt: "reject"
                )
            ]
        )
    }

    static func small() -> [RoomSummary] {
        [
            RoomSummary(
                id: "!general:matrix.org",
                name: "General",
                lastMessagePreview: "Kai: Project update looks good",
                unreadCount: 7,
                hasHighlight: false,
                kind: .room,
                membership: .joined,
                lastActivityAt: now.addingTimeInterval(120),
                parentSpaces: [SpaceSummary(id: "!workspace:matrix.org", name: "Workspace")]
            ),
            RoomSummary(
                id: "!project:matrix.org",
                name: "Product",
                lastMessagePreview: "Mina: Here's the latest spec",
                unreadCount: 3,
                hasHighlight: true,
                kind: .room,
                membership: .joined,
                lastActivityAt: now.addingTimeInterval(60),
                parentSpaces: [SpaceSummary(id: "!workspace:matrix.org", name: "Workspace")]
            ),
            RoomSummary(
                id: "!design:matrix.org",
                name: "Design",
                lastMessagePreview: "You: Figma file updated",
                unreadCount: 0,
                hasHighlight: false,
                kind: .room,
                membership: .joined,
                lastActivityAt: now.addingTimeInterval(-180),
                parentSpaces: [SpaceSummary(id: "!workspace:matrix.org", name: "Workspace")]
            ),
            RoomSummary(
                id: "!security:matrix.org",
                name: "Security",
                lastMessagePreview: "Ravi: Please review the audit",
                unreadCount: 2,
                hasHighlight: false,
                kind: .room,
                membership: .joined,
                lastActivityAt: now.addingTimeInterval(-780),
                parentSpaces: [SpaceSummary(id: "!ops:matrix.org", name: "Ops")]
            ),
            RoomSummary(
                id: "!agent-workflows:matrix.org",
                name: "Agent Workflows",
                lastMessagePreview: "Agent: Deploy approval required",
                unreadCount: 1,
                hasHighlight: false,
                kind: .room,
                membership: .joined,
                lastActivityAt: now.addingTimeInterval(-1_200),
                parentSpaces: [SpaceSummary(id: "!ops:matrix.org", name: "Ops")],
                hasAgentActivity: true,
                latestAgentCard: RoomListFixtures.pendingAgentApprovalCard(),
                latestAgentCardEventID: "$agent-deploy-approval:matrix.org"
            ),
            RoomSummary(
                id: "!security-agent:matrix.org",
                name: "Security Agent",
                lastMessagePreview: "Agent: Access review required",
                unreadCount: 1,
                hasHighlight: false,
                kind: .room,
                membership: .joined,
                lastActivityAt: now.addingTimeInterval(-900),
                parentSpaces: [SpaceSummary(id: "!ops:matrix.org", name: "Ops")],
                hasAgentActivity: true,
                latestAgentCard: RoomListFixtures.pendingAgentApprovalCard(title: "Access review required"),
                latestAgentCardEventID: "$agent-access-approval:matrix.org"
            ),
            RoomSummary(
                id: "!alice:matrix.org",
                name: "Alice",
                lastMessagePreview: "See you soon",
                unreadCount: 0,
                hasHighlight: false,
                kind: .directMessage,
                membership: .joined,
                lastActivityAt: now
            ),
            RoomSummary(
                id: "!mina:matrix.org",
                name: "Mina",
                lastMessagePreview: "You: Sounds good!",
                unreadCount: 1,
                hasHighlight: false,
                kind: .directMessage,
                membership: .joined,
                lastActivityAt: now.addingTimeInterval(-300),
                directUserId: "@mina:matrix.org"
            )
        ]
    }

    /// A varied, realistically named list of 60+ rooms for visual review:
    /// mixed DMs, spaces, unread counts, mentions, favorites, agent rooms and
    /// a pending approval, so density and state cues read as they do in use.
    static func review() -> [RoomSummary] {
        let workspace = SpaceSummary(id: "!workspace:matrix.org", name: "Workspace")
        let ops = SpaceSummary(id: "!ops:matrix.org", name: "Ops")
        let community = SpaceSummary(id: "!community:matrix.org", name: "Community")
        let rooms: [(String, String, RoomSummary.RoomKind, [SpaceSummary])] = [
            ("Release Train", "Noor: RC2 is tagged, smoke tests running", .room, [workspace]),
            ("Priya Raman", "Can you look at the migration PR today?", .directMessage, []),
            ("Infra On-call", "PagerDuty: disk usage above 85% on db-2", .room, [ops]),
            ("Design Critique", "Lena: Updated the empty states, see thread", .room, [workspace]),
            ("Tomás", "You: Thanks, merged", .directMessage, []),
            ("Matrix Spec", "Discussion of MSC4186 sliding sync timeouts", .room, [community]),
            ("Mobile", "Kai: TestFlight build 412 is up", .room, [workspace]),
            ("Hiro Tanaka", "Photo", .directMessage, []),
            ("Billing", "Stripe webhook retries look normal again", .room, [ops]),
            ("Rust SDK", "Ivan: bumped matrix-sdk to 0.19.1", .room, [community]),
            ("Ada Okafor", "Sounds good, talk tomorrow", .directMessage, []),
            ("Security Reviews", "Ravi: Please review the key backup audit", .room, [ops]),
            ("Docs", "You: Fixed the broken links in the guide", .room, [workspace]),
            ("Frontend", "Mei: The virtual list fix landed", .room, [workspace]),
            ("Coffee Chat", "Anyone in the office Friday?", .room, []),
            ("Sam Whitfield", "Voice message", .directMessage, []),
            ("Incident 2026-10-27", "Postmortem draft is in the notes", .room, [ops]),
            ("Self-hosting", "Synapse 1.140 upgrade went fine", .room, [community]),
            ("Growth", "Weekly numbers attached", .room, [workspace]),
            ("Lena Fischer", "You: I'll send the file tonight", .directMessage, []),
            ("Accessibility", "VoiceOver order on the composer is fixed", .room, [workspace]),
            ("Bridges", "Signal bridge reconnected", .room, [community]),
            ("Hiring", "Two new candidates for the backend role", .room, [workspace]),
            ("Marco Bellini", "Ok!", .directMessage, []),
            ("Observability", "Grafana dashboard for push latency is live", .room, [ops]),
            ("Book Club", "Next pick: The Dispossessed", .room, []),
            ("Localization", "French strings updated", .room, [community]),
            ("Noor Haddad", "Running 5 min late", .directMessage, []),
            ("QA", "Regression pass done on 2.4.0-rc1", .room, [workspace]),
            ("Element Interop", "Threads render the same on both clients now", .room, [community]),
            ("Push Notifications", "APNs token rotation tested", .room, [ops]),
            ("Ivan Petrov", "You: See you at the meetup", .directMessage, []),
            ("Random", "lol", .room, []),
            ("Data Platform", "Nightly export finished in 14 min", .room, [ops]),
            ("Household Operations Project - Home Management", "Q1 roadmap draft shared", .room, [workspace]),
            ("Mei Lin", "Sticker", .directMessage, []),
            ("Encryption", "Cross-signing reset flow reviewed", .room, [community]),
            ("Support", "3 tickets waiting for triage", .room, [ops]),
            ("Photography", "Shot this at the coast this weekend", .room, []),
            ("Kai Andersen", "Did the build pass?", .directMessage, []),
            ("Legal", "AGPL notice wording approved", .room, [workspace]),
            ("Networking", "IPv6 on the edge nodes is enabled", .room, [ops]),
            ("Plants", "My monstera has a new leaf", .room, []),
            ("Ravi Kumar", "You: Thanks for the review", .directMessage, []),
            ("Website", "Landing page copy feedback", .room, [workspace]),
            ("Gaming", "Anyone up for a match tonight?", .room, []),
            ("Archive 2025", "This room is read-only", .room, [workspace]),
            ("Elena Ruiz", "Happy birthday!", .directMessage, []),
            ("Hackathon", "Teams are posted", .room, [community]),
            ("Running Club", "Saturday 8am, usual spot", .room, []),
        ]

        var summaries = small()
        summaries[0] = RoomSummary(
            id: summaries[0].id,
            name: summaries[0].name,
            lastMessagePreview: summaries[0].lastMessagePreview,
            unreadCount: summaries[0].unreadCount,
            hasHighlight: summaries[0].hasHighlight,
            kind: summaries[0].kind,
            membership: summaries[0].membership,
            lastActivityAt: summaries[0].lastActivityAt,
            parentSpaces: summaries[0].parentSpaces,
            isFavorite: true
        )
        for (index, room) in rooms.enumerated() {
            summaries.append(
                RoomSummary(
                    id: "!review-\(index):matrix.org",
                    name: room.0,
                    lastMessagePreview: room.1,
                    unreadCount: index < 14 ? [3, 1, 12, 0, 2, 0, 5][index % 7] : 0,
                    hasHighlight: index == 1 || index == 9,
                    kind: room.2,
                    membership: .joined,
                    lastActivityAt: now.addingTimeInterval(TimeInterval(-1_500 - index * 2_700)),
                    parentSpaces: room.3,
                    hasAgentActivity: index == 2 || index == 17,
                    isFavorite: index == 3 || index == 7,
                    directUserId: room.2 == .directMessage ? reviewPeerID(room.0) : nil,
                    isEncrypted: room.2 == .directMessage || index % 3 == 0,
                    // One muted room with unread messages, one read.
                    notificationMode: index == 8 || index == 20 ? .mute : .default
                )
            )
        }
        return summaries
    }

    static func reviewPeerID(_ name: String) -> String {
        let localpart = name.split(separator: " ").first.map(String.init)?.lowercased() ?? "peer"
        return "@\(localpart.folding(options: .diacriticInsensitive, locale: nil)):example.org"
    }

    /// Presence for some review-fixture peers; the rest stay unknown.
    static func reviewPresence() -> [String: SharedCorePresence] {
        let states: [(String, String)] = [
            ("Priya Raman", "online"), ("Tomás", "offline"), ("Hiro Tanaka", "online"),
            ("Sam Whitfield", "unavailable"), ("Lena Fischer", "online"), ("Marco Bellini", "offline"),
        ]
        var presence: [String: SharedCorePresence] = [:]
        for (name, state) in states {
            let userID = reviewPeerID(name)
            presence[userID] = SharedCorePresenceLive.presence(
                userId: userID,
                state: state,
                currentlyActive: state == "online",
                statusMsg: nil
            )
        }
        return presence
    }

    static func large(count: Int = 1_000) -> [RoomSummary] {
        var rooms: [RoomSummary] = []
        rooms.reserveCapacity(count)

        for index in 0..<count {
            let kind: RoomSummary.RoomKind = index % 5 == 0 ? .directMessage : .room
            let room = RoomSummary(
                id: "!room-\(index):matrix.org",
                name: "Room \(index)",
                lastMessagePreview: "Message \(index)",
                unreadCount: index % 7,
                hasHighlight: index % 23 == 0,
                kind: kind,
                membership: .joined,
                lastActivityAt: now.addingTimeInterval(TimeInterval(-index)),
                parentSpaces: kind == .room && index % 4 == 0 ? [SpaceSummary(id: "!space-\(index % 3):matrix.org", name: "Space \(index % 3)")] : []
            )
            rooms.append(room)
        }

        return rooms
    }

    static func sorted(_ rooms: [RoomSummary]) -> [RoomSummary] {
        rooms.sorted { lhs, rhs in
            if lhs.hasHighlight != rhs.hasHighlight {
                return lhs.hasHighlight
            }
            if lhs.hasUnreadActivity != rhs.hasUnreadActivity {
                return lhs.hasUnreadActivity
            }
            if lhs.unreadCount != rhs.unreadCount {
                return lhs.unreadCount > rhs.unreadCount
            }
            return lhs.lastActivityAt > rhs.lastActivityAt
        }
    }
}

struct BadgeUnreadSource: Equatable {
    let total: Int
    let highlight: Int?

    init(total: Int, highlight: Int? = nil) {
        self.total = total
        self.highlight = highlight
    }
}

struct NotificationSummaryInput: Equatable {
    let unreadCounts: [BadgeUnreadSource]
    let laterActiveCount: Int
    let inviteCount: Int
    let agentApprovalCount: Int

    init(
        unreadCounts: [BadgeUnreadSource],
        laterActiveCount: Int = 0,
        inviteCount: Int = 0,
        agentApprovalCount: Int = 0
    ) {
        self.unreadCounts = unreadCounts
        self.laterActiveCount = laterActiveCount
        self.inviteCount = inviteCount
        self.agentApprovalCount = agentApprovalCount
    }
}

enum NotificationBadgeSummary {
    private static func clampCount(_ value: Int) -> Int {
        max(0, value)
    }

    /// Core owns the badge rule (`room_list::presentation::summarize_badges`):
    /// a room with mentions adds its mention count, any other room its total.
    static func summarizeNotifications(_ input: NotificationSummaryInput) -> SynaraNotificationSummary? {
        let summary = summarizeBadges(input: BadgeSummaryInput(
            unread: input.unreadCounts.map { source in
                RoomBadgeSource(
                    total: UInt64(clampCount(source.total)),
                    highlight: source.highlight.map { UInt64(clampCount($0)) }
                )
            },
            laterActiveCount: UInt64(clampCount(input.laterActiveCount)),
            inviteCount: UInt64(clampCount(input.inviteCount)),
            agentApprovalCount: UInt64(clampCount(input.agentApprovalCount))
        ))
        return try? SynaraNotificationSummary(
            appBadgeCount: Int(clamping: summary.appBadgeCount),
            inboxBadgeCount: Int(clamping: summary.inboxBadgeCount),
            laterActiveCount: Int(clamping: summary.laterActiveCount),
            inviteCount: Int(clamping: summary.inviteCount),
            agentApprovalCount: Int(clamping: summary.agentApprovalCount),
            highlightCount: Int(clamping: summary.highlightCount),
            unreadCount: Int(clamping: summary.unreadCount)
        )
    }

    static func unreadSources(from rooms: [RoomSummary]) -> [BadgeUnreadSource] {
        rooms.map { room in
            if room.hasHighlight {
                return BadgeUnreadSource(total: room.unreadCount, highlight: 1)
            }
            return BadgeUnreadSource(
                total: room.unreadBadgeCount
            )
        }
    }

    static func inviteCount(from rooms: [RoomSummary]) -> Int {
        rooms.filter { $0.membership == .invited }.count
    }

    static func roomsTabBadgeCount(from rooms: [RoomSummary]) -> Int {
        let joinedRooms = rooms.filter { $0.membership != .invited }
        return summarizeNotifications(
            NotificationSummaryInput(unreadCounts: unreadSources(from: joinedRooms))
        )?.appBadgeCount ?? 0
    }

    /// Later items on the icon: reminders whose due time has arrived and
    /// that are not completed. Undated saved items and future reminders add 0.
    static func dueReminderCount(from items: [SynaraLaterListItem], now: Date = Date()) -> Int {
        let nowMS = Int(now.timeIntervalSince1970 * 1_000)
        return items.filter { item in
            guard item.isCompleted == false, item.completedAt == nil, let dueTs = item.dueTs else {
                return false
            }
            return dueTs <= nowMS
        }.count
    }

    /// Core's app-icon rule (`room_list::presentation::summarize_app_icon_badge`):
    /// 1 per joined, non-space, unmuted room with a mention, marked unread or
    /// unread events that notify, plus 1 per due reminder. Invites and agent
    /// approvals stay on the inbox tab, not the icon.
    static func appIconBadge(from rooms: [RoomSummary], dueReminderCount: Int = 0) -> AppIconBadgeSummary {
        summarizeAppIconBadge(input: AppIconBadgeInput(
            rooms: rooms.map { room in
                AppIconBadgeRoom(
                    roomId: room.id,
                    isJoined: room.membership == .joined,
                    isSpace: room.kind == .space,
                    isMuted: room.isMuted,
                    highlightCount: room.hasHighlight ? 1 : 0,
                    notificationCount: UInt64(clampCount(room.unreadNotificationCount)),
                    markedUnread: room.isMarkedUnread
                )
            },
            dueReminderCount: UInt64(clampCount(dueReminderCount))
        ))
    }

    static func appBadgeCount(from rooms: [RoomSummary], dueReminderCount: Int = 0) -> Int {
        Int(clamping: appIconBadge(from: rooms, dueReminderCount: dueReminderCount).count)
    }

    /// `nil` means the snapshot is not ready; keep the current icon.
    static func appIconBadge(
        roomListState: RoomListState,
        laterItems: [SynaraLaterListItem],
        now: Date = Date()
    ) -> AppIconBadgeSummary? {
        let dueCount = dueReminderCount(from: laterItems, now: now)
        switch roomListState {
        case .loaded(let rooms):
            return appIconBadge(from: rooms, dueReminderCount: dueCount)
        case .empty:
            return appIconBadge(from: [], dueReminderCount: dueCount)
        case .idle, .loading, .failed:
            return nil
        }
    }

    static func appIconBadgeCount(
        roomListState: RoomListState,
        laterItems: [SynaraLaterListItem],
        now: Date = Date()
    ) -> Int? {
        appIconBadge(roomListState: roomListState, laterItems: laterItems, now: now)
            .map { Int(clamping: $0.count) }
    }

    static func notificationsTabBadgeCount(from rooms: [RoomSummary]) -> Int {
        let sections = NotificationsInboxSections.make(from: rooms)
        let agentPendingCount = AgentPendingInbox.pendingApprovals(from: rooms).count
        return sections.mentions.count
            + sections.invites.count
            + sections.unreadRooms.count
            + agentPendingCount
    }
}

struct PendingAgentCardRef: Equatable {
    let eventID: String
    let card: SynaraAgentCard
    let timestamp: Date
}

struct AgentPendingApprovalItem: Identifiable, Equatable {
    let id: String
    let eventID: String
    let roomID: String
    let roomName: String
    let title: String
    let summary: String?
    let status: String?
    let avatarURL: URL?
    let lastActivityAt: Date

    var roomSummary: RoomSummary {
        RoomSummary(
            id: roomID,
            name: roomName,
            lastMessagePreview: summary ?? title,
            unreadCount: 0,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: lastActivityAt,
            avatarURL: avatarURL,
            hasAgentActivity: true,
            latestAgentCard: nil
        )
    }
}

enum AgentPendingInbox {
    static func pendingApprovals(from rooms: [RoomSummary]) -> [AgentPendingApprovalItem] {
        rooms.flatMap { room in
            pendingCardRefs(for: room).compactMap { ref in
                guard ref.card.requiresUserApproval else {
                    return nil
                }

                return AgentPendingApprovalItem(
                    id: "\(room.id)-\(ref.eventID)",
                    eventID: ref.eventID,
                    roomID: room.id,
                    roomName: room.name,
                    title: ref.card.title,
                    summary: ref.card.summary,
                    status: ref.card.status,
                    avatarURL: room.avatarURL,
                    lastActivityAt: ref.timestamp
                )
            }
        }
        .sorted { $0.lastActivityAt > $1.lastActivityAt }
    }

    private static func pendingCardRefs(for room: RoomSummary) -> [PendingAgentCardRef] {
        if room.pendingAgentApprovals.isEmpty == false {
            return room.pendingAgentApprovals
        }

        guard let card = room.latestAgentCard else {
            return []
        }

        let eventID = room.latestAgentCardEventID ?? room.id
        return [PendingAgentCardRef(eventID: eventID, card: card, timestamp: room.lastActivityAt)]
    }
}

struct NotificationsInboxSections: Equatable {
    let mentions: [RoomSummary]
    let invites: [RoomSummary]
    let unreadRooms: [RoomSummary]

    var hasRoomSections: Bool {
        mentions.isEmpty == false || invites.isEmpty == false || unreadRooms.isEmpty == false
    }

    static func isCaughtUp(sections: NotificationsInboxSections, agentPendingCount: Int) -> Bool {
        sections.hasRoomSections == false && agentPendingCount == 0
    }

    static func notificationRooms(from rooms: [RoomSummary]) -> [RoomSummary] {
        rooms.filter { $0.hasUnreadActivity || $0.membership == .invited }
    }

    static func make(from rooms: [RoomSummary]) -> NotificationsInboxSections {
        let invites = rooms.filter { $0.membership == .invited }
        let inviteIDs = Set(invites.map(\.id))
        let mentions = rooms.filter { $0.hasHighlight && inviteIDs.contains($0.id) == false }
        let mentionIDs = Set(mentions.map(\.id))
        let unreadRooms = rooms.filter { room in
            guard inviteIDs.contains(room.id) == false, mentionIDs.contains(room.id) == false else {
                return false
            }
            return room.unreadCount > 0 || room.isMarkedUnread
        }

        return NotificationsInboxSections(
            mentions: mentions,
            invites: invites,
            unreadRooms: unreadRooms
        )
    }
}

struct TabBadgeCounts: Equatable {
    var activity: Int = 0
    var rooms: Int = 0

    static func make(from rooms: [RoomSummary]) -> TabBadgeCounts {
        TabBadgeCounts(
            activity: NotificationBadgeSummary.notificationsTabBadgeCount(from: rooms),
            rooms: NotificationBadgeSummary.roomsTabBadgeCount(from: rooms)
        )
    }
}

struct SpaceChannelGroup: Identifiable, Equatable {
    let space: SpaceSummary
    let rooms: [RoomSummary]

    var id: String { space.id }
}

/// "In a call" for direct-message rows. The room list reads the peers'
/// MSC4426 status once per change of this set (or pull to refresh) and
/// passes the result to its rows; rows never read status themselves.
enum RoomListPeerCallStatus {
    struct Key: Equatable {
        let peerIDs: [String]
        let generation: UInt64
    }

    /// Sorted, unique peers of direct rooms without a live room call chip.
    static func peerIDs(in rooms: [RoomSummary]) -> [String] {
        Set(rooms.compactMap(peerID(for:))).sorted()
    }

    static func isInCall(_ room: RoomSummary, peersInCall: Set<String>) -> Bool {
        guard let peerID = peerID(for: room) else {
            return false
        }
        return peersInCall.contains(peerID)
    }

    private static func peerID(for room: RoomSummary) -> String? {
        guard room.kind == .directMessage,
              room.hasActiveCall == false,
              let peerID = room.directUserId,
              peerID.isEmpty == false
        else {
            return nil
        }
        return peerID
    }
}

/// A direct-message peer's presence for the room list's dot, read from Core's
/// `matrix_presence_snapshot` (wave 3). Unknown presence has no case: the
/// row draws no dot rather than guessing.
enum RoomListPeerPresence: Equatable {
    case online
    case away
    case offline

    /// What the row's accessibility label says after the name.
    var label: String {
        switch self {
        case .online:
            return String(localized: "Online")
        case .away:
            return String(localized: "Away")
        case .offline:
            return String(localized: "Offline")
        }
    }

    struct Key: Equatable {
        let peerIDs: [String]
        let generation: UInt64
    }

    /// Sorted, unique peers of joined direct rooms.
    static func peerIDs(in rooms: [RoomSummary]) -> [String] {
        Set(rooms.compactMap(peerID(for:))).sorted()
    }

    static func peerID(for room: RoomSummary) -> String? {
        guard room.kind == .directMessage,
              room.membership == .joined,
              let peerID = room.directUserId,
              peerID.isEmpty == false
        else {
            return nil
        }
        return peerID
    }

    /// `online` (or currently active) is online, `unavailable` is away and
    /// `offline` is offline; anything else, or no snapshot, is unknown.
    static func presence(from snapshot: SharedCorePresence?) -> RoomListPeerPresence? {
        guard let snapshot else {
            return nil
        }
        switch snapshot.state.lowercased() {
        case "online":
            return .online
        case "unavailable":
            return .away
        case "offline":
            return .offline
        default:
            return snapshot.currentlyActive ? .online : nil
        }
    }
}

enum RoomListSpaceGrouping {
    static func unreadCountsBySpaceID(from rooms: [RoomSummary]) -> [String: Int] {
        var counts: [String: Int] = [:]

        for room in rooms where room.membership != .invited {
            for space in room.parentSpaces {
                counts[space.id, default: 0] += room.unreadBadgeCount
            }
        }

        return counts
    }

    static func spaceChannelGroups(from channelRooms: [RoomSummary]) -> [SpaceChannelGroup] {
        var groupedRooms: [String: [RoomSummary]] = [:]
        var spacesByID: [String: SpaceSummary] = [:]

        for room in channelRooms {
            guard let space = room.primaryParentSpace else {
                continue
            }

            groupedRooms[space.id, default: []].append(room)
            spacesByID[space.id] = space
        }

        return groupedRooms
            .compactMap { spaceID, rooms in
                guard let space = spacesByID[spaceID] else {
                    return nil
                }

                return SpaceChannelGroup(space: space, rooms: rooms)
            }
            .sorted { $0.space.name.localizedCaseInsensitiveCompare($1.space.name) == .orderedAscending }
    }

    static func ungroupedChannelRooms(from channelRooms: [RoomSummary]) -> [RoomSummary] {
        channelRooms.filter { $0.primaryParentSpace == nil }
    }

    static func selectedSpaceName(
        in spaces: [SpaceSummary],
        selectedSpaceID: String?
    ) -> String? {
        guard let selectedSpaceID else {
            return nil
        }

        return spaces.first(where: { $0.id == selectedSpaceID })?.name
    }
}

enum RoomListScopeFilter {
    enum Kind: Equatable {
        case all
        case unread
        case mentions
        case agents
    }

    static func apply(_ filter: Kind, to rooms: [RoomSummary]) -> [RoomSummary] {
        switch filter {
        case .all:
            return rooms
        case .unread:
            return rooms.filter(\.hasUnreadActivity)
        case .mentions:
            return rooms.filter(\.hasHighlight)
        case .agents:
            return rooms.filter(\.isAgentRoom)
        }
    }

    static func filteredRooms(
        from rooms: [RoomSummary],
        filter: Kind,
        selectedSpaceID: String?,
        searchQuery: String
    ) -> [RoomSummary] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let invitedRooms = rooms.filter { $0.membership == .invited }
        var scopedRooms = rooms.filter { $0.membership != .invited }

        if let selectedSpaceID {
            scopedRooms = scopedRooms.filter { room in
                room.parentSpaces.contains(where: { $0.id == selectedSpaceID })
            }
        }

        scopedRooms = apply(filter, to: scopedRooms)
        let filtered = RoomListSearchFilter.mergeInvitedRooms(invitedRooms, into: scopedRooms)

        guard query.isEmpty == false else {
            return filtered
        }

        return RoomListSearchFilter.applySearchQuery(query, to: filtered, invitedRooms: invitedRooms)
    }
}

enum RoomListSearchFilter {
    static func roomMatchesQuery(_ room: RoomSummary, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            return true
        }

        return room.name.localizedStandardContains(trimmed)
            || room.lastMessagePreview.localizedStandardContains(trimmed)
    }

    static func mergeInvitedRooms(_ invitedRooms: [RoomSummary], into rooms: [RoomSummary]) -> [RoomSummary] {
        guard invitedRooms.isEmpty == false else {
            return rooms
        }

        let existingIDs = Set(rooms.map(\.id))
        let missingInvites = invitedRooms.filter { existingIDs.contains($0.id) == false }
        return missingInvites + rooms
    }

    static func applySearchQuery(
        _ query: String,
        to rooms: [RoomSummary],
        invitedRooms: [RoomSummary]
    ) -> [RoomSummary] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            return rooms
        }

        let filtered = rooms.filter { roomMatchesQuery($0, query: trimmed) }
        let matchingInvites = invitedRooms.filter { roomMatchesQuery($0, query: trimmed) }
        return mergeInvitedRooms(matchingInvites, into: filtered.filter { $0.membership != .invited })
    }
}

final class PlaceholderRoomListService: RoomListServicing {
    private var cachedRooms: [RoomSummary] = RoomListFixtures.small()

    func loadRooms() async -> RoomListState {
        cachedRooms.isEmpty ? .empty : .loaded(RoomListFixtures.sorted(cachedRooms))
    }

    func roomDisplayName(roomID: String) -> String? {
        cachedRooms.first { $0.id == roomID }?.name
    }

    func isAgentRoom(roomID: String) -> Bool {
        cachedRooms.first { $0.id == roomID }?.isAgentRoom ?? false
    }

    func hasUnreadMessages(roomID: String) -> Bool {
        cachedRooms.first { $0.id == roomID }?.hasUnreadActivity ?? false
    }

    func roomSummary(roomID: String) -> RoomSummary? {
        cachedRooms.first { $0.id == roomID }
    }

    func clearCache() {
        cachedRooms = []
    }
}

final class MockRoomMembershipService: RoomMembershipServicing {
    private(set) var acceptedRoomIDs: [String] = []
    private(set) var rejectedRoomIDs: [String] = []

    func acceptInvite(roomID: String) async throws {
        acceptedRoomIDs.append(roomID)
    }

    func rejectInvite(roomID: String) async throws {
        rejectedRoomIDs.append(roomID)
    }
}

final class MockRoomListService: RoomListServicing {
    var state: RoomListState
    var updateStates: [RoomListState] = []
    /// Folders for previews and UI tests; the rows carry its filing.
    let folderStore: MockRoomFolderStore?
    private(set) var loadCallCount = 0
    private(set) var clearCallCount = 0

    init(state: RoomListState = .loaded(RoomListFixtures.small()), folderStore: MockRoomFolderStore? = nil) {
        self.state = state
        self.folderStore = folderStore
    }

    func loadRooms() async -> RoomListState {
        loadCallCount += 1
        if case .loaded(let rooms) = state {
            return .loaded(RoomListFixtures.sorted(folderStore?.filing(rooms) ?? rooms))
        }
        return state
    }

    func roomFolderSections() -> [RoomFolderSection] {
        guard let folderStore, case .loaded(let rooms) = state else {
            return []
        }
        return folderStore.sections(rooms: rooms)
    }

    func roomDisplayName(roomID: String) -> String? {
        guard case .loaded(let rooms) = state else {
            return nil
        }

        return rooms.first { $0.id == roomID }?.name
    }

    func isAgentRoom(roomID: String) -> Bool {
        guard case .loaded(let rooms) = state else {
            return false
        }

        return rooms.first { $0.id == roomID }?.isAgentRoom ?? false
    }

    func hasUnreadMessages(roomID: String) -> Bool {
        guard case .loaded(let rooms) = state else {
            return false
        }
        return rooms.first { $0.id == roomID }?.hasUnreadActivity ?? false
    }

    func roomSummary(roomID: String) -> RoomSummary? {
        guard case .loaded(let rooms) = state else {
            return nil
        }
        return rooms.first { $0.id == roomID }
    }

    func roomUpdates() -> AsyncStream<RoomListState> {
        AsyncStream { continuation in
            let task = Task {
                let states: [RoomListState]
                if updateStates.isEmpty {
                    states = [await loadRooms()]
                } else {
                    states = updateStates
                }

                for state in states {
                    continuation.yield(state)
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func clearCache() {
        clearCallCount += 1
        state = .empty
    }
}

final class MockInviteTransitionService: RoomListServicing, RoomMembershipServicing {
    private var rooms: [RoomSummary]
    private(set) var acceptedRoomIDs: [String] = []
    private(set) var rejectedRoomIDs: [String] = []

    init(rooms: [RoomSummary] = [
        RoomSummary(
            id: "!alerts:matrix.org",
            name: "Alerts",
            lastMessagePreview: "Invited to room",
            unreadCount: 1,
            hasHighlight: true,
            kind: .room,
            membership: .invited,
            lastActivityAt: RoomListFixtures.now
        )
    ]) {
        self.rooms = rooms
    }

    func loadRooms() async -> RoomListState {
        rooms.isEmpty ? .empty : .loaded(RoomListFixtures.sorted(rooms))
    }

    func roomDisplayName(roomID: String) -> String? {
        rooms.first { $0.id == roomID }?.name
    }

    func clearCache() {
        rooms = []
    }

    func acceptInvite(roomID: String) async throws {
        acceptedRoomIDs.append(roomID)
        rooms = rooms.map { room in
            guard room.id == roomID else {
                return room
            }

            return RoomSummary(
                id: room.id,
                name: room.name,
                lastMessagePreview: "Joined room",
                unreadCount: room.unreadCount,
                hasHighlight: room.hasHighlight,
                isMarkedUnread: room.isMarkedUnread,
                kind: room.kind,
                membership: .joined,
                lastActivityAt: Date(),
                parentSpaces: room.parentSpaces,
                avatarURL: room.avatarURL,
                unreadNotificationCount: room.unreadNotificationCount
            )
        }
    }

    func rejectInvite(roomID: String) async throws {
        rejectedRoomIDs.append(roomID)
        rooms.removeAll { $0.id == roomID }
    }
}
