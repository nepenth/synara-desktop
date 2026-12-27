import Combine
import SwiftUI

/// Switches kept so the review-2 density pass is easy to revert.
/// `showsSpaceChipStrip` brings back the second chip row (All spaces / Space…)
/// under the filters; spaces are otherwise reached from the title menu.
enum RoomListChromePolicy {
    static let showsSpaceChipStrip = false
}

struct RoomListView: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(\.synaraCanvasLayout) private var canvasLayout
    @Environment(\.synaraSelectedConversationID) private var selectedConversationID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var state: RoomListState = .idle
    @State private var membershipError: String?
    @State private var searchQuery: String = ProcessInfo.processInfo.environment["SYNARA_UI_TEST_ROOM_SEARCH"] ?? ""
    @State private var selectedFilter: RoomListFilter = .all
    @State private var selectedSpaceID: String?
    @State private var collapsedSections: Set<String> = RoomListSectionCollapse.stored()
    @State private var isRoomManagementSheetPresented = ProcessInfo.processInfo.environment["SYNARA_UI_TEST_ROOM_MANAGEMENT_SHEET"] == "1"
    @State private var loadRoomsTask: Task<Void, Never>?
    @State private var liveUpdates = RoomListLiveUpdates()
    @State private var isSearchPresented = ProcessInfo.processInfo.environment["SYNARA_UI_TEST_ROOM_SEARCH"] != nil
    @State private var roomPendingLeave: RoomSummary?
    @State private var isResettingSession = false
    @State private var sessionRecoveryError: String?
    /// Logging out from the failed-load screen deletes this account's keys
    /// and local data, so it goes through the same confirmation as Settings.
    @StateObject private var signOutConfirmation = SignOutConfirmationModel()
    /// One order for every section (desktop stores one `synara.roomListSort`).
    @State private var sortOrder: RoomListSortOrder = RoomListSortOrder.storedShared()
    /// Direct-message peers whose MSC4426 status says they are in a call.
    @State private var peersInCall: Set<String> = []
    @State private var peerCallStatusGeneration: UInt64 = 0
    /// Direct-message peers' presence from Core; a missing entry is unknown.
    @State private var peerPresence: [String: RoomListPeerPresence] = [:]
    /// The room folders of the last delivered room-list snapshot (Core's
    /// sections, display order). Read with every delivery: a rename changes
    /// no room row.
    @State private var folderSections: [RoomFolderSection] = []
    /// A newer client's folder format is stored: every management action hides.
    @State private var foldersReadOnly = false
    @State private var folderPrompt: RoomFolderPrompt?
    @State private var folderPendingDelete: RoomFolderSection?
    /// A failed folder change from a menu, shown in an alert.
    @State private var folderError: String?
    @FocusState private var isSearchFocused: Bool
    /// "What's New" after an update, once, at the top of the list.
    @ObservedObject private var whatsNew = WhatsNewPresentation.shared
    @ObservedObject private var liveVoice = LiveVoiceService.shared
    /// Incremented on `.synaraSettingsDidChange` so toggling Recent & Pinned
    /// or changing the day window immediately refreshes the room list.
    @State private var settingsRevision = 0
    /// Ticks once per minute while mounted so rooms age out of the Recent window.
    @State private var recentClock = Date()
    private let recentClockTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private struct SectionRoomItem: Identifiable {
        let id: String
        let room: RoomSummary
    }
    @Environment(\.synaraWhatsNewBlocked) private var isWhatsNewBlocked

    var body: some View {
        Group {
            switch state {
            case .idle, .loading:
                VStack(spacing: 0) {
                    roomListChrome(spaces: [], unreadCounts: [:], selectedSpaceTitle: nil, filterBadges: [:])
                    ConnectionStatusChrome()

                    List {
                        Section {
                            SynaraSkeletonList(rowCount: 9)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 3, leading: SynaraSpacing.large, bottom: 3, trailing: SynaraSpacing.large))
                                .listRowBackground(SynaraChrome.roomList)
                        }
                    }
                    .listStyle(.plain)
                    .modifier(RoomListTopMargin())
                    .scrollContentBackground(.hidden)
                    .background(SynaraChrome.roomList)
                    .accessibilityIdentifier("RoomListLoading")
                }
            case .empty:
                VStack(spacing: SynaraSpacing.medium) {
                    HeldConnectionEmptyState(
                        title: String(localized: "No rooms yet"),
                        systemImage: "bubble.left.and.bubble.right",
                        store: environment.connectionStatus,
                        connectedMessage: String(localized: "Join a room or start a direct message."),
                        action: HeldConnectionEmptyState.Action(
                            title: String(localized: "Create or join a room"),
                            identifier: "RoomListEmptyStateButton"
                        ) {
                            isRoomManagementSheetPresented = true
                        }
                    )
                    if isLiveVoiceConfigured {
                        Button {
                            SynaraHaptics.trigger(.lightImpact)
                            environment.router.present(.generalVoice)
                        } label: {
                            Label("Start Live Voice", systemImage: "waveform")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("RoomListEmptyGeneralVoiceButton")
                    }
                }
                .synaraConnectionChrome()
            case .failed(let message):
                VStack(spacing: SynaraSpacing.medium) {
                    SynaraErrorState(title: String(localized: "Could Not Load Rooms"), message: message) {
                        loadRooms(startUpdatesAfterLoad: true)
                    }
                    if isLiveVoiceConfigured {
                        Button {
                            SynaraHaptics.trigger(.lightImpact)
                            environment.router.present(.generalVoice)
                        } label: {
                            Label("Start Live Voice", systemImage: "waveform")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("RoomListFailedGeneralVoiceButton")
                    }
                    // Retry above is the primary action: a load error is often
                    // transient. Signing out wipes, so it asks first.
                    Button("Sign in again") {
                        signOutConfirmation.request(using: environment.sessionCrypto)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isResettingSession)
                    .accessibilityIdentifier("RoomListSignInAgainButton")
                    .signOutConfirmation(
                        signOutConfirmation,
                        confirmIdentifier: "RoomListConfirmSignOutButton"
                    ) {
                        signInAgain($0)
                    }

                    if let sessionRecoveryError {
                        Text(sessionRecoveryError)
                            .font(SynaraTypography.supporting)
                            .foregroundStyle(SynaraColor.criticalText)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("RoomListSessionRecoveryError")
                    }
                }
                .synaraConnectionChrome()
            case .loaded(let rooms):
                let _ = settingsRevision
                let filteredRooms = filteredRooms(from: rooms)
                let recentPinnedEnabled = RoomListSettings.recentPinnedEnabled(in: environment.settings)
                let recentPinnedDays = RoomListSettings.recentPinnedDays(in: environment.settings)
                let sections = RoomListFavorites.sections(
                    from: filteredRooms,
                    folders: folderSections,
                    recentPinnedEnabled: recentPinnedEnabled,
                    recentPinnedDays: recentPinnedDays,
                    sortOrder: sortOrder,
                    now: recentClock
                )
                let folderListSections = RoomListFolders.sections(
                    folders: folderSections,
                    filed: sections.filed,
                    order: sortOrder,
                    selectedSpaceID: selectedSpaceID,
                    isFiltered: selectedFilter != .all
                        || searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                )
                let favoriteRooms = sections.favorites
                let channelRooms = RoomListFavorites.sorted(sections.channels, order: sortOrder)
                let directRooms = RoomListFavorites.sorted(sections.directs, order: sortOrder)
                let lowPriorityRooms = RoomListFavorites.sorted(sections.lowPriority, order: sortOrder)
                let spaces = spaces(from: rooms)
                let spaceUnreadCounts = RoomListSpaceGrouping.unreadCountsBySpaceID(from: rooms)
                let selectedSpaceTitle = RoomListSpaceGrouping.selectedSpaceName(
                    in: spaces,
                    selectedSpaceID: selectedSpaceID
                )
                let spaceChannelGroups = RoomListSpaceGrouping.spaceChannelGroups(from: channelRooms)
                let ungroupedChannelRooms = RoomListSpaceGrouping.ungroupedChannelRooms(from: channelRooms)
                // The first visible section's header gets no top spacing.
                let firstSectionKey = Self.firstSectionKey(
                    hasFavorites: favoriteRooms.isEmpty == false,
                    folderKeys: folderListSections.map(\.key),
                    selectedSpaceID: selectedSpaceTitle != nil ? selectedSpaceID : nil,
                    hasChannels: channelRooms.isEmpty == false,
                    spaceGroups: spaceChannelGroups,
                    hasUngroupedChannels: ungroupedChannelRooms.isEmpty == false,
                    hasDirects: directRooms.isEmpty == false,
                    hasLowPriority: lowPriorityRooms.isEmpty == false
                )
                VStack(spacing: 0) {
                    roomListChrome(
                        spaces: spaces,
                        unreadCounts: spaceUnreadCounts,
                        selectedSpaceTitle: selectedSpaceTitle,
                        filterBadges: filterBadges(from: rooms)
                    )
                    // Under the server name: the connection banner and beam.
                    ConnectionStatusChrome()

                    List {
                        if let whatsNewNotes = whatsNew.pending,
                           isWhatsNewBlocked == false,
                           isRoomManagementSheetPresented == false,
                           searchQuery.isEmpty {
                            WhatsNewCard(
                                notes: whatsNewNotes,
                                onAppear: { whatsNew.cardDidAppear() },
                                onDismiss: { whatsNew.dismiss() }
                            )
                            .listRowInsets(EdgeInsets(
                                top: SynaraSpacing.small,
                                leading: SynaraSpacing.large,
                                bottom: SynaraSpacing.small,
                                trailing: SynaraSpacing.large
                            ))
                            .listRowSeparator(.hidden)
                            .listRowBackground(SynaraChrome.roomList)
                        }

                        if filteredRooms.isEmpty {
                            let isSearchEmpty = searchQuery.isEmpty == false
                            VStack(spacing: SynaraSpacing.medium) {
                                SynaraEmptyState(
                                    title: isSearchEmpty
                                        ? String(localized: "No matching rooms")
                                        : String(localized: "No rooms match this filter"),
                                    systemImage: isSearchEmpty ? "magnifyingglass" : "line.3.horizontal.decrease.circle",
                                    message: isSearchEmpty
                                        ? String(localized: "Try another room name or message preview.")
                                        : String(localized: "Clear your active filter or space selection to see all rooms."),
                                    paintsBackground: false
                                )
                                .fixedSize(horizontal: false, vertical: true)

                                Button(String(localized: "Clear filters")) {
                                    searchQuery = ""
                                    selectedFilter = .all
                                    selectedSpaceID = nil
                                }
                                .buttonStyle(.bordered)
                                .frame(minHeight: SynaraHitTarget.minimum)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, SynaraSpacing.xLarge)
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                            .listRowBackground(SynaraChrome.roomList)
                        }

                        roomSection(
                            RoomListSectionKey.favorites,
                            title: recentPinnedEnabled
                                ? String(localized: "Recent & Pinned")
                                : String(localized: "Pinned"),
                            rooms: favoriteRooms,
                            firstKey: firstSectionKey
                        )

                        ForEach(folderListSections) { folder in
                            folderSection(folder, firstKey: firstSectionKey)
                        }

                        if let selectedSpaceTitle, let selectedSpaceID {
                            roomSection(RoomListSectionKey.space(selectedSpaceID), title: selectedSpaceTitle, rooms: channelRooms, firstKey: firstSectionKey)
                        } else {
                            ForEach(spaceChannelGroups) { group in
                                roomSection(RoomListSectionKey.space(group.space.id), title: group.space.name, rooms: group.rooms, firstKey: firstSectionKey)
                            }

                            roomSection(RoomListSectionKey.channels, title: String(localized: "Rooms"), rooms: ungroupedChannelRooms, firstKey: firstSectionKey)
                        }

                        roomSection(RoomListSectionKey.directs, title: String(localized: "Direct messages"), rooms: directRooms, firstKey: firstSectionKey)
                        roomSection(RoomListSectionKey.lowPriority, title: String(localized: "Low priority"), rooms: lowPriorityRooms, firstKey: firstSectionKey)
                    }
                    .listStyle(.plain)
                    .modifier(RoomListTopMargin())
                    .scrollContentBackground(.hidden)
                    .background(SynaraChrome.roomList)
                    .refreshable {
                        await reloadRoomsForRefresh()
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        Color.clear
                            .frame(height: SynaraTabRootContentReachability.minimumSeparation)
                            .accessibilityHidden(true)
                    }
                    .accessibilityIdentifier("RoomList")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let membershipError {
                HStack(alignment: .center, spacing: SynaraSpacing.small) {
                    SynaraInlineMessage(tone: .critical, message: membershipError)
                        .accessibilityIdentifier("RoomMembershipErrorText")
                    Button("Dismiss") {
                        self.membershipError = nil
                    }
                    .font(SynaraTypography.chipLabel)
                    .foregroundStyle(SynaraColor.primaryText)
                    .frame(minHeight: SynaraHitTarget.minimum)
                    .accessibilityIdentifier("RoomMembershipErrorDismissButton")
                }
                .padding(.horizontal, SynaraSpacing.medium)
                .padding(.vertical, SynaraSpacing.small)
                .background(SynaraColor.secondarySurface)
            }
        }
        .background {
            // The floating tab bar and hidden navigation bar sit above the
            // content plane. Paint that plane through both safe areas so their
            // translucent edges never sample the window's unrelated default.
            SynaraChrome.roomList
                .ignoresSafeArea()
        }
        .navigationTitle("Rooms")
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(NotificationCenter.default.publisher(for: .synaraSettingsDidChange)) { _ in
            settingsRevision &+= 1
            recentClock = Date()
        }
        .onReceive(recentClockTimer) { now in
            if RoomListSettings.recentPinnedEnabled(in: environment.settings) {
                recentClock = now
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                SynaraToolbarIconButton(systemImage: "person.crop.circle", accessibilityLabel: String(localized: "Accounts")) {
                    environment.router.present(.accountSwitcher)
                }
            }
        }
        .sheet(isPresented: $isRoomManagementSheetPresented) {
            RoomManagementSheet { result in
                isRoomManagementSheetPresented = false
                loadRooms()
                environment.router.route(to: .room(id: result.roomID, title: result.name))
            }
        }
        .confirmationDialog(
            "Leave this room?",
            isPresented: Binding(
                get: { roomPendingLeave != nil },
                set: { isPresented in
                    if isPresented == false {
                        roomPendingLeave = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            if let roomPendingLeave {
                Button("Leave Room", role: .destructive) {
                    leaveRoom(roomPendingLeave)
                }
                .accessibilityIdentifier("LeaveRoomConfirm-\(roomPendingLeave.id)")
            }
            Button("Cancel", role: .cancel) {
                roomPendingLeave = nil
            }
        } message: {
            if let roomPendingLeave {
                Text("\(roomPendingLeave.name) will be removed from your joined room list.")
            }
        }
        .sheet(item: $folderPrompt) { prompt in
            RoomFolderNameSheet(prompt: prompt, service: environment.roomFolders) { result in
                switch result {
                case .saved(let snapshot):
                    folderPrompt = nil
                    foldersReadOnly = snapshot.readOnly
                    SynaraHaptics.trigger(.lightImpact)
                    loadRooms(showLoading: false)
                case .readOnly:
                    foldersReadOnly = true
                }
            }
        }
        .confirmationDialog(
            Text("Delete the \(folderPendingDelete?.name ?? "") folder?"),
            isPresented: Binding(
                get: { folderPendingDelete != nil },
                set: { isPresented in
                    if isPresented == false {
                        folderPendingDelete = nil
                    }
                }
            ),
            titleVisibility: .visible,
            presenting: folderPendingDelete
        ) { folder in
            Button("Delete folder", role: .destructive) {
                runFolderChange { try await $0.delete(folderID: folder.id) }
            }
            .accessibilityIdentifier("RoomFolderDeleteConfirm-\(folder.id)")
            Button("Cancel", role: .cancel) {
                folderPendingDelete = nil
            }
        } message: { _ in
            Text("Its rooms go back to Rooms. You stay in every room, and your other devices update too.")
        }
        .alert(
            Text(folderError ?? ""),
            isPresented: Binding(
                get: { folderError != nil },
                set: { isPresented in
                    if isPresented == false {
                        folderError = nil
                    }
                }
            )
        ) {
            Button("Dismiss", role: .cancel) {
                folderError = nil
            }
        }
        .task(id: peerCallStatusKey) {
            await refreshPeerCallStatus(peerIDs: peerCallStatusKey.peerIDs)
        }
        .task(id: peerPresenceKey) {
            await refreshPeerPresence(peerIDs: peerPresenceKey.peerIDs)
        }
        // `.task` runs on every appearance and is cancelled on disappearance.
        // Opening a room (for example from a notification) can hide the list
        // before its first snapshot arrives, so each appearance starts the
        // updates again whatever `state` holds. The stream yields a cached or
        // freshly loaded snapshot first; it never waits for a change signal.
        .task {
            guard case .signedIn(let session) = environment.session.currentState else {
                return
            }
            guard await environment.sessionReadiness.waitUntilPrepared(for: session),
                  Task.isCancelled == false else {
                return
            }
            startRoomUpdates()
            await refreshFoldersReadOnly()
        }
        .onDisappear {
            loadRoomsTask?.cancel()
            liveUpdates.stop()
        }
        .onChange(of: sortOrder) { sort in
            RoomListSortOrder.persistShared(sort)
        }
    }

    private var isLiveVoiceConfigured: Bool {
        _ = settingsRevision
        return LiveVoiceSettings.isConfigured(in: environment.settings) || liveVoice.state != .disconnected
    }

    /// One 44 pt header row (account mark, title menu, voice, search, new room), the
    /// search field while open, and one filter chip row.
    @ViewBuilder
    private func roomListChrome(
        spaces: [SpaceSummary],
        unreadCounts: [String: Int],
        selectedSpaceTitle: String?,
        filterBadges: [RoomListFilter: Int]
    ) -> some View {
        VStack(spacing: SynaraSpacing.small) {
            RoomListHeader(
                title: selectedSpaceTitle ?? accountMenuTitle,
                spaces: spaces,
                unreadCountsBySpaceID: unreadCounts,
                selectedSpaceID: $selectedSpaceID,
                sortOrder: $sortOrder,
                onAccount: { environment.router.present(.accountSwitcher) },
                onGeneralVoice: isLiveVoiceConfigured ? {
                    SynaraHaptics.trigger(.lightImpact)
                    environment.router.present(.generalVoice)
                } : nil,
                isGeneralVoiceActive: liveVoice.state != .disconnected,
                onSearch: { presentSearch() },
                onNewRoom: { isRoomManagementSheetPresented = true },
                onNewFolder: foldersReadOnly ? nil : { folderPrompt = .create(roomID: nil) }
            )
            if isSearchPresented {
                RoomSearchField(text: $searchQuery, isFocused: $isSearchFocused) {
                    dismissSearch(clearQuery: false)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            RoomFilterStrip(
                selectedFilter: $selectedFilter,
                filterBadges: filterBadges
            )
            if RoomListChromePolicy.showsSpaceChipStrip, spaces.isEmpty == false {
                SpaceFilterStrip(
                    spaces: spaces,
                    unreadCountsBySpaceID: unreadCounts,
                    selectedSpaceID: $selectedSpaceID
                )
            }
        }
        .padding(.horizontal, SynaraSpacing.large)
        .padding(.top, SynaraSpacing.small)
        .padding(.bottom, SynaraSpacing.xSmall)
        .background(SynaraChrome.roomList)
    }

    /// The key of the first section that will draw (empty sections are
    /// skipped), so only later headers carry the top spacing. Built step by
    /// step with explicit types: as one concatenated expression it was too
    /// much for the Xcode 26 type checker.
    private static func firstSectionKey(
        hasFavorites: Bool,
        folderKeys: [String],
        selectedSpaceID: String?,
        hasChannels: Bool,
        spaceGroups: [SpaceChannelGroup],
        hasUngroupedChannels: Bool,
        hasDirects: Bool,
        hasLowPriority: Bool
    ) -> String? {
        var sections: [(key: String, shows: Bool)] = []
        sections.append((key: RoomListSectionKey.favorites, shows: hasFavorites))
        // A folder section draws even without rows ("No rooms").
        for key in folderKeys {
            sections.append((key: key, shows: true))
        }
        if let selectedSpaceID {
            sections.append((key: RoomListSectionKey.space(selectedSpaceID), shows: hasChannels))
        } else {
            for group in spaceGroups {
                sections.append((key: RoomListSectionKey.space(group.space.id), shows: group.rooms.isEmpty == false))
            }
            sections.append((key: RoomListSectionKey.channels, shows: hasUngroupedChannels))
        }
        sections.append((key: RoomListSectionKey.directs, shows: hasDirects))
        sections.append((key: RoomListSectionKey.lowPriority, shows: hasLowPriority))
        return sections.first { $0.shows }?.key
    }

    /// The open conversation on a split canvas, kept visible in a collapsed section.
    private var selectedRowID: String? {
        canvasLayout == .split ? selectedConversationID : nil
    }

    /// A collapsible section. Collapsing hides the read rows only; unread
    /// rooms (and the open conversation) stay listed, as in Slack's sidebar.
    @ViewBuilder
    private func roomSection(_ key: String, title: String, rooms: [RoomSummary], firstKey: String?) -> some View {
        if rooms.isEmpty == false {
            let isCollapsed = collapsedSections.contains(key)
            let visibleRooms = RoomListSectionCollapse.visibleRooms(rooms, isCollapsed: isCollapsed, selectedRoomID: selectedRowID)
            let sectionItems = visibleRooms.map { SectionRoomItem(id: "\(key):\($0.id)", room: $0) }
            Section {
                ForEach(sectionItems) { item in
                    roomRow(item.room)
                }
            } header: {
                RoomListSectionHeader(
                    title: title,
                    count: rooms.count,
                    isCollapsed: isCollapsed,
                    identifier: key,
                    isFirst: key == firstKey
                ) {
                    toggleSection(key)
                }
                // The header carries its own top spacing; its chevron sits
                // in the rows' glyph column (row inset + row padding).
                .listRowInsets(EdgeInsets(
                    top: 0,
                    leading: SynaraSpacing.small + SynaraSpacing.medium,
                    bottom: 0,
                    trailing: SynaraSpacing.small + SynaraSpacing.medium
                ))
            }
        }
    }

    /// A room folder's section: the shared header (count, collapse, the
    /// folder's unread while collapsed) with a folder menu behind its
    /// ellipsis and on long-press, its rows, or one quiet "No rooms" row.
    @ViewBuilder
    private func folderSection(_ section: RoomListFolders.Section, firstKey: String?) -> some View {
        let key = section.key
        let folder = section.folder
        let isCollapsed = collapsedSections.contains(key)
        let visibleRooms = RoomListSectionCollapse.visibleRooms(
            section.rooms,
            isCollapsed: isCollapsed,
            selectedRoomID: selectedRowID
        )
        Section {
            if section.rooms.isEmpty && isCollapsed == false {
                Text("No rooms")
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.tertiaryText)
                    .padding(.leading, SynaraSpacing.medium + SynaraMetrics.roomGlyph + SynaraSpacing.medium)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: SynaraSpacing.small, bottom: 0, trailing: SynaraSpacing.small))
                    .listRowBackground(SynaraChrome.roomList)
                    .accessibilityIdentifier("RoomListFolderEmpty-\(folder.id)")
            }
            let folderItems = visibleRooms.map { SectionRoomItem(id: "\(key):\($0.id)", room: $0) }
            ForEach(folderItems) { item in
                roomRow(item.room)
            }
        } header: {
            HStack(alignment: .bottom, spacing: 0) {
                RoomListSectionHeader(
                    title: folder.name,
                    count: section.rooms.count,
                    isCollapsed: isCollapsed,
                    identifier: key,
                    isFirst: key == firstKey,
                    collapsedUnread: section.unread,
                    accessibilityIdentifierOverride: "RoomListFolderHeader-\(folder.id)"
                ) {
                    toggleSection(key)
                }
                if foldersReadOnly == false {
                    Menu {
                        folderMenuItems(section)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(SynaraTypography.sectionCaption.weight(.bold))
                            .foregroundStyle(SynaraColor.secondaryText)
                            .frame(width: 36, height: 28)
                            .contentShape(Rectangle().inset(by: -8))
                    }
                    .accessibilityLabel(Text("\(folder.name) folder options"))
                    .accessibilityIdentifier("RoomListFolderMenu-\(folder.id)")
                }
            }
            .contextMenu {
                if foldersReadOnly == false {
                    folderMenuItems(section)
                }
            }
            .listRowInsets(EdgeInsets(
                top: 0,
                leading: SynaraSpacing.small + SynaraSpacing.medium,
                bottom: 0,
                trailing: SynaraSpacing.small
            ))
        }
    }

    /// Rename, Move up, Move down and Delete folder: the header's ellipsis
    /// menu and its long-press menu (desktop's folder menu).
    @ViewBuilder
    private func folderMenuItems(_ section: RoomListFolders.Section) -> some View {
        let folder = section.folder
        Button {
            folderPrompt = .rename(folderID: folder.id, name: folder.name)
        } label: {
            Label(String(localized: "Rename"), systemImage: "pencil")
        }
        .accessibilityIdentifier("RoomFolderRename-\(folder.id)")
        Button {
            runFolderChange { try await $0.move(folderID: folder.id, toIndex: section.index - 1) }
        } label: {
            Label(String(localized: "Move up"), systemImage: "arrow.up")
        }
        .disabled(section.index <= 0)
        .accessibilityIdentifier("RoomFolderMoveUp-\(folder.id)")
        Button {
            runFolderChange { try await $0.move(folderID: folder.id, toIndex: section.index + 1) }
        } label: {
            Label(String(localized: "Move down"), systemImage: "arrow.down")
        }
        .disabled(section.index >= section.folderCount - 1)
        .accessibilityIdentifier("RoomFolderMoveDown-\(folder.id)")
        Divider()
        Button(role: .destructive) {
            folderPendingDelete = folder
        } label: {
            Label(String(localized: "Delete folder"), systemImage: "trash")
        }
        .accessibilityIdentifier("RoomFolderDelete-\(folder.id)")
    }

    /// "Move to folder" in a room's long-press menu: every folder (a check
    /// on the current one), New folder… (creates it with the room in one
    /// command) and, when filed, Remove from folder. Not for DMs or while a
    /// newer client's folder format is stored.
    @ViewBuilder
    private func moveToFolderMenu(_ room: RoomSummary) -> some View {
        if foldersReadOnly == false, RoomListFolders.canFile(room) {
            Menu {
                Section {
                    ForEach(folderSections) { folder in
                        Button {
                            fileRoom(room, in: folder.id)
                        } label: {
                            if folder.id == room.folderID {
                                Label(folder.name, systemImage: "checkmark")
                            } else {
                                Text(folder.name)
                            }
                        }
                        .accessibilityAddTraits(folder.id == room.folderID ? .isSelected : [])
                        .accessibilityIdentifier("MoveToFolder-\(room.id)-\(folder.id)")
                    }
                }
                Section {
                    Button {
                        folderPrompt = .create(roomID: room.id)
                    } label: {
                        Label(String(localized: "New folder…"), systemImage: "folder.badge.plus")
                    }
                    .accessibilityIdentifier("NewFolderForRoom-\(room.id)")
                    if room.folderID != nil {
                        Button {
                            fileRoom(room, in: nil)
                        } label: {
                            Label(String(localized: "Remove from folder"), systemImage: "folder.badge.minus")
                        }
                        .accessibilityIdentifier("RemoveFromFolder-\(room.id)")
                    }
                }
            } label: {
                Label(String(localized: "Move to folder"), systemImage: "folder")
            }
            .accessibilityIdentifier("MoveToFolder-\(room.id)")
        }
    }

    private func fileRoom(_ room: RoomSummary, in folderID: String?) {
        // Choosing the current folder changes nothing (desktop closes too).
        if let folderID, folderID == room.folderID {
            return
        }
        runFolderChange { try await $0.setRoom(roomID: room.id, folderID: folderID) }
    }

    /// Runs one folder command. Success reloads the list (Core's room-list
    /// signal also fires); a failure says why in an alert, never silently.
    private func runFolderChange(_ command: @escaping (RoomFoldersServicing) async throws -> RoomFoldersSnapshot) {
        let service = environment.roomFolders
        Task {
            do {
                let snapshot = try await command(service)
                await MainActor.run {
                    foldersReadOnly = snapshot.readOnly
                    folderPendingDelete = nil
                    SynaraHaptics.trigger(.lightImpact)
                    loadRooms(showLoading: false)
                }
            } catch {
                let failure = RoomFolderError(error)
                await MainActor.run {
                    folderPendingDelete = nil
                    if failure.isReadOnly {
                        foldersReadOnly = true
                    }
                    folderError = failure.localizedDescription
                }
            }
        }
    }

    /// Whether management shows. A failed read keeps the current state;
    /// a write would fail with the read-only copy anyway.
    private func refreshFoldersReadOnly() async {
        guard let snapshot = try? await environment.roomFolders.snapshot(), Task.isCancelled == false else {
            return
        }
        await MainActor.run {
            foldersReadOnly = snapshot.readOnly
        }
    }

    private func toggleSection(_ key: String) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            if collapsedSections.contains(key) {
                collapsedSections.remove(key)
            } else {
                collapsedSections.insert(key)
            }
        }
        RoomListSectionCollapse.persist(collapsedSections)
        SynaraHaptics.trigger(.lightImpact)
    }

    private var peerCallStatusKey: RoomListPeerCallStatus.Key {
        guard case .loaded(let rooms) = state else {
            return RoomListPeerCallStatus.Key(peerIDs: [], generation: peerCallStatusGeneration)
        }
        return RoomListPeerCallStatus.Key(
            peerIDs: RoomListPeerCallStatus.peerIDs(in: rooms),
            generation: peerCallStatusGeneration
        )
    }

    /// One pass over the direct-message peers when that set changes or the
    /// list is pulled to refresh, instead of a status read per row appearance.
    private func refreshPeerCallStatus(peerIDs: [String]) async {
        let peers = Set(peerIDs)
        peersInCall.formIntersection(peers)
        for peerID in peerIDs {
            let snapshot = await environment.matrix.userStatus(userID: peerID)
            guard Task.isCancelled == false else {
                return
            }
            if snapshot?.inCall != nil {
                peersInCall.insert(peerID)
            } else {
                peersInCall.remove(peerID)
            }
        }
    }

    private var peerPresenceKey: RoomListPeerPresence.Key {
        guard case .loaded(let rooms) = state else {
            return RoomListPeerPresence.Key(peerIDs: [], generation: peerCallStatusGeneration)
        }
        return RoomListPeerPresence.Key(
            peerIDs: RoomListPeerPresence.peerIDs(in: rooms),
            generation: peerCallStatusGeneration
        )
    }

    /// One pass over the direct-message peers' presence when that set
    /// changes, the list reappears or is pulled to refresh. Core caches the
    /// reads (`PRESENCE_FETCH_TTL`), so this is not a request per row.
    private func refreshPeerPresence(peerIDs: [String]) async {
        let peers = Set(peerIDs)
        peerPresence = peerPresence.filter { peers.contains($0.key) }
        for peerID in peerIDs {
            let snapshot = await environment.matrix.presence(userID: peerID)
            guard Task.isCancelled == false else {
                return
            }
            peerPresence[peerID] = RoomListPeerPresence.presence(from: snapshot)
        }
    }

    private func reloadRoomsForRefresh() async {
        loadRoomsTask?.cancel()
        peerCallStatusGeneration &+= 1
        let signpostID = PerformanceTrace.begin("RoomListLoad")
        defer {
            PerformanceTrace.end("RoomListLoad", id: signpostID)
        }
        let loadedState = await environment.roomList.loadRooms()
        guard Task.isCancelled == false else {
            return
        }
        await MainActor.run {
            apply(loadedState)
            autoOpenRoomIfRequested(from: loadedState)
            startRoomUpdatesIfReady(for: loadedState)
        }
    }

    private func loadRooms(showLoading: Bool = true, startUpdatesAfterLoad: Bool = false) {
        if showLoading {
            state = .loading
        } else if case .idle = state {
            state = .loading
        }
        loadRoomsTask?.cancel()
        loadRoomsTask = Task {
            let signpostID = PerformanceTrace.begin("RoomListLoad")
            defer {
                PerformanceTrace.end("RoomListLoad", id: signpostID)
            }
            let loadedState = await environment.roomList.loadRooms()
            guard Task.isCancelled == false else {
                return
            }
            await MainActor.run {
                apply(loadedState)
                autoOpenRoomIfRequested(from: loadedState)
                if startUpdatesAfterLoad {
                    startRoomUpdatesIfReady(for: loadedState)
                }
            }
        }
    }

    private func signInAgain(_ confirmation: ConfirmedSignOut) {
        guard isResettingSession == false else {
            return
        }

        isResettingSession = true
        sessionRecoveryError = nil
        Task {
            do {
                try await environment.wipe.logoutAndWipe(confirmation)
            } catch {
                await MainActor.run {
                    isResettingSession = false
                    sessionRecoveryError = LocalWipeError.displayMessage(for: error)
                }
            }
        }
    }

    private func startRoomUpdatesIfReady(for state: RoomListState) {
        switch state {
        case .loaded, .empty:
            startRoomUpdates()
        case .idle, .loading, .failed:
            break
        }
    }

    private func startRoomUpdates() {
        liveUpdates.start(service: environment.roomList) { updatedState in
            apply(updatedState)
            autoOpenRoomIfRequested(from: updatedState)
        }
    }

    /// One delivered snapshot: the rows and the folders read with them.
    private func apply(_ newState: RoomListState) {
        state = newState
        let folders = environment.roomList.roomFolderSections()
        if folders != folderSections {
            folderSections = folders
        }
    }

    private func autoOpenRoomIfRequested(from state: RoomListState) {
        guard environment.router.roomsPath.isEmpty,
              case .loaded(let rooms) = state else {
            return
        }

        let processEnvironment = ProcessInfo.processInfo.environment
        let requestedRoomID = processEnvironment["SYNARA_AUTO_OPEN_ROOM_ID"]
        let requestedRoomName = processEnvironment["SYNARA_AUTO_OPEN_ROOM_NAME"]
        guard requestedRoomID != nil || requestedRoomName != nil else {
            return
        }

        let room = rooms.first { room in
            if let requestedRoomID, room.id == requestedRoomID {
                return true
            }
            if let requestedRoomName {
                let normalizedRoomName = room.name.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                if normalizedRoomName.localizedCaseInsensitiveContains(requestedRoomName)
                    || requestedRoomName.localizedCaseInsensitiveContains(normalizedRoomName) {
                    return true
                }
            }
            return false
        }

        if let room {
            environment.router.route(to: .room(id: room.id, title: room.name))
        }
    }

    private func updateInvite(roomID: String, accept: Bool) {
        membershipError = nil

        Task {
            do {
                if accept {
                    try await environment.roomMembership.acceptInvite(roomID: roomID)
                } else {
                    try await environment.roomMembership.rejectInvite(roomID: roomID)
                }
                await MainActor.run {
                    if accept {
                        SynaraHaptics.trigger(.success)
                    }
                    loadRooms()
                }
            } catch {
                await MainActor.run {
                    membershipError = RoomMembershipError.failed.localizedDescription
                }
            }
        }
    }

    private func filteredRooms(from rooms: [RoomSummary]) -> [RoomSummary] {
        RoomListScopeFilter.filteredRooms(
            from: rooms,
            filter: selectedFilter.scopeFilter,
            selectedSpaceID: selectedSpaceID,
            searchQuery: searchQuery
        )
    }

    private func spaces(from rooms: [RoomSummary]) -> [SpaceSummary] {
        Array(Set(rooms.flatMap(\.parentSpaces))).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private var accountMenuTitle: String {
        guard case .signedIn(let session) = environment.session.currentState else {
            return "Synara"
        }
        if let host = session.homeserverURL.host(percentEncoded: false), host.isEmpty == false {
            return host
        }
        return session.userID
    }

    @ViewBuilder
    private func roomRow(_ room: RoomSummary) -> some View {
        if room.membership == .invited {
            InviteRoomListRow(
                room: room,
                onAccept: { updateInvite(roomID: room.id, accept: true) },
                onReject: { updateInvite(roomID: room.id, accept: false) }
            )
            .listRowSeparator(.hidden)
            .listRowBackground(SynaraChrome.roomList)
        } else {
            Button {
                dismissSearch(clearQuery: false)
                environment.router.route(to: .room(id: room.id, title: room.name))
            } label: {
                RoomListRow(
                    room: room,
                    peerInCall: RoomListPeerCallStatus.isInCall(room, peersInCall: peersInCall),
                    isSelected: isSelectedConversation(room),
                    presence: RoomListPeerPresence.peerID(for: room).flatMap { peerPresence[$0] }
                )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SynaraSpacing.medium)
                    .padding(.vertical, SynaraMetrics.roomRowVerticalPadding)
                    .background {
                        // Rows sit on the list plane; the open conversation
                        // is marked by the accent fill, as on desktop.
                        if isSelectedConversation(room) {
                            RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous)
                                .fill(SynaraColor.accent.opacity(SynaraMetrics.selectedRowFillOpacity))
                                .synaraDepth(
                                    .layered,
                                    cornerRadius: SynaraRadius.card,
                                    boundaryColor: SynaraColor.accent
                                )
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(SynaraListRowButtonStyle())
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .overlay(alignment: .leading) {
                // Drawn in the row's leading list inset, so the text does not
                // move; it slides with the row when a swipe action opens.
                if RoomListUnreadMarker.isShown(for: room) {
                    RoomListUnreadMarker()
                        .offset(x: -RoomListUnreadMarker.gutterOffset)
                }
            }
            .accessibilityLabel(rowAccessibilityLabel(room))
            .accessibilityHint("Opens the room timeline")
            .accessibilityAddTraits(isSelectedConversation(room) ? .isSelected : [])
            .accessibilityIdentifier("RoomRow-\(room.id)")
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 1, leading: SynaraSpacing.small, bottom: 1, trailing: SynaraSpacing.small))
            .listRowBackground(SynaraChrome.roomList)
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button {
                    toggleFavorite(room)
                } label: {
                    Label(
                        room.isFavorite ? "Unpin" : "Pin",
                        systemImage: room.isFavorite ? "pin.slash.fill" : "pin.fill"
                    )
                }
                .tint(SynaraColor.secondaryText)
                .accessibilityIdentifier("PinRoom-\(room.id)")

                if room.hasUnreadActivity {
                    Button {
                        markRoomAsRead(room)
                    } label: {
                        Label("Mark read", systemImage: "envelope.open")
                    }
                    .tint(SynaraColor.accent)
                    .accessibilityIdentifier("MarkRead-\(room.id)")
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button {
                    toggleMute(room)
                } label: {
                    Label(
                        room.isMuted ? "Unmute" : "Mute",
                        systemImage: room.isMuted ? "bell" : "bell.slash"
                    )
                }
                .tint(SynaraColor.secondaryText)
                .accessibilityIdentifier("MuteRoom-\(room.id)")

                Button(role: .destructive) {
                    roomPendingLeave = room
                } label: {
                    Label("Leave", systemImage: "rectangle.portrait.and.arrow.right")
                }
                .accessibilityIdentifier("LeaveRoom-\(room.id)")
            }
            .contextMenu {
                if room.hasUnreadActivity {
                    Button {
                        markRoomAsRead(room)
                    } label: {
                        Label("Mark read", systemImage: "envelope.open")
                    }
                }
                Button {
                    toggleFavorite(room)
                } label: {
                    Label(
                        room.isFavorite ? "Unpin room" : "Pin room",
                        systemImage: room.isFavorite ? "pin.slash" : "pin"
                    )
                }
                Button {
                    toggleLowPriority(room)
                } label: {
                    Label(
                        room.isLowPriority ? "Remove from low priority" : "Mark as low priority",
                        systemImage: "arrow.down.circle"
                    )
                }
                moveToFolderMenu(room)
                Button {
                    toggleMute(room)
                } label: {
                    Label(
                        room.isMuted ? "Unmute" : "Mute",
                        systemImage: room.isMuted ? "bell" : "bell.slash"
                    )
                }
                Button(role: .destructive) {
                    roomPendingLeave = room
                } label: {
                    Label("Leave room", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        }
    }

    private func rowAccessibilityLabel(_ room: RoomSummary) -> String {
        guard let presence = RoomListPeerPresence.peerID(for: room).flatMap({ peerPresence[$0] }) else {
            return room.accessibilitySummary
        }
        return [room.accessibilitySummary, presence.label].joined(separator: ", ")
    }

    private func isSelectedConversation(_ room: RoomSummary) -> Bool {
        canvasLayout == .split && selectedConversationID == room.id
    }

    private func markRoomAsRead(_ room: RoomSummary) {
        membershipError = nil
        Task {
            let acknowledged = await environment.readMarkers.markRoomAsRead(roomID: room.id)
            // A nil readback means no fully-read marker reached the server. Keep
            // the row unread and say so instead of treating the tap as finished.
            if let failure = ExplicitRoomReadReceipt.failureMessage(acknowledgedEventID: acknowledged) {
                await MainActor.run {
                    membershipError = failure
                }
                return
            }
            await MainActor.run {
                SynaraHaptics.trigger(.success)
                loadRooms(showLoading: false)
            }
        }
    }

    private func toggleFavorite(_ room: RoomSummary) {
        Task {
            do {
                try await environment.roomManagement.setRoomFavorite(!room.isFavorite, roomID: room.id)
                await MainActor.run {
                    SynaraHaptics.trigger(.lightImpact)
                    loadRooms(showLoading: false)
                }
            } catch {
                await MainActor.run {
                    membershipError = RoomManagementError.failed.localizedDescription
                }
            }
        }
    }

    private func toggleLowPriority(_ room: RoomSummary) {
        Task {
            do {
                try await environment.roomManagement.setRoomLowPriority(!room.isLowPriority, roomID: room.id)
                await MainActor.run {
                    SynaraHaptics.trigger(.lightImpact)
                    loadRooms(showLoading: false)
                }
            } catch {
                await MainActor.run {
                    membershipError = RoomManagementError.failed.localizedDescription
                }
            }
        }
    }

    /// Mute ↔ default. The reload shows the muted row style (or clears it) and
    /// flips the swipe label.
    private func toggleMute(_ room: RoomSummary) {
        Task {
            do {
                try await environment.roomManagement.setNotificationMode(
                    room.isMuted ? .default : .mute,
                    roomID: room.id
                )
                await MainActor.run {
                    SynaraHaptics.trigger(.lightImpact)
                    loadRooms(showLoading: false)
                }
            } catch {
                await MainActor.run {
                    membershipError = RoomManagementError.failed.localizedDescription
                }
            }
        }
    }

    private func leaveRoom(_ room: RoomSummary) {
        membershipError = nil
        roomPendingLeave = nil

        Task {
            do {
                try await environment.roomManagement.leaveRoom(roomID: room.id)
                await MainActor.run {
                    loadRooms()
                }
            } catch {
                await MainActor.run {
                    membershipError = RoomManagementError.failed.localizedDescription
                }
            }
        }
    }

    private func presentSearch() {
        withAnimation(.easeInOut(duration: 0.18)) {
            isSearchPresented = true
        }
        isSearchFocused = true
    }

    private func filterBadges(from rooms: [RoomSummary]) -> [RoomListFilter: Int] {
        // Spaces never carry attention of their own (Core's rule too).
        let rooms = rooms.filter { $0.kind != .space }
        let pendingApprovals = AgentPendingInbox.pendingApprovals(from: rooms).count
        let agentRooms = rooms.filter(\.isAgentRoom).count
        return [
            .unread: rooms.filter(\.hasUnreadActivity).count,
            .mentions: rooms.filter(\.hasHighlight).count,
            .agents: pendingApprovals > 0 ? pendingApprovals : (agentRooms > 0 ? agentRooms : 0)
        ]
    }

    private func dismissSearch(clearQuery: Bool) {
        isSearchFocused = false
        if clearQuery {
            searchQuery = ""
        }
        if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            withAnimation(.easeInOut(duration: 0.18)) {
                isSearchPresented = false
            }
        }
    }
}

/// Keys of the collapsible room-list sections.
enum RoomListSectionKey {
    static let favorites = "favorites"
    static let channels = "channels"
    static let directs = "directs"
    static let lowPriority = "lowPriority"

    static func space(_ id: String) -> String {
        "space:\(id)"
    }

    /// A user room folder; collapses per device like the other sections.
    static func folder(_ id: String) -> String {
        "folder:\(id)"
    }
}

/// Collapsed sections survive relaunch, like the sort order. UI tests start
/// expanded whatever the simulator's defaults hold.
enum RoomListSectionCollapse {
    static let storageKey = "synara.roomListCollapsedSections"

    static func stored(defaults: UserDefaults = .standard) -> Set<String> {
        guard SynaraLaunchEnvironment.isUITest == false else {
            return []
        }
        return Set(defaults.stringArray(forKey: storageKey) ?? [])
    }

    static func persist(_ keys: Set<String>, defaults: UserDefaults = .standard) {
        defaults.set(Array(keys).sorted(), forKey: storageKey)
    }

    /// A collapsed section keeps its unread rows and the open conversation
    /// (desktop's `visibleWhenClosed`).
    static func visibleRooms(_ rooms: [RoomSummary], isCollapsed: Bool, selectedRoomID: String?) -> [RoomSummary] {
        guard isCollapsed else {
            return rooms
        }
        return rooms.filter { $0.hasUnreadActivity || $0.id == selectedRoomID }
    }
}

private enum RoomListFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case unread = "Unread"
    case mentions = "Mentions"
    case agents = "Agents"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all:
            return String(localized: "All")
        case .unread:
            return String(localized: "Unread")
        case .mentions:
            return String(localized: "Mentions")
        case .agents:
            return String(localized: "Agents")
        }
    }

    var scopeFilter: RoomListScopeFilter.Kind {
        switch self {
        case .all:
            return .all
        case .unread:
            return .unread
        case .mentions:
            return .mentions
        case .agents:
            return .agents
        }
    }
}

