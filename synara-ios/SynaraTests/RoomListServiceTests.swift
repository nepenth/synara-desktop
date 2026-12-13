import SynaraCore
@testable import Synara
import XCTest

final class RoomListServiceTests: XCTestCase {
    func testRoomsSortByHighlightUnreadThenActivity() {
        let rooms = RoomListFixtures.small().reversed()

        let sorted = RoomListFixtures.sorted(Array(rooms))

        XCTAssertEqual(sorted.first?.id, "!project:matrix.org")
    }

    func testLargeFixtureHasStableIdentifiers() {
        let rooms = RoomListFixtures.large()

        XCTAssertEqual(rooms.count, 1000)
        XCTAssertEqual(Set(rooms.map(\.id)).count, 1000)
    }

    func testMockRoomListReturnsSortedLoadedState() async {
        let rooms = RoomListFixtures.small().reversed()
        let service = MockRoomListService(state: .loaded(Array(rooms)))

        let state = await service.loadRooms()

        XCTAssertEqual(state, .loaded(RoomListFixtures.sorted(RoomListFixtures.small())))
        XCTAssertEqual(service.loadCallCount, 1)
    }

    func testRoomDisplayNameLookupResolvesCachedNames() async {
        let service = MockRoomListService(state: .loaded(RoomListFixtures.small()))
        let state = await service.loadRooms()

        XCTAssertEqual(service.roomDisplayName(roomID: "!project:matrix.org"), "Product")
        XCTAssertEqual(
            RoomDisplayNameLookup.resolve(
                roomID: "!project:matrix.org",
                names: RoomDisplayNameLookup.names(from: state)
            ),
            "Product"
        )
        XCTAssertEqual(
            RoomDisplayNameLookup.resolve(roomID: "!missing:matrix.org", names: [:]),
            "!missing:matrix.org"
        )
    }

    func testClearCacheReturnsEmptyState() async {
        let service = MockRoomListService()

        service.clearCache()
        let state = await service.loadRooms()

        XCTAssertEqual(state, .empty)
        XCTAssertEqual(service.clearCallCount, 1)
    }

    func testMockInviteTransitionAcceptsInviteIntoJoinedRoom() async throws {
        let service = MockInviteTransitionService()

        try await service.acceptInvite(roomID: "!alerts:matrix.org")
        let state = await service.loadRooms()

        guard case let .loaded(rooms) = state else {
            XCTFail("Expected loaded rooms")
            return
        }

        XCTAssertEqual(rooms.first?.id, "!alerts:matrix.org")
        XCTAssertEqual(rooms.first?.membership, .joined)
        XCTAssertEqual(rooms.first?.lastMessagePreview, "Joined room")
    }

    func testMockInviteTransitionRejectsInviteIntoEmptyState() async throws {
        let service = MockInviteTransitionService()

        try await service.rejectInvite(roomID: "!alerts:matrix.org")
        let state = await service.loadRooms()

        XCTAssertEqual(state, .empty)
    }

    func testDefaultRoomUpdatesStreamYieldsInitialSnapshot() async {
        let service = MockInviteTransitionService()
        var updates = service.roomUpdates().makeAsyncIterator()

        let state = await updates.next()

        guard case let .loaded(rooms) = state else {
            XCTFail("Expected the default update stream to emit the initial room snapshot")
            return
        }
        XCTAssertEqual(rooms.map(\.id), ["!alerts:matrix.org"])
    }

    func testSearchFilterExcludesNonMatchingInvites() {
        let invite = RoomSummary(
            id: "!alerts:matrix.org",
            name: "Alerts",
            lastMessagePreview: "You are invited",
            unreadCount: 1,
            hasHighlight: false,
            kind: .room,
            membership: .invited,
            lastActivityAt: RoomListFixtures.now
        )
        let joined = RoomSummary(
            id: "!alice:matrix.org",
            name: "Alice",
            lastMessagePreview: "Hello from Alice",
            unreadCount: 0,
            hasHighlight: false,
            kind: .directMessage,
            membership: .joined,
            lastActivityAt: RoomListFixtures.now
        )
        let rooms = [invite, joined]

        let filtered = RoomListSearchFilter.applySearchQuery("Alice", to: rooms, invitedRooms: [invite])

        XCTAssertEqual(filtered.map(\.id), ["!alice:matrix.org"])
    }

    func testSearchFilterIncludesMatchingInvites() {
        let invite = RoomSummary(
            id: "!alerts:matrix.org",
            name: "Alerts",
            lastMessagePreview: "You are invited",
            unreadCount: 1,
            hasHighlight: false,
            kind: .room,
            membership: .invited,
            lastActivityAt: RoomListFixtures.now
        )
        let joined = RoomSummary(
            id: "!project:matrix.org",
            name: "Project",
            lastMessagePreview: "Latest update",
            unreadCount: 2,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: RoomListFixtures.now
        )
        let rooms = [invite, joined]

        let filtered = RoomListSearchFilter.applySearchQuery("Alerts", to: rooms, invitedRooms: [invite])

        XCTAssertEqual(filtered.map(\.id), ["!alerts:matrix.org"])
    }

    func testScopeFilterUnreadKeepsInvitesAndUnreadRooms() {
        let invite = RoomSummary(
            id: "!alerts:matrix.org",
            name: "Alerts",
            lastMessagePreview: "You are invited",
            unreadCount: 1,
            hasHighlight: false,
            kind: .room,
            membership: .invited,
            lastActivityAt: RoomListFixtures.now
        )
        let unread = RoomSummary(
            id: "!project:matrix.org",
            name: "Product",
            lastMessagePreview: "Mina: Here's the latest spec",
            unreadCount: 3,
            hasHighlight: true,
            kind: .room,
            membership: .joined,
            lastActivityAt: RoomListFixtures.now
        )
        let read = RoomSummary(
            id: "!general:matrix.org",
            name: "General",
            lastMessagePreview: "Kai: Project update looks good",
            unreadCount: 0,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: RoomListFixtures.now
        )

        let filtered = RoomListScopeFilter.filteredRooms(
            from: [invite, unread, read],
            filter: .unread,
            selectedSpaceID: nil,
            searchQuery: ""
        )

        XCTAssertEqual(Set(filtered.map(\.id)), Set(["!alerts:matrix.org", "!project:matrix.org"]))
    }

