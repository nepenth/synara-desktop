import XCTest
import UserNotifications
@testable import Synara

final class NotificationDeliveryCoordinatorTests: XCTestCase {
    func testDeadlineFallbackCannotRestoreUnverifiedApprovalCategory() {
        let gateway = UNMutableNotificationContent()
        gateway.categoryIdentifier = "synara.agent-approval"
        gateway.interruptionLevel = .critical
        gateway.body = "Private command"
        let fallback = SynaraNotificationPresentationPolicy.fallback(from: gateway)
        let coordinator = NotificationDeliveryCoordinator()
        var delivered: [UNNotificationContent] = []
        let requestID = coordinator.begin(content: fallback) { delivered.append($0) }
        fallback.categoryIdentifier = "synara.agent-approval"
        fallback.interruptionLevel = .critical
        fallback.body = "Resolved command"
        XCTAssertEqual(coordinator.expireAll(), [requestID])
        XCTAssertEqual(delivered.count, 1)
        XCTAssertEqual(delivered.first?.categoryIdentifier, "")
        XCTAssertEqual(delivered.first?.interruptionLevel, .active)
        XCTAssertEqual(delivered.first?.body, "New activity")
        XCTAssertFalse(coordinator.deliver(fallback, requestID: requestID))
    }

    func testResolutionGateSerializesMatrixWork() async {
        let gate = NotificationResolutionGate()
        let firstAcquired = await gate.acquire()
        XCTAssertTrue(firstAcquired)
        let probe = ResolutionGateProbe()
        let second = Task {
            let acquired = await gate.acquire()
            if acquired { await probe.markAcquired() }
            return acquired
        }

        try? await Task.sleep(nanoseconds: 50_000_000)
        let acquiredWhileHeld = await probe.wasAcquired
        XCTAssertFalse(acquiredWhileHeld)
        await gate.release()
        let didAcquireSecond = await second.value
        XCTAssertTrue(didAcquireSecond)
        let acquiredAfterRelease = await probe.wasAcquired
        XCTAssertTrue(acquiredAfterRelease)
        await gate.release()
    }

    func testResolutionGateRemovesCancelledWaiter() async {
        let gate = NotificationResolutionGate()
        let firstAcquired = await gate.acquire()
        XCTAssertTrue(firstAcquired)
        let waiter = Task { await gate.acquire() }
        waiter.cancel()

        let cancelledWaiterAcquired = await waiter.value
        XCTAssertFalse(cancelledWaiterAcquired)
        await gate.release()
        let reacquired = await gate.acquire()
        XCTAssertTrue(reacquired)
        await gate.release()
    }

    func testExpirationDeliversFallbackExactlyOnceAndDoesNotObserveLaterMutation() {
        let coordinator = NotificationDeliveryCoordinator()
        let original = UNMutableNotificationContent()
        original.body = "private fallback"
        var delivered: [String] = []
        let requestID = coordinator.begin(content: original) { content in
            delivered.append(content.body)
        }

        original.body = "mutated after begin"
        let expiredRequestIDs = coordinator.expireAll()
        let lateResolverWon = coordinator.deliver(original, requestID: requestID)

        XCTAssertEqual(expiredRequestIDs, [requestID])
        XCTAssertFalse(lateResolverWon)
        XCTAssertEqual(delivered, ["private fallback"])
    }

    func testConcurrentRequestsCompleteIndependently() {
        let coordinator = NotificationDeliveryCoordinator()
        let first = UNMutableNotificationContent()
        first.body = "first fallback"
        let second = UNMutableNotificationContent()
        second.body = "second fallback"
        var firstDeliveries: [String] = []
        var secondDeliveries: [String] = []

        let firstID = coordinator.begin(content: first) { firstDeliveries.append($0.body) }
        let secondID = coordinator.begin(content: second) { secondDeliveries.append($0.body) }
        let firstResult = UNMutableNotificationContent()
        firstResult.body = "first result"
        let firstWon = coordinator.deliver(firstResult, requestID: firstID)
        let currentResult = UNMutableNotificationContent()
        currentResult.body = "current result"
        let secondWon = coordinator.deliver(currentResult, requestID: secondID)

        XCTAssertTrue(firstWon)
        XCTAssertTrue(secondWon)
        XCTAssertFalse(coordinator.deliver(currentResult, requestID: secondID))
        XCTAssertEqual(firstDeliveries, ["first result"])
        XCTAssertEqual(secondDeliveries, ["current result"])
    }