/// The one header row: account mark, a title menu (space switcher + sort),
/// search and new room. 44 pt, the shared `SynaraMetrics.columnHeaderHeight`.
private struct RoomListHeader: View {
    let title: String
    let spaces: [SpaceSummary]
    let unreadCountsBySpaceID: [String: Int]
    @Binding var selectedSpaceID: String?
    @Binding var sortOrder: RoomListSortOrder
    let onAccount: () -> Void
    var onGeneralVoice: (() -> Void)? = nil
    var isGeneralVoiceActive: Bool = false
    let onSearch: () -> Void
    let onNewRoom: () -> Void
    /// New folder (nil while folders are read-only).
    var onNewFolder: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: SynaraSpacing.small) {
            Button(action: onAccount) {
                SynaraBrandMark(size: 28)
                    .frame(width: SynaraHitTarget.minimum, height: SynaraHitTarget.minimum)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Account menu")
            .accessibilityHint("Shows account details, settings, and logout")
            .accessibilityIdentifier("RoomHeaderAccountMenuButton")

            titleMenu

            Spacer(minLength: SynaraSpacing.small)

            if let onGeneralVoice {
                Button(action: onGeneralVoice) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "waveform")
                            .font(.body.weight(.semibold))
                            .frame(width: SynaraHitTarget.minimum, height: SynaraHitTarget.minimum)
                            .foregroundStyle(
                                isGeneralVoiceActive
                                    ? SynaraColor.agentText
                                    : SynaraColor.accent
                            )
                        if isGeneralVoiceActive {
                            Circle()
                                .fill(SynaraColor.agentText)
                                .frame(width: 7, height: 7)
                                .offset(x: -9, y: 10)
                        }
                    }
                }
                .buttonStyle(SynaraTactileButtonStyle())
                .contentShape(Rectangle())
                .accessibilityLabel(
                    isGeneralVoiceActive
                        ? String(localized: "Open active Live Voice")
                        : String(localized: "Start Live Voice")
                )
                .accessibilityIdentifier("RoomHeaderGeneralVoiceButton")
            }

            Button(action: onSearch) {
                Image(systemName: "magnifyingglass")
                    .font(.body.weight(.semibold))
                    .frame(width: SynaraHitTarget.minimum, height: SynaraHitTarget.minimum)
                    .foregroundStyle(SynaraColor.accent)
            }
            .buttonStyle(SynaraTactileButtonStyle())
            .contentShape(Rectangle())
            .accessibilityLabel("Search rooms")
            .accessibilityIdentifier("RoomSearchButton")

            Button(action: onNewRoom) {
                Image(systemName: "square.and.pencil")
                    .font(.body.weight(.semibold))
                    .frame(width: SynaraHitTarget.minimum, height: SynaraHitTarget.minimum)
                    .foregroundStyle(SynaraColor.accent)
            }
            .buttonStyle(SynaraTactileButtonStyle())
            .contentShape(Rectangle())
            .accessibilityLabel("New room")
            .accessibilityIdentifier("NewRoomButton")
        }
        .frame(minHeight: SynaraMetrics.columnHeaderHeight)
    }

    /// Spaces (when the account has any) and the list order live behind the
    /// title, so the chrome stays one row.
    private var titleMenu: some View {
        Menu {
            if spaces.isEmpty == false {
                // Inside a space, the way back to every room comes first and
                // reads as a way back, not as one more checkable row.
                if selectedSpaceID != nil {
                    Section {
                        Button {
                            selectedSpaceID = nil
                        } label: {
                            Label(String(localized: "All spaces"), systemImage: "arrow.uturn.backward")
                        }
                        .accessibilityHint("Shows the rooms of every space")
                        .accessibilityIdentifier("SpaceFilter-all")
                    }
                }

                Section {
                    if selectedSpaceID == nil {
                        Button {
                            selectedSpaceID = nil
                        } label: {
                            menuItem(String(localized: "All spaces"), isSelected: true)
                        }
                        .accessibilityIdentifier("SpaceFilter-all")
                    }

                    ForEach(spaces) { space in
                        Button {
                            selectedSpaceID = space.id
                        } label: {
                            spaceMenuItem(space, isSelected: selectedSpaceID == space.id)
                        }
                        .accessibilityLabel(spaceAccessibilityLabel(space))
                        .accessibilityIdentifier("SpaceFilter-\(space.id)")
                    }
                } header: {
                    Text("Spaces")
                }
            }

            Section {
                ForEach(RoomListSortOrder.allCases) { sort in
                    Button {
                        sortOrder = sort
                    } label: {
                        menuItem(sort.shortTitle, isSelected: sortOrder == sort)
                    }
                    .accessibilityLabel(sort.title)
                    .accessibilityIdentifier("RoomListSortMenu-\(sort.rawValue)")
                }
            } header: {
                Text("Sort by")
            }

            if let onNewFolder {
                Section {
                    Button(action: onNewFolder) {
                        Label(String(localized: "New folder"), systemImage: "folder.badge.plus")
                    }
                    .accessibilityIdentifier("RoomListNewFolderButton")
                }
            }
        } label: {
            HStack(spacing: SynaraSpacing.xSmall) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(SynaraColor.headingText)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(SynaraColor.secondaryText)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: SynaraHitTarget.minimum)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(sortOrder.title))
        .accessibilityHint("Switches space and list order")
        .accessibilityIdentifier("RoomListTitleMenu")
    }

    @ViewBuilder
    private func menuItem(_ title: String, isSelected: Bool) -> some View {
        if isSelected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    /// The space name with its unread count as the menu row's subtitle.
    @ViewBuilder
    private func spaceMenuItem(_ space: SpaceSummary, isSelected: Bool) -> some View {
        let unread = unreadCountsBySpaceID[space.id] ?? 0
        if isSelected {
            Label {
                Text(space.name)
                if unread > 0 {
                    Text(String(localized: "\(unread) unread"))
                }
            } icon: {
                Image(systemName: "checkmark")
            }
        } else {
            Text(space.name)
            if unread > 0 {
                Text(String(localized: "\(unread) unread"))
            }
        }
    }

    private func spaceAccessibilityLabel(_ space: SpaceSummary) -> String {
        let unread = unreadCountsBySpaceID[space.id] ?? 0
        return unread > 0 ? String(localized: "\(space.name), \(unread) unread") : space.name
    }
}

