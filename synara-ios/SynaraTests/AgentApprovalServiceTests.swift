import XCTest
@testable import Synara

final class AgentApprovalServiceTests: XCTestCase {
    func testMockAgentApprovalServiceRejectsConfiguredFailure() async throws {
        let service = MockAgentApprovalService(error: .signedOut)
        let action = try SynaraAgentCardAction(
            id: "reject",
            title: "Reject",
            kind: "reject",
            prompt: "reject"
        )

        await XCTAssertThrowsErrorAsync(
            try await service.submit(
                SynaraAgentApprovalRequest(
                    roomID: "!room:matrix.org",
                    sourceEventID: nil,
                    action: action,
                    decision: .reject
                )
            )
        ) { error in
            XCTAssertEqual(error as? SynaraAgentApprovalError, .signedOut)
        }
    }

    func testMockAgentApprovalServiceRecordsCoreDecisionRequests() async throws {
        let service = MockAgentApprovalDecisionService()
        let request = SynaraAgentApprovalPromptDecisionRequest(
            roomID: "!room:matrix.org",
            sourceEventID: "$approval:matrix.org",
            actionIdentifier: SynaraAgentApprovalNotificationActionID.deny.rawValue
        )

        let outcome = try await service.submitDecision(request)

        XCTAssertEqual(service.submitted, [request])
        XCTAssertEqual(outcome, .applied)
    }

    func testMockDecisionCarriesConfirmedApproveAlwaysToCore() async throws {
        let service = MockAgentApprovalDecisionService()
        let request = SynaraAgentApprovalPromptDecisionRequest(
            roomID: "!room:matrix.org",
            sourceEventID: "$approval:matrix.org",
            actionIdentifier: SynaraAgentApprovalNotificationActionID.approveAlways.rawValue
        )
        _ = try await service.submitDecision(request)
        XCTAssertEqual(service.submitted, [request])
    }

    func testMockDecisionSurfacesCoreAlreadyDecidedReadback() async throws {
        let service = MockAgentApprovalDecisionService(outcome: .alreadyDecided)
        let outcome = try await service.submitDecision(
            SynaraAgentApprovalPromptDecisionRequest(
                roomID: "!room:matrix.org",
                sourceEventID: "$approval:matrix.org",
                actionIdentifier: SynaraAgentApprovalNotificationActionID.deny.rawValue
            )
        )
        XCTAssertEqual(outcome, .alreadyDecided)
    }

    func testAgentApprovalPromptDetectorExtractsAutomationPrompt() throws {
        let prompt = try XCTUnwrap(
            SynaraAgentApprovalPromptDetector.detect(
                body: """
                ⚠️ Dangerous command requires approval

                Code

                Copy
                set -euo pipefail
                curl -fsS http://browser-control.example.com:9377/openapi.json -o /tmp/browser_openapi.json

                Reason: Security scan - [HIGH] Plain HTTP URL in execution context.

                Reply !approve to execute, !approve always to approve permanently, or !deny to cancel.

                You can also react to this prompt:
                ✅ = approve once
                ♾️ = approve always
                ❌ = deny
                """
            )
        )

        XCTAssertEqual(prompt.title, "Approval Required: Dangerous Command")
        XCTAssertEqual(prompt.body, "Security scan - [HIGH] Plain HTTP URL in execution context.")
        XCTAssertEqual(prompt.commandPreview, "set -euo pipefail")
        XCTAssertTrue(try XCTUnwrap(prompt.command).contains("curl -fsS http://browser-control.example.com:9377/openapi.json"))
        XCTAssertTrue(try XCTUnwrap(prompt.replyInstructions).contains("Reply !approve"))
        XCTAssertTrue(try XCTUnwrap(prompt.sourceContext).contains("You can also react"))
    }

    func testAgentApprovalPromptDetectorKeepsHeredocAndInvalidHostnameContext() throws {
        let prompt = try XCTUnwrap(
            SynaraAgentApprovalPromptDetector.detect(
                body: """
                ⚠️ Dangerous command requires approval

                Code

                Copy
                python3 - <<'PY'
                import socket
                hostname = socket.gethostname()
                if hostname not in {"worker-a", "worker-b"}:
                    raise SystemExit(f"invalid hostname: {hostname}")
                print("ok", hostname)
                PY

                Reason: Security scan — [HIGH] Invalid hostname: target host is not in the allowlist for remote execution.

                Reply !approve to execute, !approve always to approve permanently, or !deny to cancel.

                You can also react to this prompt:
                ✅ = approve once
                ♾️ = approve always
                ❌ = deny
                """
            )
        )

        XCTAssertTrue(prompt.body.contains("Invalid hostname"))
        XCTAssertEqual(prompt.commandPreview, "python3 - <<'PY'")
        let command = try XCTUnwrap(prompt.command)
        XCTAssertTrue(command.contains("python3 - <<'PY'"))
        XCTAssertTrue(command.contains("socket.gethostname"))
        XCTAssertTrue(command.contains("raise SystemExit"))
        XCTAssertFalse(command.contains("Reason:"))
        XCTAssertTrue(try XCTUnwrap(prompt.replyInstructions).contains("approve always"))
        XCTAssertTrue(try XCTUnwrap(prompt.sourceContext).contains("Code"))
    }