    func testScopeFilterMentionsExcludesNonHighlightedRooms() {
        let rooms = RoomListFixtures.small()

        let filtered = RoomListScopeFilter.filteredRooms(
            from: rooms,
            filter: .mentions,
            selectedSpaceID: nil,
            searchQuery: ""
        )

        XCTAssertTrue(filtered.allSatisfy(\.hasHighlight))
        XCTAssertEqual(filtered.map(\.id), ["!project:matrix.org"])
    }

    func testMarkedUnreadRoomIsUnreadButNotAMention() {
        let marked = RoomSummary(
            id: "!marked:matrix.org",
            name: "Marked",
            lastMessagePreview: "Saved for later",
            unreadCount: 0,
            hasHighlight: false,
            isMarkedUnread: true,
            kind: .room,
            membership: .joined,
            lastActivityAt: RoomListFixtures.now
        )

        XCTAssertEqual(RoomListScopeFilter.apply(.unread, to: [marked]).map(\.id), [marked.id])
        XCTAssertTrue(RoomListScopeFilter.apply(.mentions, to: [marked]).isEmpty)
        XCTAssertEqual(NotificationsInboxSections.make(from: [marked]).unreadRooms.map(\.id), [marked.id])
    }

    func testUnreadBadgeCountSurfacesHighlightsAndMarkedUnread() {
        let mentionOnly = RoomSummary(
            id: "!mention:matrix.org",
            name: "Mentions",
            lastMessagePreview: "Hello",
            unreadCount: 0,
            hasHighlight: true,
            kind: .room,
            membership: .joined,
            lastActivityAt: RoomListFixtures.now
        )
        let marked = RoomSummary(
            id: "!marked-badge:matrix.org",
            name: "Marked",
            lastMessagePreview: "Saved",
            unreadCount: 0,
            hasHighlight: false,
            isMarkedUnread: true,
            kind: .room,
            membership: .joined,
            lastActivityAt: RoomListFixtures.now
        )
        let ordinary = RoomSummary(
            id: "!chat:matrix.org",
            name: "Chat",
            lastMessagePreview: "Hi",
            unreadCount: 4,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: RoomListFixtures.now
        )

        XCTAssertEqual(mentionOnly.unreadBadgeCount, 1)
        XCTAssertEqual(marked.unreadBadgeCount, 1)
        XCTAssertEqual(ordinary.unreadBadgeCount, 4)
    }

    func testScopeFilterRespectsSelectedSpace() {
        let rooms = RoomListFixtures.small()

        let filtered = RoomListScopeFilter.filteredRooms(
            from: rooms,
            filter: .all,
            selectedSpaceID: "!workspace:matrix.org",
            searchQuery: ""
        )

        XCTAssertEqual(
            filtered.map(\.id),
            ["!general:matrix.org", "!project:matrix.org", "!design:matrix.org"]
        )
    }

    func testScopeFilterAgentsIncludesOnlyAgentRooms() {
        let rooms = RoomListFixtures.small()

        let filtered = RoomListScopeFilter.filteredRooms(
            from: rooms,
            filter: .agents,
            selectedSpaceID: nil,
            searchQuery: ""
        )

        XCTAssertTrue(filtered.allSatisfy(\.isAgentRoom))
        XCTAssertEqual(
            filtered.map(\.id),
            ["!agent-workflows:matrix.org", "!security-agent:matrix.org"]
        )
    }

    func testAgentRoomStaysClassifiedWithLatestAgentCardWithoutRecentActivityFlag() {
        let room = RoomSummary(
            id: "!agent:matrix.org",
            name: "Agent Workflows",
            lastMessagePreview: "Latest message",
            unreadCount: 0,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: RoomListFixtures.now,
            hasAgentActivity: false,
            latestAgentCard: RoomListFixtures.pendingAgentApprovalCard()
        )

        XCTAssertTrue(room.isAgentRoom)
    }

    func testAgentRoomRequiresRecentAgentActivity() {
        let agentRoom = RoomSummary(
            id: "!agent:matrix.org",
            name: "Agent Workflows",
            lastMessagePreview: "Approval required",
            unreadCount: 1,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: RoomListFixtures.now,
            hasAgentActivity: true
        )
        let generalRoom = RoomSummary(
            id: "!general:matrix.org",
            name: "General",
            lastMessagePreview: "Hello",
            unreadCount: 0,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: RoomListFixtures.now,
            hasAgentActivity: false
        )

        XCTAssertTrue(agentRoom.isAgentRoom)
        XCTAssertFalse(generalRoom.isAgentRoom)
    }

    func testNotificationsInboxCaughtUpWhenNoSectionsOrPendingAgents() {
        let sections = NotificationsInboxSections(
            mentions: [],
            invites: [],
            unreadRooms: []
        )

        XCTAssertTrue(NotificationsInboxSections.isCaughtUp(sections: sections, agentPendingCount: 0))
        XCTAssertFalse(NotificationsInboxSections.isCaughtUp(sections: sections, agentPendingCount: 2))
    }

    func testSpaceUnreadCountsSumUnreadRoomsPerSpace() {
        let rooms = RoomListFixtures.small()

        let counts = RoomListSpaceGrouping.unreadCountsBySpaceID(from: rooms)

        XCTAssertEqual(counts["!workspace:matrix.org"], 10)
        XCTAssertEqual(counts["!ops:matrix.org"], 4)
    }