private struct RoomManagementSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case room = "Room"
        case dm = "DM"
        case join = "Join"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .room:
                return String(localized: "Room")
            case .dm:
                return String(localized: "DM")
            case .join:
                return String(localized: "Join")
            }
        }
    }

    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .room
    @State private var roomName = ""
    @State private var roomTopic = ""
    @State private var roomVisibility: SynaraRoomVisibility = .private
    @State private var encryptRoom = true
    @State private var userID = ""
    @State private var joinReference = ""
    @State private var directoryQuery = ""
    @State private var directoryResults: [PublicRoomSummary] = []
    @State private var state: SheetState = .idle
    let onComplete: (RoomOperationResult) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Action", selection: $mode) {
                        ForEach(Mode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("RoomManagementModePicker")
                }

                switch mode {
                case .room:
                    createRoomSection
                case .dm:
                    directMessageSection
                case .join:
                    joinRoomSection
                }

                if case .failed(let message) = state {
                    Section {
                        Text(message)
                            .foregroundStyle(SynaraColor.criticalText)
                            .accessibilityIdentifier("RoomManagementErrorText")
                    }
                }
            }
            .navigationTitle("New")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(actionTitle, action: submit)
                        .disabled(state.isLoading)
                        .accessibilityIdentifier("RoomManagementSubmitButton")
                }
            }
            .accessibilityIdentifier("RoomManagementSheet")
        }
    }

    private var createRoomSection: some View {
        Section("Create Room") {
            TextField("Name", text: $roomName)
                .accessibilityIdentifier("CreateRoomNameField")
            TextField("Topic", text: $roomTopic)
                .accessibilityIdentifier("CreateRoomTopicField")
            Picker("Visibility", selection: $roomVisibility) {
                ForEach(SynaraRoomVisibility.allCases) { visibility in
                    Text(visibilityTitle(visibility)).tag(visibility)
                }
            }
            Toggle("Encrypt room", isOn: $encryptRoom)
                .accessibilityIdentifier("CreateRoomEncryptionToggle")
        }
    }

    private var directMessageSection: some View {
        Section("Start Direct Message") {
            TextField("@user:server", text: $userID)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("CreateDMUserField")
            Toggle("Encrypt DM", isOn: $encryptRoom)
                .accessibilityIdentifier("CreateDMEncryptionToggle")
        }
    }

    private var joinRoomSection: some View {
        Group {
            Section("Join Room") {
                TextField("#room:server or !room:server", text: $joinReference)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("JoinRoomReferenceField")
            }

            Section("Public Directory") {
                TextField("Search public rooms", text: $directoryQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("PublicRoomSearchField")
                Button("Search Directory", action: searchDirectory)
                    .disabled(state.isLoading || directoryQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("PublicRoomSearchButton")

                ForEach(directoryResults) { result in
                    Button {
                        joinReference = result.joinReference
                        submit()
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(result.name)
                                .font(SynaraTypography.emphasis)
                            if let topic = result.topic, topic.isEmpty == false {
                                Text(topic)
                                    .font(SynaraTypography.messageMeta)
                                    .foregroundStyle(SynaraColor.secondaryText)
                                    .lineLimit(2)
                            }
                            Text("\(result.memberCount) members")
                                .font(SynaraTypography.fineMeta)
                                .foregroundStyle(SynaraColor.secondaryText)
                        }
                    }
                    .accessibilityIdentifier("PublicRoomResult-\(result.id)")
                }
            }
        }
    }

    private var actionTitle: String {
        switch mode {
        case .room:
            return String(localized: "Create")
        case .dm:
            return String(localized: "Start")
        case .join:
            return String(localized: "Join")
        }
    }

    private func visibilityTitle(_ visibility: SynaraRoomVisibility) -> String {
        switch visibility {
        case .private:
            return String(localized: "Private")
        case .public:
            return String(localized: "Public")
        }
    }

    private func submit() {
        state = .loading
        Task {
            do {
                let result: RoomOperationResult
                switch mode {
                case .room:
                    result = try await environment.roomManagement.createRoom(
                        RoomCreateRequest(
                            name: roomName,
                            topic: roomTopic,
                            visibility: roomVisibility,
                            isEncrypted: encryptRoom
                        )
                    )
                case .dm:
                    result = try await environment.roomManagement.createDirectMessage(
                        DirectMessageCreateRequest(userID: userID, isEncrypted: encryptRoom)
                    )
                case .join:
                    result = try await environment.roomManagement.joinRoom(RoomJoinRequest(reference: joinReference))
                }

                await MainActor.run {
                    state = .idle
                    onComplete(result)
                }
            } catch let error as RoomManagementError {
                await MainActor.run {
                    state = .failed(error.localizedDescription)
                }
            } catch {
                await MainActor.run {
                    state = .failed(RoomManagementError.failed.localizedDescription)
                }
            }
        }
    }

    private func searchDirectory() {
        state = .loading
        Task {
            do {
                let results = try await environment.roomManagement.searchPublicRooms(query: directoryQuery)
                await MainActor.run {
                    directoryResults = results
                    state = .idle
                }
            } catch let error as RoomManagementError {
                await MainActor.run {
                    state = .failed(error.localizedDescription)
                }
            } catch {
                await MainActor.run {
                    state = .failed(RoomManagementError.failed.localizedDescription)
                }
            }
        }
    }

    private enum SheetState: Equatable {
        case idle
        case loading
        case failed(String)

        var isLoading: Bool {
            if case .loading = self {
                return true
            }
            return false
        }
    }
}