    func testAgentApprovalPromptDetectorUsesFormattedHTMLCandidate() throws {
        let item = TimelineItem(
            id: "$approval-html",
            eventID: "$approval-html",
            senderID: "@automation:matrix.org",
            timestamp: Date(timeIntervalSince1970: 1_770_000_000),
            kind: .formattedText(
                body: "",
                html: #"""
                <p><strong>Dangerous command requires approval</strong></p>
                <pre><code>printf 'ship it'</code></pre>
                <p>Reason: operator approval required.</p>
                """#
            ),
            replyToEventID: nil,
            isEdited: false,
            reactions: [:]
        )

        let prompt = try XCTUnwrap(SynaraAgentApprovalPromptDetector.detect(in: item))

        XCTAssertEqual(prompt.commandPreview, "printf 'ship it'")
        XCTAssertEqual(prompt.body, "operator approval required.")
    }

    func testAgentApprovalPromptDetectorIgnoresNonApprovalMessages() {
        XCTAssertNil(
            SynaraAgentApprovalPromptDetector.detect(
                body: "Security scan completed for the dangerous command run."
            )
        )
    }

    func testAgentApprovalPromptDetectorExtractsUpstreamHermesMetadata() throws {
        let schedule = try XCTUnwrap(
            SynaraAgentApprovalPromptDetector.detect(
                body: """
                ⚠️ **Hermes wants to schedule a job**
                ```
                name: daily
                ```
                Why it was flagged: cron creation

                If you don't answer within 15 minutes the job will NOT be created.

                You can also click the reaction to approve:
                ✅ = approve once
                🌀 = approve for this session
                ♾️ = approve always
                ❎ = deny
                """
            )
        )

        XCTAssertEqual(schedule.title, "Approval Required: Scheduled Job")
        XCTAssertEqual(schedule.body, "cron creation")
        XCTAssertEqual(schedule.ttlMilliseconds, 15 * 60 * 1_000)
        XCTAssertEqual(
            schedule.offeredReactions,
            [.approveOnce, .approveSession, .approveAlways, .deny]
        )

        let denyOnly = try XCTUnwrap(
            SynaraAgentApprovalPromptDetector.detect(
                body: """
                ⚠️ **Hermes wants to run a command that needs your OK**
                Preview shortened (25000 characters) and the full command could not be shown here, so only Deny is offered.
                """
            )
        )
        XCTAssertEqual(denyOnly.offeredReactions, [.deny])

        let smartDeny = try XCTUnwrap(
            SynaraAgentApprovalPromptDetector.detect(
                body: """
                ⚠️ **Smart DENY — owner override for one operation:**
                ```
                rm -rf /var/tmp/x
                ```
                If you don't answer within 90 seconds it will NOT run.
                ✅ = approve once
                🌀 = approve for this session
                ♾️ = approve always
                ❎ = deny
                """
            )
        )
        XCTAssertEqual(smartDeny.title, "Approval Required: Smart DENY Override")
        XCTAssertEqual(smartDeny.ttlMilliseconds, 90_000)
        XCTAssertEqual(smartDeny.offeredReactions, [.approveOnce, .deny])
        XCTAssertEqual(
            SynaraAgentApprovalCardDecision(coreDecision: "approve_session", decidedAtMilliseconds: 1000)?.title,
            "Approved for session"
        )
    }

    func testApproveSessionRoutesToInAppFromNotifications() {
        let plan = SynaraNotificationActionContract.planAgentApprovalNotificationAction(
            actionIdentifier: SynaraAgentApprovalNotificationActionID.approveSession.rawValue,
            userInfo: ["room_id": "!room:matrix.org", "event_id": "$event:matrix.org"]
        )
        XCTAssertEqual(
            plan,
            .openRoom(
                roomID: "!room:matrix.org",
                eventID: "$event:matrix.org",
                reason: "approve-session-requires-in-app-action"
            )
        )
        XCTAssertFalse(
            SynaraBackgroundApprovalActionPolicy.runsInBackground(
                actionIdentifier: SynaraAgentApprovalNotificationActionID.approveSession.rawValue
            )
        )
    }
}

private func XCTAssertThrowsErrorAsync(
    _ expression: @autoclosure () async throws -> Void,
    _ errorHandler: (Error) -> Void,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        try await expression()
        XCTFail("Expected error", file: file, line: line)
    } catch {
        errorHandler(error)
    }
}