    func testSpaceChannelGroupsUsePrimaryParentSpace() {
        let rooms = RoomListFixtures.small().filter { $0.kind == .room }

        let groups = RoomListSpaceGrouping.spaceChannelGroups(from: rooms)

        XCTAssertEqual(groups.map(\.space.name), ["Ops", "Workspace"])
        XCTAssertEqual(
            groups.first(where: { $0.space.id == "!workspace:matrix.org" })?.rooms.map(\.id),
            ["!general:matrix.org", "!project:matrix.org", "!design:matrix.org"]
        )
        XCTAssertEqual(
            groups.first(where: { $0.space.id == "!ops:matrix.org" })?.rooms.map(\.id),
            ["!security:matrix.org", "!agent-workflows:matrix.org", "!security-agent:matrix.org"]
        )
    }

    func testUngroupedChannelRoomsExcludeParentedChannels() {
        let rooms = RoomListFixtures.small().filter { $0.kind == .room }

        let ungrouped = RoomListSpaceGrouping.ungroupedChannelRooms(from: rooms)

        XCTAssertTrue(ungrouped.isEmpty)
    }

    func testRoomSummarySpaceConveniencesExposePrimaryParent() {
        let room = RoomListFixtures.small().first { $0.id == "!general:matrix.org" }

        XCTAssertEqual(room?.parentSpaceID, "!workspace:matrix.org")
        XCTAssertEqual(room?.spaceName, "Workspace")
    }

    func testSelectedSpaceNameResolvesFromSpaceSummaries() {
        let spaces = Array(Set(RoomListFixtures.small().flatMap(\.parentSpaces)))

        XCTAssertEqual(
            RoomListSpaceGrouping.selectedSpaceName(in: spaces, selectedSpaceID: "!ops:matrix.org"),
            "Ops"
        )
        XCTAssertNil(RoomListSpaceGrouping.selectedSpaceName(in: spaces, selectedSpaceID: nil))
    }

    func testNotificationBadgeSummaryMatchesSharedContractFixture() {
        let summary = NotificationBadgeSummary.summarizeNotifications(
            NotificationSummaryInput(
                unreadCounts: [
                    BadgeUnreadSource(total: 4, highlight: 2),
                    BadgeUnreadSource(total: 3),
                ],
                laterActiveCount: 5,
                inviteCount: 2,
                agentApprovalCount: 1
            )
        )

        XCTAssertEqual(summary?.appBadgeCount, 10)
        XCTAssertEqual(summary?.inboxBadgeCount, 8)
        XCTAssertEqual(summary?.laterActiveCount, 5)
        XCTAssertEqual(summary?.inviteCount, 2)
        XCTAssertEqual(summary?.agentApprovalCount, 1)
        XCTAssertEqual(summary?.highlightCount, 2)
        XCTAssertEqual(summary?.unreadCount, 3)
    }

    func testNotificationBadgeSummaryClampsInvalidCounts() {
        let summary = NotificationBadgeSummary.summarizeNotifications(
            NotificationSummaryInput(
                unreadCounts: [
                    BadgeUnreadSource(total: -1, highlight: -2),
                    BadgeUnreadSource(total: 3),
                ],
                laterActiveCount: 2,
                inviteCount: -1,
                agentApprovalCount: -4
            )
        )

        XCTAssertEqual(summary?.appBadgeCount, 5)
        XCTAssertEqual(summary?.inboxBadgeCount, 2)
        XCTAssertEqual(summary?.highlightCount, 0)
        XCTAssertEqual(summary?.unreadCount, 3)
    }

    func testNotificationBadgeSummaryCountsZeroHighlightAsOrdinaryUnread() {
        let summary = NotificationBadgeSummary.summarizeNotifications(
            NotificationSummaryInput(
                unreadCounts: [
                    BadgeUnreadSource(total: 5, highlight: 0),
                    BadgeUnreadSource(total: 2, highlight: 1),
                ]
            )
        )

        XCTAssertEqual(summary?.appBadgeCount, 6)
        XCTAssertEqual(summary?.highlightCount, 1)
        XCTAssertEqual(summary?.unreadCount, 5)
    }

    func testNotificationsInboxSectionsPartitionRooms() {
        let rooms = [
            RoomSummary(
                id: "!project:matrix.org",
                name: "Product",
                lastMessagePreview: "Mention",
                unreadCount: 3,
                hasHighlight: true,
                kind: .room,
                membership: .joined,
                lastActivityAt: RoomListFixtures.now
            ),
            RoomSummary(
                id: "!alerts:matrix.org",
                name: "Alerts",
                lastMessagePreview: "Invite",
                unreadCount: 1,
                hasHighlight: true,
                kind: .room,
                membership: .invited,
                lastActivityAt: RoomListFixtures.now
            ),
            RoomSummary(
                id: "!general:matrix.org",
                name: "General",
                lastMessagePreview: "Unread only",
                unreadCount: 2,
                hasHighlight: false,
                kind: .room,
                membership: .joined,
                lastActivityAt: RoomListFixtures.now
            ),
            RoomSummary(
                id: "!design:matrix.org",
                name: "Design",
                lastMessagePreview: "Read",
                unreadCount: 0,
                hasHighlight: false,
                kind: .room,
                membership: .joined,
                lastActivityAt: RoomListFixtures.now
            ),
        ]

        let sections = NotificationsInboxSections.make(from: rooms)

        XCTAssertEqual(sections.mentions.map(\.id), ["!project:matrix.org"])
        XCTAssertEqual(sections.invites.map(\.id), ["!alerts:matrix.org"])
        XCTAssertEqual(sections.unreadRooms.map(\.id), ["!general:matrix.org"])
        XCTAssertEqual(NotificationsInboxSections.notificationRooms(from: rooms).count, 3)
    }