private struct RoomFilterStrip: View {
    @Binding var selectedFilter: RoomListFilter
    let filterBadges: [RoomListFilter: Int]
    @State private var hapticTrigger = 0

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SynaraSpacing.small) {
                ForEach(RoomListFilter.allCases) { filter in
                    SynaraFilterChip(
                        title: filter.title,
                        badgeCount: filterBadges[filter],
                        isSelected: filter == selectedFilter
                    ) {
                        guard filter != selectedFilter else {
                            return
                        }
                        selectedFilter = filter
                        hapticTrigger += 1
                    }
                    .accessibilityIdentifier("RoomFilter-\(filter.rawValue)")
                }
            }
            .padding(.trailing, SynaraSpacing.large)
        }
        .accessibilityIdentifier("RoomFilterStrip")
        .synaraHapticFeedback(.selection, trigger: hapticTrigger)
    }
}

/// The pre-review-2 space chip row. Kept behind
/// `RoomListChromePolicy.showsSpaceChipStrip` for an easy revert; the title
/// menu carries the same identifiers.
private struct SpaceFilterStrip: View {
    let spaces: [SpaceSummary]
    let unreadCountsBySpaceID: [String: Int]
    @Binding var selectedSpaceID: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SynaraSpacing.small) {
                SynaraFilterChip(title: String(localized: "All spaces"), isSelected: selectedSpaceID == nil) {
                    selectedSpaceID = nil
                }
                .accessibilityIdentifier("SpaceFilter-all")

                ForEach(spaces) { space in
                    SynaraFilterChip(
                        title: space.name,
                        badgeCount: unreadCountsBySpaceID[space.id],
                        isSelected: selectedSpaceID == space.id
                    ) {
                        selectedSpaceID = space.id
                    }
                    .accessibilityIdentifier("SpaceFilter-\(space.id)")
                }
            }
            .padding(.trailing, SynaraSpacing.large)
        }
        .accessibilityIdentifier("SpaceFilterStrip")
    }
}

