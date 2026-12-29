import XCTest
import SynaraCore
@testable import Synara

final class RoomUnreadPresentationTests: XCTestCase {
    func testInvitedRoomsAlwaysShowUnreadAndHighlight() {
        let unread = SynaraCore.roomUnreadPresentation(
            membership: .invited,
            numUnreadMessages: .max,
            numUnreadNotifications: .max,
            numUnreadMentions: .max,
            isMarkedUnread: true
        )

        XCTAssertEqual(unread.unreadCount, 1)
        XCTAssertTrue(unread.hasHighlight)
    }

    func testUnreadCountUsesTheLargerCanonicalSDKCounter() {
        let notificationCount = SynaraCore.roomUnreadPresentation(
            membership: .joined,
            numUnreadMessages: 4,
            numUnreadNotifications: 6,
            numUnreadMentions: 0,
            isMarkedUnread: false
        )
        let messageCount = SynaraCore.roomUnreadPresentation(
            membership: .joined,
            numUnreadMessages: 7,
            numUnreadNotifications: 3,
            numUnreadMentions: 0,
            isMarkedUnread: false
        )

        XCTAssertEqual(notificationCount.unreadCount, 6)
        XCTAssertEqual(messageCount.unreadCount, 7)
        XCTAssertFalse(notificationCount.hasHighlight)
        XCTAssertFalse(messageCount.hasHighlight)
    }

    func testMarkedUnreadShowsAtLeastOneBadgeWhenCountsAreZero() {
        let unread = SynaraCore.roomUnreadPresentation(
            membership: .joined,
            numUnreadMessages: 0,
            numUnreadNotifications: 0,
            numUnreadMentions: 0,
            isMarkedUnread: true
        )

        XCTAssertEqual(unread.unreadCount, 1)
        XCTAssertFalse(unread.hasHighlight)
    }

    func testCanonicalMentionCountSetsHighlightState() {
        let mentionUnread = SynaraCore.roomUnreadPresentation(
            membership: .joined,
            numUnreadMessages: 0,
            numUnreadNotifications: 0,
            numUnreadMentions: 1,
            isMarkedUnread: false
        )

        XCTAssertEqual(mentionUnread.unreadCount, 0)
        XCTAssertTrue(mentionUnread.hasHighlight)
    }

    func testGeneratedCoreBindingExecutesAndPreservesFullWidthJoinedCount() {
        let presentation = SynaraCore.roomUnreadPresentation(
            membership: .joined,
            numUnreadMessages: .max,
            numUnreadNotifications: 1,
            numUnreadMentions: 0,
            isMarkedUnread: false
        )

        XCTAssertEqual(presentation.unreadCount, .max)
        XCTAssertFalse(presentation.hasHighlight)
    }
}