    /// Space groups collapse per space and stay that way across launches,
    /// next to the fixed sections (review-2 IOSS-2).
    func testCollapsedSpaceSectionsPersistPerSpace() throws {
        let suite = "RoomListSectionCollapseTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(RoomListSectionCollapse.stored(defaults: defaults), [])

        let collapsed: Set<String> = [RoomListSectionKey.space("!eng:example.org"), RoomListSectionKey.directs]
        RoomListSectionCollapse.persist(collapsed, defaults: defaults)

        XCTAssertEqual(RoomListSectionCollapse.stored(defaults: defaults), collapsed)
        XCTAssertFalse(
            RoomListSectionCollapse.stored(defaults: defaults).contains(RoomListSectionKey.space("!design:example.org"))
        )
    }

    func testTabBadgeCountsUseRoomListState() {
        let badges = TabBadgeCounts.make(from: RoomListFixtures.small())

        XCTAssertEqual(badges.activity, 8)
        XCTAssertEqual(badges.rooms, 13)
    }

    func testAppIconBadgeCountsConversationsAndOmitsInvitesAndAgent() {
        let rooms = [
            RoomSummary(
                id: "!mentions:matrix.org",
                name: "Mentions",
                lastMessagePreview: "ping",
                unreadCount: 4,
                hasHighlight: true,
                kind: .room,
                membership: .joined,
                lastActivityAt: RoomListFixtures.now
            ),
            RoomSummary(
                id: "!unread:matrix.org",
                name: "Unread",
                lastMessagePreview: "hello",
                unreadCount: 3,
                hasHighlight: false,
                kind: .room,
                membership: .joined,
                lastActivityAt: RoomListFixtures.now,
                unreadNotificationCount: 3
            ),
            RoomSummary(
                id: "!invite:matrix.org",
                name: "Invite",
                lastMessagePreview: "Invite",
                unreadCount: 1,
                hasHighlight: true,
                kind: .room,
                membership: .invited,
                lastActivityAt: RoomListFixtures.now
            ),
        ]
        let laterItems = [
            SynaraLaterListItem(
                id: "saved-active",
                roomID: "!unread:matrix.org",
                eventID: "$one",
                kind: .saved,
                dueTs: nil,
                completedAt: nil,
                createdAt: 1,
                isCompleted: false
            ),
            SynaraLaterListItem(
                id: "saved-done",
                roomID: "!unread:matrix.org",
                eventID: "$two",
                kind: .saved,
                dueTs: nil,
                completedAt: 2,
                createdAt: 1,
                isCompleted: true
            ),
        ]

        // Saved items without a due time stay off the icon.
        XCTAssertEqual(NotificationBadgeSummary.dueReminderCount(from: laterItems), 0)
        // One per conversation: the mention room adds 1, not its 4 unread,
        // and the room with 3 notifying messages adds 1.
        XCTAssertEqual(NotificationBadgeSummary.appBadgeCount(from: rooms), 2)
        XCTAssertEqual(
            NotificationBadgeSummary.summarizeNotifications(
                NotificationSummaryInput(
                    unreadCounts: NotificationBadgeSummary.unreadSources(from: rooms),
                    laterActiveCount: 1,
                    inviteCount: 8,
                    agentApprovalCount: 9
                )
            )?.inboxBadgeCount,
            18
        )
        XCTAssertEqual(
            NotificationBadgeSummary.appIconBadgeCount(
                roomListState: .loaded(rooms),
                laterItems: laterItems
            ),
            2
        )
        XCTAssertNil(
            NotificationBadgeSummary.appIconBadgeCount(
                roomListState: .loading,
                laterItems: laterItems
            )
        )
        XCTAssertEqual(
            NotificationBadgeSummary.appIconBadgeCount(
                roomListState: .empty,
                laterItems: []
            ),
            0
        )
        XCTAssertEqual(NotificationBadgeSummary.roomsTabBadgeCount(from: rooms), 4)
    }

    func testAppIconBadgeSkipsMutedSpacesAndQuietRoomsAndCountsBusyRoomOnce() throws {
        func room(
            _ id: String,
            unread: Int = 0,
            notifying: Int = 0,
            highlight: Bool = false,
            marked: Bool = false,
            kind: RoomSummary.RoomKind = .room,
            membership: RoomSummary.Membership = .joined,
            mode: SynaraRoomNotificationMode = .default
        ) -> RoomSummary {
            RoomSummary(
                id: id,
                name: id,
                lastMessagePreview: "",
                unreadCount: unread,
                hasHighlight: highlight,
                isMarkedUnread: marked,
                kind: kind,
                membership: membership,
                lastActivityAt: RoomListFixtures.now,
                notificationMode: mode,
                unreadNotificationCount: notifying
            )
        }
        let rooms = [
            room("!muted:x", unread: 9, notifying: 9, highlight: true, mode: .mute),
            room("!space:x", unread: 2, notifying: 2, kind: .space),
            room("!quiet:x", unread: 12, mode: .mentionsOnly),
            room("!busy:x", unread: 40, notifying: 40),
            room("!mention:x", unread: 7, highlight: true, mode: .mentionsOnly),
            room("!marked:x", marked: true),
            room("!invite:x", unread: 1, notifying: 1, highlight: true, membership: .invited),
            room("!dm:x", unread: 2, notifying: 2, kind: .directMessage),
            room("!read:x"),
        ]

        let summary = NotificationBadgeSummary.appIconBadge(from: rooms)
        XCTAssertEqual(summary.count, 4)
        XCTAssertEqual(summary.attentionRoomIds, ["!busy:x", "!mention:x", "!marked:x", "!dm:x"])
    }