/// The one section header of the Rooms list and the Notifications inbox:
/// title, count, and (when `onToggle` is set) a chevron that collapses the
/// section. Collapsed state is persisted by the owner.
struct RoomListSectionHeader: View {
    let title: String
    let count: Int
    var isCollapsed = false
    /// Stable, non-localized suffix of the accessibility identifier.
    var identifier: String? = nil
    /// The list's first header sits flush; later ones get
    /// `SynaraMetrics.roomListSectionHeaderTopSpacing` above them.
    var isFirst = false
    /// A room folder's unread, shown only while the section is collapsed:
    /// the mention count as a badge, otherwise the quiet unread mark.
    var collapsedUnread: RoomListFolders.Unread? = nil
    /// The full accessibility identifier, instead of `RoomListSectionHeader-…`.
    var accessibilityIdentifierOverride: String? = nil
    var onToggle: (() -> Void)? = nil

    private var fullIdentifier: String {
        accessibilityIdentifierOverride ?? "RoomListSectionHeader-\(identifier ?? title)"
    }

    /// The unread the collapsed header carries, if any.
    private var shownUnread: RoomListFolders.Unread? {
        guard isCollapsed, let collapsedUnread, collapsedUnread.hasUnread else {
            return nil
        }
        return collapsedUnread
    }