    func testExpirationCancelsSwiftAndCoreWorkBeforeCallingHandler() {
        let coordinator = NotificationDeliveryCoordinator()
        let content = UNMutableNotificationContent()
        var events: [String] = []
        let requestID = coordinator.begin(content: content) { _ in events.append("handler") }
        let task = Task<Void, Never> {
            try? await Task.sleep(nanoseconds: 30_000_000_000)
        }
        coordinator.install(task: task, requestID: requestID)
        coordinator.installCoreCancellation({ events.append("core-cancelled") }, requestID: requestID)

        let firstExpiredRequestIDs = coordinator.expireAll()
        let secondExpiredRequestIDs = coordinator.expireAll()

        XCTAssertEqual(firstExpiredRequestIDs, [requestID])
        XCTAssertTrue(secondExpiredRequestIDs.isEmpty)
        XCTAssertTrue(task.isCancelled)
        XCTAssertEqual(events.filter { $0 == "core-cancelled" }.count, 1)
        XCTAssertEqual(events.filter { $0 == "handler" }.count, 1)
        XCTAssertLessThan(
            events.firstIndex(of: "core-cancelled")!,
            events.firstIndex(of: "handler")!
        )
    }

    func testExpirationReturnsWinningIDsOnlyAfterFallbackDelivery() {
        let coordinator = NotificationDeliveryCoordinator()
        let content = UNMutableNotificationContent()
        var delivered = false
        _ = coordinator.begin(content: content) { _ in delivered = true }

        let expiredRequestIDs = coordinator.expireAll()

        XCTAssertTrue(delivered)
        XCTAssertEqual(expiredRequestIDs.count, 1)
    }

    func testFinalizeContentRunsOnceOnlyWhenDeliverWins() {
        let coordinator = NotificationDeliveryCoordinator()
        let fallback = UNMutableNotificationContent()
        fallback.body = "fallback"
        var deliveredBadges: [NSNumber?] = []
        var finalizeCount = 0
        var expireCount = 0

        let firstID = coordinator.begin(
            content: fallback,
            onExpire: { _ in expireCount += 1 }
        ) { content in
            deliveredBadges.append(content.badge)
        }
        let result = UNMutableNotificationContent()
        result.body = "resolved"
        XCTAssertTrue(
            coordinator.deliver(
                result,
                requestID: firstID,
                finalizeContent: { mutable in
                    finalizeCount += 1
                    mutable.badge = 4
                }
            )
        )
        XCTAssertTrue(coordinator.expireAll().isEmpty)
        XCTAssertEqual(finalizeCount, 1)
        XCTAssertEqual(expireCount, 0)
        XCTAssertEqual(deliveredBadges, [4])

        // If expiration wins first, deliver's finalizer must not run.
        let secondID = coordinator.begin(
            content: fallback,
            onExpire: { mutable in
                expireCount += 1
                mutable.badge = 7
            }
        ) { content in
            deliveredBadges.append(content.badge)
        }
        XCTAssertEqual(coordinator.expireAll(), [secondID])
        XCTAssertFalse(
            coordinator.deliver(
                result,
                requestID: secondID,
                finalizeContent: { _ in finalizeCount += 1 }
            )
        )
        XCTAssertEqual(finalizeCount, 1)
        XCTAssertEqual(expireCount, 1)
        XCTAssertEqual(deliveredBadges, [4, 7])
    }

    func testOnExpirePreservesSanitizedFallbackWhileFinalizingBadge() {
        let gateway = UNMutableNotificationContent()
        gateway.categoryIdentifier = "synara.agent-approval"
        gateway.interruptionLevel = .critical
        gateway.body = "Private command"
        let fallback = SynaraNotificationPresentationPolicy.fallback(from: gateway)
        let coordinator = NotificationDeliveryCoordinator()
        var delivered: [UNNotificationContent] = []
        let requestID = coordinator.begin(
            content: fallback,
            onExpire: { mutable in mutable.badge = 2 }
        ) { delivered.append($0) }

        XCTAssertEqual(coordinator.expireAll(), [requestID])
        XCTAssertEqual(delivered.count, 1)
        XCTAssertEqual(delivered.first?.categoryIdentifier, "")
        XCTAssertEqual(delivered.first?.interruptionLevel, .active)
        XCTAssertEqual(delivered.first?.body, "New activity")
        XCTAssertEqual(delivered.first?.badge, 2)
    }
}

private actor ResolutionGateProbe {
    private(set) var wasAcquired = false

    func markAcquired() {
        wasAcquired = true
    }
}