    func testAppIconBadgeAddsOnlyDueUncompletedReminders() {
        let now = Date(timeIntervalSince1970: 10)
        func item(_ id: String, kind: SynaraLaterItem.Kind, due: Int?, completed: Bool = false) -> SynaraLaterListItem {
            SynaraLaterListItem(
                id: id,
                roomID: "!room:x",
                eventID: "$\(id)",
                kind: kind,
                dueTs: due,
                completedAt: completed ? 9_000 : nil,
                createdAt: 1,
                isCompleted: completed
            )
        }
        let items = [
            item("saved", kind: .saved, due: nil),
            item("due", kind: .reminder, due: 5_000),
            item("due-now", kind: .reminder, due: 10_000),
            item("future", kind: .reminder, due: 20_000),
            item("done", kind: .reminder, due: 5_000, completed: true),
        ]

        XCTAssertEqual(NotificationBadgeSummary.dueReminderCount(from: items, now: now), 2)
        XCTAssertEqual(
            NotificationBadgeSummary.appIconBadgeCount(roomListState: .empty, laterItems: items, now: now),
            2
        )
    }

    func testAgentPendingInboxBuildsRowsFromLatestAgentCard() {
        let rooms = RoomListFixtures.small()
        let pending = AgentPendingInbox.pendingApprovals(from: rooms)

        XCTAssertEqual(pending.count, 2)
        XCTAssertEqual(pending.first?.roomID, "!security-agent:matrix.org")
        XCTAssertEqual(pending.first?.title, "Access review required")
        XCTAssertEqual(pending.first?.eventID, "$agent-access-approval:matrix.org")
        XCTAssertEqual(pending.last?.roomID, "!agent-workflows:matrix.org")
        XCTAssertEqual(pending.last?.title, "Deploy approval required")
        XCTAssertEqual(pending.last?.eventID, "$agent-deploy-approval:matrix.org")
    }

    func testRoomSummaryRequiresAgentApprovalFromLatestCard() {
        let rooms = RoomListFixtures.small()
        let agentRoom = rooms.first { $0.id == "!agent-workflows:matrix.org" }
        let generalRoom = rooms.first { $0.id == "!general:matrix.org" }

        XCTAssertEqual(agentRoom?.requiresAgentApproval, true)
        XCTAssertEqual(generalRoom?.requiresAgentApproval, false)
    }

    func testAgentCardRequiresUserApprovalWhenApproveActionsPresent() throws {
        let card = try SynaraAgentCard(
            title: "Review deploy",
            status: "pending",
            summary: "Needs your review",
            actions: [
                SynaraAgentCardAction(id: "approve", title: "Approve", kind: "approve", prompt: "ok"),
                SynaraAgentCardAction(id: "reject", title: "Reject", kind: "reject", prompt: "no"),
            ]
        )

        XCTAssertTrue(card.requiresUserApproval)
    }

    func testMockRoomListStreamYieldsMultipleStates() async {
        let initialRooms = RoomListFixtures.small()
        let updatedRooms = [
            RoomSummary(
                id: "!new:matrix.org",
                name: "New room",
                lastMessagePreview: "Fresh activity",
                unreadCount: 2,
                hasHighlight: true,
                kind: .room,
                membership: .joined,
                lastActivityAt: RoomListFixtures.now
            ),
        ] + initialRooms
        let service = MockRoomListService(state: .loaded(initialRooms))
        service.updateStates = [
            .loaded(initialRooms),
            .loaded(updatedRooms),
        ]

        var states: [RoomListState] = []
        for await state in service.roomUpdates() {
            states.append(state)
        }

        XCTAssertEqual(states.count, 2)
        guard case let .loaded(firstBatch) = states[0],
              case let .loaded(secondBatch) = states[1]
        else {
            XCTFail("Expected loaded room list states")
            return
        }
        XCTAssertEqual(firstBatch.count, initialRooms.count)
        XCTAssertEqual(secondBatch.first?.id, "!new:matrix.org")
    }

    func testRoomActivityTimestampIsMonotonicAcrossPartialAndStaleSnapshots() {
        let previous = RoomListFixtures.now.addingTimeInterval(-120)
        let staleLatest = previous.addingTimeInterval(-600)

        XCTAssertEqual(RoomActivityTimestamp.resolve(latest: nil, previous: previous), previous)
        XCTAssertEqual(RoomActivityTimestamp.resolve(latest: staleLatest, previous: previous), previous)
        XCTAssertEqual(
            RoomActivityTimestamp.resolve(latest: RoomListFixtures.now, previous: previous),
            RoomListFixtures.now
        )
        XCTAssertEqual(RoomActivityTimestamp.resolve(latest: nil, previous: nil), .distantPast)
    }

    func testFavoritesPartitionSeparatesTaggedJoinedRoomsFromRemaining() {
        let favorite = makeActivityRoom(id: "!fav:matrix.org", name: "Fav", activity: RoomListFixtures.now)
            .withFavorite(true)
        let remaining = makeActivityRoom(id: "!room:matrix.org", name: "Room", activity: RoomListFixtures.now)
        let taggedInvite = RoomSummary(
            id: "!invite:matrix.org",
            name: "Invite",
            lastMessagePreview: "Invited",
            unreadCount: 0,
            hasHighlight: false,
            kind: .room,
            membership: .invited,
            lastActivityAt: RoomListFixtures.now,
            isFavorite: true
        )
        let partition = RoomListFavorites.partition(from: [remaining, favorite, taggedInvite])

        XCTAssertEqual(partition.favorites.map(\.id), ["!fav:matrix.org"])
        XCTAssertEqual(partition.remaining.map(\.id), ["!room:matrix.org", "!invite:matrix.org"])
    }