    /// "Work, 2 mentions" or "Work, unread" while collapsed with unread.
    private var spokenTitle: String {
        guard let unread = shownUnread else {
            return title
        }
        if unread.highlight > 0 {
            return String(localized: "\(title), \(unread.highlight) mentions")
        }
        return String(localized: "\(title), unread")
    }

    var body: some View {
        if let onToggle {
            Button(action: onToggle) {
                label
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(spokenTitle))
            .accessibilityValue(isCollapsed ? Text("Collapsed") : Text("Expanded"))
            .accessibilityHint(isCollapsed ? Text("Expands this section") : Text("Collapses this section"))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(fullIdentifier)
        } else {
            label
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(fullIdentifier)
        }
    }

    /// Wave 3: a quiet caption (12 pt scaled, semibold, secondary, 0.02 em
    /// tracking) with an always-visible leading chevron that turns when the
    /// section is collapsed, so headers frame the rows instead of competing.
    private var label: some View {
        // The chevron takes the rows' glyph column, so the title lines up
        // with the room names below it.
        HStack(spacing: SynaraSpacing.medium) {
            if onToggle != nil {
                Image(systemName: "chevron.down")
                    .font(SynaraTypography.sectionCaption)
                    .imageScale(.small)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                    .frame(width: SynaraMetrics.roomGlyph)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(SynaraTypography.sectionCaption)
                .tracking(SynaraMetrics.roomListSectionHeaderTracking)
                .textCase(nil)
                .foregroundStyle(SynaraColor.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: SynaraSpacing.small)
            if let unread = shownUnread {
                Group {
                    if unread.highlight > 0 {
                        SynaraUnreadBadge(count: unread.highlight, highlighted: true)
                    } else {
                        // The rows' quiet unread mark, as a dot.
                        Circle()
                            .fill(SynaraColor.headingText)
                            .frame(width: 6, height: 6)
                    }
                }
                .accessibilityHidden(true)
                .accessibilityIdentifier("RoomListSectionUnread-\(identifier ?? title)")
            }
            Text("\(count)")
                .font(SynaraTypography.messageMeta)
                .monospacedDigit()
                .foregroundStyle(SynaraColor.tertiaryText)
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .padding(.top, isFirst ? 0 : SynaraMetrics.roomListSectionHeaderTopSpacing)
        .contentShape(Rectangle())
    }
}

private struct RoomSearchField: View {
    @Binding var text: String
    let isFocused: FocusState<Bool>.Binding
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: SynaraSpacing.small) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(SynaraColor.secondaryText)
                .accessibilityHidden(true)
            TextField("Search rooms", text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused(isFocused)
                .onSubmit(onDismiss)
                .accessibilityIdentifier("RoomSearchField")
            if text.isEmpty == false {
                Button {
                    text = ""
                    onDismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(SynaraColor.tertiaryText)
                        .frame(minWidth: SynaraHitTarget.minimum, minHeight: SynaraHitTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear room search")
            }
        }
        .padding(.horizontal, SynaraSpacing.medium)
        .frame(minHeight: SynaraHitTarget.minimum)
        .background(
            SynaraColor.inputWell,
            in: RoundedRectangle(cornerRadius: SynaraRadius.control, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: SynaraRadius.control, style: .continuous)
                .stroke(SynaraColor.controlOutline, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            isFocused.wrappedValue = true
        }
    }
}

private struct RoomListRow: View {
    let room: RoomSummary
    /// The direct-message peer is in a call (batched by `RoomListView`).
    var peerInCall = false
    /// The open conversation on a split canvas (iPad regular width).
    var isSelected = false
    /// The direct-message peer's presence; nil draws no dot.
    var presence: RoomListPeerPresence? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var accessibilityChildren: AccessibilityChildBehavior {
        // Production VoiceOver gets one concise, combined row. UI automation
        // exposes descendants only so it can assert the rendered title's real
        // frame instead of passing on the synthesized row label alone.
        SynaraLaunchEnvironment.isUITest ? .contain : .ignore
    }

    private var hasUnreadActivity: Bool {
        room.hasUnreadActivity
    }

    /// Wave 3 reading hierarchy, mirrored from desktop: read rows recede
    /// (secondary name, tertiary glyph, regular), unread rows step forward
    /// (strongest text colour, semibold, secondary glyph), muted rows stay
    /// tertiary, and the open conversation takes the accent.
    private var nameColor: Color {
        if isSelected {
            return SynaraColor.accentText
        }
        if room.isMuted {
            return SynaraColor.tertiaryText
        }
        return isUnreadAndAudible ? SynaraColor.headingText : SynaraColor.secondaryText
    }

    private var glyphColor: Color {
        if isSelected {
            return SynaraColor.accent
        }
        if room.isMuted {
            return SynaraColor.tertiaryText
        }
        return isUnreadAndAudible ? SynaraColor.secondaryText : SynaraColor.tertiaryText
    }

    private var nameWeight: Font.Weight {
        isSelected || isUnreadAndAudible ? .semibold : .regular
    }

    private var isUnreadAndAudible: Bool {
        hasUnreadActivity && room.isMuted == false
    }

    private var previewColor: Color {
        hasUnreadActivity && room.isMuted == false ? SynaraColor.secondaryText : SynaraColor.tertiaryText
    }

    /// Mentions and unread direct messages get the red count; a plain unread
    /// channel is marked by its bold name alone. Muted rooms badge mentions only.
    private var showsCountBadge: Bool {
        if room.hasHighlight {
            return true
        }
        return room.isMuted == false && room.kind == .directMessage && hasUnreadActivity
    }

    var body: some View {
        HStack(spacing: SynaraSpacing.medium) {
            SynaraRoomGlyphView(room: room, tint: glyphColor, presence: presence)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.small) {
                    // One line at standard sizes, truncated in the middle so
                    // "Project - Home Management" keeps its distinguishing tail.
                    Text(room.name)
                        .font(SynaraTypography.body.weight(nameWeight))
                        .foregroundStyle(nameColor)
                        .lineLimit(SynaraDynamicTypeLayout.titleLineLimit(dynamicTypeSize))
                        .truncationMode(.middle)
                        .layoutPriority(1)
                        .accessibilityIdentifier("RoomRowTitle-\(room.id)")

                    if room.isEncrypted {
                        Image(systemName: "lock.fill")
                            .font(SynaraTypography.chipLabel)
                            .foregroundStyle(SynaraColor.tertiaryText)
                            .accessibilityLabel("Encrypted room")
                    }

                    if room.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(SynaraTypography.chipLabel)
                            .foregroundStyle(SynaraColor.tertiaryText)
                            .accessibilityLabel("Muted")
                            .accessibilityIdentifier("RoomRowMuted-\(room.id)")
                    }

                    if room.isFavorite {
                        Image(systemName: "pin.fill")
                            .font(SynaraTypography.fineMeta.weight(.semibold))
                            .foregroundStyle(SynaraColor.secondaryText)
                            .accessibilityLabel("Pinned")
                    }

                    if room.hasActiveCall {
                        Text(room.liveCallChipLabel)
                            .font(SynaraTypography.chipLabel)
                            .foregroundStyle(SynaraColor.accentText)
                            .padding(.horizontal, SynaraSpacing.small)
                            .padding(.vertical, 2)
                            .background(SynaraColor.accent.opacity(0.12), in: Capsule())
                            .accessibilityLabel(room.liveCallChipLabel)
                            .accessibilityIdentifier("RoomRowLiveCall-\(room.id)")
                    } else if peerInCall {
                        Text("In a call")
                            .font(SynaraTypography.chipLabel)
                            .foregroundStyle(SynaraColor.accentText)
                            .padding(.horizontal, SynaraSpacing.small)
                            .padding(.vertical, 2)
                            .background(SynaraColor.accent.opacity(0.12), in: Capsule())
                            .accessibilityLabel("In a call")
                            .accessibilityIdentifier("RoomRowPeerInCall-\(room.id)")
                    }

                    Spacer(minLength: 0)
                }

                // At accessibility sizes the metadata takes its own line so the
                // preview keeps the row's width.
                let stacksMetadata = SynaraDynamicTypeLayout.stacksRoomRowMetadata(dynamicTypeSize)
                let previewLayout = stacksMetadata
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: SynaraSpacing.xSmall))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: SynaraSpacing.xSmall))
                previewLayout {
                    Text(room.lastMessagePreview)
                        .font(SynaraTypography.roomPreview)
                        .foregroundStyle(previewColor)
                        .lineLimit(SynaraDynamicTypeLayout.previewLineLimit(dynamicTypeSize))
                        .layoutPriority(1)

                    if stacksMetadata == false {
                        Spacer(minLength: SynaraSpacing.xSmall)
                    }

                    HStack(spacing: SynaraSpacing.xSmall) {
                        if room.hasHighlight {
                            RoomRowCompactStatusIcon(
                                systemImage: "at",
                                accessibilityLabel: String(localized: "Mention"),
                                tint: SynaraColor.accent
                            )
                            .accessibilityIdentifier("RoomRowMentionIndicator-\(room.id)")
                        }

                        if room.requiresAgentApproval {
                            RoomRowCompactStatusIcon(
                                systemImage: "hand.raised.fill",
                                accessibilityLabel: String(localized: "Approval required"),
                                tint: SynaraColor.agent
                            )
                            .accessibilityIdentifier("RoomRowApprovalChip-\(room.id)")
                        } else if room.isAgentRoom {
                            RoomRowCompactStatusIcon(
                                systemImage: "terminal",
                                accessibilityLabel: String(localized: "Agent room"),
                                tint: SynaraColor.agent
                            )
                        }

                        if room.relativeActivity.isEmpty == false {
                            Text(room.relativeActivity)
                                .font(SynaraTypography.messageMeta.weight(hasUnreadActivity ? .medium : .regular))
                                .foregroundStyle(hasUnreadActivity ? SynaraColor.secondaryText : SynaraColor.tertiaryText)
                                .lineLimit(1)
                        }

                        if showsCountBadge {
                            SynaraUnreadBadge(count: room.unreadBadgeCount, highlighted: true)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: SynaraMetrics.roomRowMinHeight, alignment: .leading)
        .accessibilityElement(children: accessibilityChildren)
        .accessibilityLabel(rowAccessibilityLabel)
    }

    private var rowAccessibilityLabel: String {
        if peerInCall && room.hasActiveCall == false {
            return String(localized: "\(room.accessibilitySummary), In a call")
        }
        return room.accessibilitySummary
    }
}

/// Wave 3 unread gutter marker: a 3 x 16 capsule in the strongest text
/// colour, centred in the row's leading list inset of unread rows (mentions
/// included). Read and muted rows have none.
struct RoomListUnreadMarker: View {
    /// From the row's leading edge back into the middle of its
    /// `SynaraSpacing.small` list inset.
    static let gutterOffset = (SynaraSpacing.small + SynaraMetrics.unreadMarkerWidth) / 2

    static func isShown(for room: RoomSummary) -> Bool {
        room.membership != .invited && room.hasUnreadActivity && room.isMuted == false
    }

    var body: some View {
        Capsule()
            .fill(SynaraColor.headingText)
            .frame(width: SynaraMetrics.unreadMarkerWidth, height: SynaraMetrics.unreadMarkerHeight)
            .accessibilityHidden(true)
    }
}

private struct RoomRowCompactStatusIcon: View {
    let systemImage: String
    let accessibilityLabel: String
    let tint: Color
    @ScaledMetric(relativeTo: .caption) private var width: CGFloat = 16
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 20

    var body: some View {
        Image(systemName: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: width, height: height)
            .accessibilityLabel(accessibilityLabel)
    }
}

/// Invite card with Accept / Decline, shared by Rooms and the Notifications
/// invites section.
struct InviteRoomListRow: View {
    let room: RoomSummary
    let onAccept: () -> Void
    let onReject: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SynaraSpacing.small) {
            RoomListRow(room: room)

            HStack {
                Button("Accept", action: onAccept)
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint("Joins \(room.name)")
                    .accessibilityIdentifier("AcceptInvite-\(room.id)")

                Button("Decline", role: .destructive, action: onReject)
                    .buttonStyle(.bordered)
                    .accessibilityHint("Declines the invitation to \(room.name)")
                    .accessibilityIdentifier("RejectInvite-\(room.id)")
            }
        }
        .padding(SynaraSpacing.medium)
        .synaraCard(fill: SynaraColor.warning.opacity(0.08), stroke: SynaraColor.warning, depth: .layered)
    }
}