    func testRoomListSortUsesCoreNameRulesSharedWithDesktop() {
        let rooms = [
            makeActivityRoom(id: "!z:matrix.org", name: "#zeta", activity: .distantPast),
            makeActivityRoom(id: "!b:matrix.org", name: "beta", activity: .distantPast),
            makeActivityRoom(id: "!a:matrix.org", name: "Alpha", activity: .distantPast),
        ]

        XCTAssertEqual(
            RoomListFavorites.sorted(rooms, order: .name).map(\.id),
            ["!a:matrix.org", "!b:matrix.org", "!z:matrix.org"]
        )
        // Rooms with no latest event keep the snapshot order, which Core takes
        // from the SDK's server-recency order, instead of going alphabetical.
        XCTAssertEqual(
            RoomListFavorites.sorted(rooms, order: .recent).map(\.id),
            ["!z:matrix.org", "!b:matrix.org", "!a:matrix.org"]
        )
    }

    func testRoomListSortLeadsWithInvitesWithoutTimestamps() {
        let invite = RoomSummary(
            id: "!invite:matrix.org",
            name: "Zulu invite",
            lastMessagePreview: "Invited by Eve",
            unreadCount: 0,
            hasHighlight: false,
            kind: .room,
            membership: .invited,
            lastActivityAt: .distantPast
        )
        let rooms = [
            makeActivityRoom(id: "!b:matrix.org", name: "Beta", activity: RoomListFixtures.now),
            invite,
            makeActivityRoom(id: "!a:matrix.org", name: "Alpha", activity: RoomListFixtures.now.addingTimeInterval(-60)),
        ]

        XCTAssertEqual(
            RoomListFavorites.sorted(rooms, order: .recent).map(\.id),
            ["!invite:matrix.org", "!b:matrix.org", "!a:matrix.org"]
        )
        XCTAssertEqual(
            RoomListFavorites.sorted(rooms, order: .name).map(\.id),
            ["!invite:matrix.org", "!a:matrix.org", "!b:matrix.org"]
        )
    }

    func testRoomListSortOrdersByNameAndRecentActivity() {
        let rooms = [
            makeActivityRoom(id: "!b:matrix.org", name: "Zeta", activity: RoomListFixtures.now.addingTimeInterval(-60)),
            makeActivityRoom(id: "!a:matrix.org", name: "Alpha", activity: RoomListFixtures.now.addingTimeInterval(-600)),
            makeActivityRoom(id: "!none:matrix.org", name: "None", activity: .distantPast),
        ]

        XCTAssertEqual(
            RoomListFavorites.sorted(rooms, order: .name).map(\.id),
            ["!a:matrix.org", "!none:matrix.org", "!b:matrix.org"]
        )
        XCTAssertEqual(
            RoomListFavorites.sorted(rooms, order: .recent).map(\.id),
            ["!b:matrix.org", "!a:matrix.org", "!none:matrix.org"]
        )
        XCTAssertEqual(RoomListSortOrder.defaultOrder, .recent)
        XCTAssertEqual(RoomListSortOrder.storageKey, "synara.roomListSort")
        XCTAssertEqual(RoomListSortSection.favorites.storageKey, "synara.roomListSort.favorites")
        XCTAssertEqual(RoomListSortSection.rooms.storageKey, "synara.roomListSort.rooms")
        XCTAssertEqual(RoomListSortSection.directs.storageKey, "synara.roomListSort.directs")
    }

    func testSectionSortPreferencesAreIndependentAndFallBackToLegacyKey() {
        let suite = "synara.roomListSort.test.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("Could not create UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(RoomListSortOrder.stored(for: .favorites, defaults: defaults), .recent)
        RoomListSortOrder.persist(.name, for: .favorites, defaults: defaults)
        XCTAssertEqual(RoomListSortOrder.stored(for: .favorites, defaults: defaults), .name)
        XCTAssertEqual(RoomListSortOrder.stored(for: .rooms, defaults: defaults), .recent)

        defaults.set("name", forKey: RoomListSortOrder.storageKey)
        XCTAssertEqual(RoomListSortOrder.stored(for: .rooms, defaults: defaults), .name)
        XCTAssertEqual(RoomListSortOrder.stored(for: .favorites, defaults: defaults), .name)

        RoomListSortOrder.persist(.recent, for: .favorites, defaults: defaults)
        XCTAssertEqual(RoomListSortOrder.stored(for: .favorites, defaults: defaults), .recent)
        XCTAssertEqual(RoomListSortOrder.stored(for: .rooms, defaults: defaults), .name)
    }

    func testRoomListViewReplacedRecentTwentyFourHourSectionWithFavoritesAndSort() throws {
        let root = Self.repositoryRoot()
        let view = try String(
            contentsOfFile: "\(root)/synara-ios/Synara/Features/RoomListView.swift",
            encoding: .utf8
        )
        let service = try String(
            contentsOfFile: "\(root)/synara-ios/Synara/Services/RoomListService.swift",
            encoding: .utf8
        )
        XCTAssertFalse(view.contains("Recent activity (24h)"))
        XCTAssertFalse(service.contains("enum RoomListRecentActivity"))
        XCTAssertFalse(service.contains("TimeInterval = 86400"))
        XCTAssertTrue(view.contains("Pinned"))
        XCTAssertTrue(view.contains("Recent & Pinned"))
        XCTAssertTrue(view.contains("RoomListSortMenu"))
        XCTAssertTrue(view.contains("Pin room"))
        XCTAssertTrue(view.contains("Mark as low priority"))
        XCTAssertTrue(service.contains("synara.roomListSort"))
        // Room folders: sections come from Core's folders and its section
        // rule; the view only lays them out and offers the folder actions.
        XCTAssertTrue(service.contains("roomSectionPlacement(input:"))
        XCTAssertTrue(service.contains("RoomListSnapshotDto.folders"))
        XCTAssertTrue(view.contains("RoomListFolders.sections("))
        XCTAssertTrue(service.contains("RoomListSectionKey.folder("))
        XCTAssertTrue(view.contains("\"Move to folder\""))
        XCTAssertTrue(view.contains("\"New folder…\""))
        XCTAssertTrue(view.contains("\"Remove from folder\""))
        XCTAssertTrue(view.contains("\"Delete folder\""))
        XCTAssertTrue(view.contains("Its rooms go back to Rooms."))
        XCTAssertFalse(view.contains("isFavorite == false && room.folderID"), "the section rule stays in Core")
    }