private extension RoomSummary {
    var accessibilitySummary: String {
        var parts = [name, lastMessagePreview]
        if unreadBadgeCount > 0 {
            parts.append(String(localized: "\(unreadBadgeCount) unread"))
        }
        if hasHighlight {
            parts.append(String(localized: "mentioned"))
        }
        if isFavorite {
            parts.append(String(localized: "favorite"))
        }
        if isMuted {
            parts.append(String(localized: "muted"))
        }
        if hasActiveCall {
            parts.append(liveCallChipLabel)
        }
        if isEncrypted {
            parts.append(String(localized: "encrypted"))
        }
        if requiresAgentApproval {
            parts.append(String(localized: "approval required"))
        } else if isAgentRoom {
            parts.append(String(localized: "agent room"))
        }
        if relativeActivity.isEmpty == false {
            parts.append(relativeActivity)
        }
        return parts.joined(separator: ", ")
    }

    var relativeActivity: String {
        guard lastActivityAt.timeIntervalSince1970 > 0 else {
            return ""
        }

        let isUITest = SynaraLaunchEnvironment.isUITest
        let referenceDate = isUITest ? RoomListFixtures.now : Date()

        if isUITest == false, lastActivityAt > referenceDate.addingTimeInterval(60) {
            return ""
        }

        let calendar = Calendar.current
        let formatters = SynaraTimeFormatting.formatters()
        if calendar.isDate(lastActivityAt, inSameDayAs: referenceDate) {
            return formatters.clockTime.format(lastActivityAt)
        }

        if calendar.isDateInYesterday(lastActivityAt) {
            return formatters.relativeDayName(offset: -1)
        }

        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: lastActivityAt), to: calendar.startOfDay(for: referenceDate)).day,
           days > 0,
           days < 7 {
            return formatters.weekday.format(lastActivityAt)
        }

        let isThisYear = calendar.component(.year, from: lastActivityAt) == calendar.component(.year, from: referenceDate)
        let formatter = isThisYear
            ? formatters.monthDay
            : formatters.monthDayYear
        return formatter.format(lastActivityAt)
    }
}

struct RoomListView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            RoomListView()
        }
        .environment(\.appEnvironment, AppEnvironment.mock())
    }
}

/// A custom account/filter header already provides the list's top spacing,
/// and sections sit close together (Slack density) instead of the default
/// grouped gap.
private struct RoomListTopMargin: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content
                .contentMargins(.top, 0, for: .scrollContent)
                .listSectionSpacing(SynaraMetrics.roomListSectionSpacing)
        } else {
            content
        }
    }
}

/// Owns the room list's update stream across appearances. `start` replaces
/// any running stream, so calling it on every appearance is safe, and a
/// stream stopped before its first snapshot simply starts over.
@MainActor
final class RoomListLiveUpdates {
    private var task: Task<Void, Never>?

    var isRunning: Bool {
        task != nil
    }

    func start(service: RoomListServicing, deliver: @escaping @MainActor (RoomListState) -> Void) {
        task?.cancel()
        task = Task { @MainActor in
            for await updatedState in service.roomUpdates() {
                guard Task.isCancelled == false else {
                    return
                }
                deliver(updatedState)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