    @MainActor
    func testLiveUpdatesStartOverWhenStoppedBeforeTheFirstSnapshot() async {
        // Opening a room from a notification can hide the list before its
        // first snapshot. Going back must start the stream again and show
        // the rooms instead of the loading skeleton.
        let service = FirstSubscriptionStallsRoomListService(state: .loaded(RoomListFixtures.small()))
        let updates = RoomListLiveUpdates()
        var delivered: [RoomListState] = []

        updates.start(service: service) { delivered.append($0) }
        await Task.yield()
        updates.stop()
        XCTAssertTrue(delivered.isEmpty)
        XCTAssertFalse(updates.isRunning)

        let received = expectation(description: "rooms after reappearing")
        updates.start(service: service) { state in
            delivered.append(state)
            received.fulfill()
        }
        await fulfillment(of: [received], timeout: 2)
        XCTAssertEqual(delivered, [.loaded(RoomListFixtures.small())])
        XCTAssertEqual(service.subscriptionCount, 2)
        updates.stop()
    }

    func testRoomListRestartsUpdatesOnEveryAppearanceWhateverItsState() throws {
        let view = try String(
            contentsOfFile: "\(Self.repositoryRoot())/synara-ios/Synara/Features/RoomListView.swift",
            encoding: .utf8
        )
        XCTAssertFalse(view.contains("hasStartedInitialLoad"))
        XCTAssertFalse(view.contains("startRoomUpdatesIfReady(for: state)"))
        XCTAssertTrue(view.contains("liveUpdates.stop()"))
        XCTAssertTrue(view.contains("final class RoomListLiveUpdates"))
    }

    func testRowMappingCarriesSpacesAndLowPriorityFromCore() {
        func row(
            _ id: String,
            isDirect: Bool = false,
            isSpace: Bool = false,
            isLowPriority: Bool = false,
            isAgentRoom: Bool = false
        ) -> SharedCoreRoomListRows.RoomRow {
            SharedCoreRoomListRows.RoomRow(
                roomId: id,
                name: id,
                avatarUrl: nil,
                membership: .join,
                isDirect: isDirect,
                unreadCount: 0,
                highlightCount: 0,
                markedUnread: false,
                lastActivityTs: nil,
                lastMessagePreview: nil,
                lastMessageIsAgentApproval: false,
                isFavorite: false,
                isCall: false,
                hasActiveCall: false,
                activeCallParticipantCount: 0,
                directUserId: nil,
                encryptionStatus: .unknown,
                isSpace: isSpace,
                isLowPriority: isLowPriority,
                isAgentRoom: isAgentRoom
            )
        }
        let rooms = SharedCoreRoomListRows.rooms(
            rooms: [
                row("!space:example.org", isSpace: true),
                row("!quiet:example.org", isLowPriority: true),
                row("!dm:example.org", isDirect: true),
                row("!room:example.org"),
                row("!agent-ops:example.org", isAgentRoom: true),
            ],
            invites: [],
            spaceParents: []
        )
        let byID = Dictionary(uniqueKeysWithValues: rooms.map { ($0.id, $0) })
        XCTAssertEqual(byID["!space:example.org"]?.kind, .space)
        XCTAssertEqual(byID["!dm:example.org"]?.kind, .directMessage)
        XCTAssertEqual(byID["!room:example.org"]?.kind, .room)
        XCTAssertEqual(byID["!quiet:example.org"]?.isLowPriority, true)
        XCTAssertEqual(byID["!room:example.org"]?.isLowPriority, false)
        XCTAssertEqual(byID["!agent-ops:example.org"]?.isAgentRoom, true)
        XCTAssertEqual(byID["!room:example.org"]?.isAgentRoom, false)
        XCTAssertEqual(
            RoomListScopeFilter.filteredRooms(
                from: rooms,
                filter: .agents,
                selectedSpaceID: nil,
                searchQuery: ""
            ).map(\.id),
            ["!agent-ops:example.org"],
            "the Agents filter lists Core's agent rooms"
        )
    }

    func testSectionsKeepSpacesOutOfChannelsAndLowPriorityLast() {
        let now = RoomListFixtures.now
        let space = RoomSummary(
            id: "!space:example.org",
            name: "Synara Team",
            lastMessagePreview: "",
            unreadCount: 0,
            hasHighlight: false,
            kind: .space,
            membership: .joined,
            lastActivityAt: now
        )
        let quiet = RoomSummary(
            id: "!quiet:example.org",
            name: "Quiet corner",
            lastMessagePreview: "",
            unreadCount: 0,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: now,
            isLowPriority: true
        )
        let quietDM = RoomSummary(
            id: "!quiet-dm:example.org",
            name: "Quiet DM",
            lastMessagePreview: "",
            unreadCount: 0,
            hasHighlight: false,
            kind: .directMessage,
            membership: .joined,
            lastActivityAt: now,
            isLowPriority: true
        )
        let favoriteQuiet = RoomSummary(
            id: "!fav-quiet:example.org",
            name: "Pinned",
            lastMessagePreview: "",
            unreadCount: 0,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: now,
            isFavorite: true,
            isLowPriority: true
        )
        let channel = makeActivityRoom(id: "!channel:example.org", name: "Channel", activity: now)

        let sections = RoomListFavorites.sections(from: [space, quiet, quietDM, favoriteQuiet, channel])

        XCTAssertEqual(sections.favorites.map(\.id), ["!fav-quiet:example.org"], "pinned surfaces in top lens even if low priority")
        XCTAssertEqual(sections.channels.map(\.id), ["!channel:example.org"], "no space and no low-priority room")
        XCTAssertEqual(sections.directs.map(\.id), [])
        XCTAssertEqual(
            Set(sections.lowPriority.map(\.id)),
            ["!quiet:example.org", "!quiet-dm:example.org", "!fav-quiet:example.org"]
        )
    }

    func testRecentAndPinnedWindowExcludesLowPriorityAndOldUnreadAndDeduplicates() {
        let now = RoomListFixtures.now
        let pinnedStaleUnread = RoomSummary(
            id: "!pinned-stale:example.org",
            name: "Pinned Stale",
            lastMessagePreview: "",
            unreadCount: 3,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: now.addingTimeInterval(-30 * 24 * 3600),
            isFavorite: true
        )
        let pinnedAndRecent = RoomSummary(
            id: "!pinned-recent:example.org",
            name: "Pinned Recent",
            lastMessagePreview: "",
            unreadCount: 0,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: now.addingTimeInterval(-3600),
            isFavorite: true
        )
        let recentRoom = makeActivityRoom(
            id: "!recent:example.org",
            name: "Recent",
            activity: now.addingTimeInterval(-2 * 24 * 3600)
        )
        let oldUnread = RoomSummary(
            id: "!old-unread:example.org",
            name: "Old Unread",
            lastMessagePreview: "",
            unreadCount: 5,
            hasHighlight: true,
            kind: .room,
            membership: .joined,
            lastActivityAt: now.addingTimeInterval(-10 * 24 * 3600)
        )
        let recentLowPriority = RoomSummary(
            id: "!lowpri-recent:example.org",
            name: "Noisy Bot",
            lastMessagePreview: "",
            unreadCount: 2,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: now.addingTimeInterval(-60),
            isLowPriority: true
        )

        let sections = RoomListFavorites.sections(
            from: [pinnedStaleUnread, pinnedAndRecent, recentRoom, oldUnread, recentLowPriority],
            recentPinnedEnabled: true,
            recentPinnedDays: 7,
            sortOrder: .recent,
            now: now
        )

        XCTAssertEqual(
            sections.favorites.map(\.id),
            ["!pinned-recent:example.org", "!pinned-stale:example.org", "!recent:example.org"],
            "pinned rooms lead (including stale unread), then unpinned recent; old unread and low-priority excluded; deduplicated"
        )
        XCTAssertTrue(sections.channels.map(\.id).contains("!pinned-recent:example.org"))
        XCTAssertTrue(sections.channels.map(\.id).contains("!recent:example.org"))
        XCTAssertTrue(sections.lowPriority.map(\.id).contains("!lowpri-recent:example.org"))
    }

    func testCoreOrderPutsLowPriorityRoomsLast() {
        let now = RoomListFixtures.now
        let quiet = RoomSummary(
            id: "!quiet:example.org",
            name: "Aardvark",
            lastMessagePreview: "",
            unreadCount: 0,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: now,
            isLowPriority: true
        )
        let older = makeActivityRoom(id: "!older:example.org", name: "Zulu", activity: now.addingTimeInterval(-600))
        XCTAssertEqual(
            RoomListFavorites.sorted([quiet, older], order: .recent).map(\.id),
            ["!older:example.org", "!quiet:example.org"]
        )
        XCTAssertEqual(
            RoomListFavorites.sorted([quiet, older], order: .name).map(\.id),
            ["!older:example.org", "!quiet:example.org"]
        )
    }

    func testEmptyListBeforeTheFirstSyncIsLoadingNotEmpty() {
        let room = makeActivityRoom(id: "!room:example.org", name: "Room", activity: RoomListFixtures.now)
        XCTAssertEqual(SharedCoreRoomListService.state(rooms: [], loading: .notLoaded), .loading)
        XCTAssertEqual(
            SharedCoreRoomListService.state(rooms: [], loading: .loaded(maximumNumberOfRooms: 0)),
            .empty
        )
        XCTAssertEqual(
            SharedCoreRoomListService.state(rooms: [room], loading: .notLoaded),
            .loaded([room]),
            "cached rooms show while the first sync runs"
        )
    }

    private func makeActivityRoom(id: String, name: String, activity: Date) -> RoomSummary {
        RoomSummary(
            id: id,
            name: name,
            lastMessagePreview: "Activity",
            unreadCount: 0,
            hasHighlight: false,
            kind: .room,
            membership: .joined,
            lastActivityAt: activity
        )
    }

    private static func repositoryRoot() -> String {
        var url = URL(fileURLWithPath: #filePath)
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("synara-ios").path) {
                return url.path
            }
        }
        return url.path
    }
}

private extension RoomSummary {
    func withFavorite(_ isFavorite: Bool) -> RoomSummary {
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
            isCall: isCall,
            hasActiveCall: hasActiveCall,
            activeCallParticipantCount: activeCallParticipantCount
        )
    }
}

/// The first subscription never yields, like a stream cancelled before its
/// first load finished; later subscriptions yield the current state.
private final class FirstSubscriptionStallsRoomListService: RoomListServicing {
    private let state: RoomListState
    private(set) var subscriptionCount = 0

    init(state: RoomListState) {
        self.state = state
    }

    func loadRooms() async -> RoomListState {
        state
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

    func roomUpdates() -> AsyncStream<RoomListState> {
        subscriptionCount += 1
        let stalls = subscriptionCount == 1
        let state = state
        return AsyncStream { continuation in
            if stalls == false {
                continuation.yield(state)
            }
        }
    }

    func clearCache() {}
}
