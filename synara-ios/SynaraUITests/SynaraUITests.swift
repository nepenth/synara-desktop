import Foundation
import XCTest

final class SynaraUITests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        XCUIApplication().terminate()
        try super.tearDownWithError()
    }

    func testVerificationSheetsFitContentAndDoneStaysDismissed() {
        let app = launchVerificationApp()
        let sheet = verificationSheet(in: app)
        let accept = app.buttons["AcceptDeviceVerificationButton"]
        XCTAssertTrue(accept.waitForExistence(timeout: 10))
        XCTAssertLessThan(sheet.frame.height, app.frame.height * 0.75)
        XCTAssertGreaterThan(accept.frame.width, sheet.frame.width * 0.75)
        recordVerificationScreenshot(app, name: "verification-request")
        accept.tap()
        let confirm = app.buttons["ConfirmDeviceVerificationButton"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        for index in 0..<7 {
            XCTAssertTrue(identifiedElement(in: app, "VerificationEmoji-\(index)").exists)
        }
        XCTAssertLessThan(sheet.frame.height, app.frame.height * 0.75)
        XCTAssertEqual(confirm.frame.width, app.buttons["They Do Not Match"].frame.width, accuracy: 2)
        XCTAssertEqual(confirm.frame.height, app.buttons["They Do Not Match"].frame.height, accuracy: 2)
        XCTAssertTrue(confirm.isHittable)
        recordVerificationScreenshot(app, name: "verification-comparison")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Device verified"].waitForExistence(timeout: 5))
        // A result is acknowledged by the user, never by an automatic timer.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertTrue(app.buttons["DismissDeviceVerificationButton"].isHittable)
        XCTAssertLessThan(sheet.frame.height, app.frame.height * 0.75)
        recordVerificationScreenshot(app, name: "verification-finished")
        app.buttons["DismissDeviceVerificationButton"].tap()
        assertVerificationStaysClosed(in: app)
        XCUIDevice.shared.press(.home)
        app.activate()
        assertVerificationStaysClosed(in: app)
    }

    func testVerificationSwipeAcknowledgesResultWithoutReopening() {
        let app = launchVerificationApp()
        let accept = app.buttons["AcceptDeviceVerificationButton"]
        XCTAssertTrue(accept.waitForExistence(timeout: 10))
        accept.tap()
        app.buttons["ConfirmDeviceVerificationButton"].tap()
        XCTAssertTrue(app.staticTexts["Device verified"].waitForExistence(timeout: 5))
        let sheet = verificationSheet(in: app)
        let start = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
        start.press(forDuration: 0.1, thenDragTo: end)
        assertVerificationStaysClosed(in: app)
    }

    func testCompletedComparisonExplainsAStaleSignature() {
        let app = launchVerificationApp(verified: false, staleSignature: true)
        XCTAssertTrue(app.buttons["AcceptDeviceVerificationButton"].waitForExistence(timeout: 10))
        app.buttons["AcceptDeviceVerificationButton"].tap()
        app.buttons["ConfirmDeviceVerificationButton"].tap()
        XCTAssertTrue(app.staticTexts["Verification complete"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Device verified"].exists)
        let stale = "This session can't be verified. Your homeserver holds an outdated signature for it."
            + " Sign out and sign in again to create a new session."
        let staleText = app.staticTexts
            .matching(NSPredicate(format: "label == %@", stale))
            .firstMatch
        XCTAssertTrue(staleText.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "not confirmed yet")).firstMatch.exists)
    }

    func testCompletedComparisonDoesNotClaimOwnDeviceTrust() {
        let app = launchVerificationApp(verified: false)
        XCTAssertTrue(app.buttons["AcceptDeviceVerificationButton"].waitForExistence(timeout: 10))
        app.buttons["AcceptDeviceVerificationButton"].tap()
        app.buttons["ConfirmDeviceVerificationButton"].tap()
        XCTAssertTrue(app.staticTexts["Verification complete"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Device verified"].exists)
        XCTAssertTrue(app.staticTexts["Unverified"].exists)
        recordVerificationScreenshot(app, name: "verification-trust-pending")
        let done = app.buttons["DismissDeviceVerificationButton"]
        expectation(for: NSPredicate { _, _ in
            done.exists && done.isEnabled && done.isHittable
        }, evaluatedWith: done)
        waitForExpectations(timeout: 5)
        done.tap()
        recordVerificationScreenshot(app, name: "verification-trust-after-one-done-tap")
        assertVerificationStaysClosed(in: app)
    }

    func testVerificationLargeTextKeepsComparisonAndActionsReachable() {
        let app = launchVerificationApp(contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL")
        let accept = app.buttons["AcceptDeviceVerificationButton"]
        XCTAssertTrue(accept.waitForExistence(timeout: 10))
        let sheet = verificationSheet(in: app)
        for _ in 0..<8 where !accept.isHittable { sheet.swipeUp() }
        XCTAssertTrue(accept.isHittable)
        accept.tap()
        let confirm = app.buttons["ConfirmDeviceVerificationButton"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        for index in 0..<7 { XCTAssertTrue(identifiedElement(in: app, "VerificationEmoji-\(index)").exists) }
        recordVerificationScreenshot(app, name: "verification-large-text-values")
        for _ in 0..<10 where !confirm.isHittable { sheet.swipeUp() }
        XCTAssertTrue(confirm.isHittable)
        let mismatch = app.buttons["They Do Not Match"]
        for _ in 0..<4 where !mismatch.isHittable { sheet.swipeUp() }
        XCTAssertTrue(mismatch.isHittable)
        XCTAssertGreaterThanOrEqual(mismatch.frame.minX, app.frame.minX)
        XCTAssertLessThanOrEqual(mismatch.frame.maxX, app.frame.maxX)
        recordVerificationScreenshot(app, name: "verification-large-text-actions")
        mismatch.tap()
        XCTAssertTrue(app.staticTexts["Codes did not match"].waitForExistence(timeout: 5))
    }

    private func launchVerificationApp(
        verified: Bool = true,
        staleSignature: Bool = false,
        contentSizeCategory: String? = nil
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_VERIFICATION"] = staleSignature
            ? "stale_signature" : verified ? "verified" : "unverified"
        launch(app, contentSizeCategory: contentSizeCategory)
        return app
    }

    private func verificationSheet(in app: XCUIApplication) -> XCUIElement {
        identifiedElement(in: app, "DeviceVerificationSheet")
    }

    private func assertVerificationStaysClosed(in app: XCUIApplication) {
        let sheet = verificationSheet(in: app)
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: sheet)
        waitForExpectations(timeout: 5)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertFalse(sheet.exists, "Buffered terminal updates must not re-present an acknowledged flow")
    }

    private func recordVerificationScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testShellShowsHomeserverSelectionWhenSignedOut() {
        let app = launchApp()

        XCTAssertTrue(app.textFields["HomeserverAddressField"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["HomeserverContinueButton"].exists)
    }

    func testInvalidHomeserverShowsErrorBeforeNavigation() {
        let app = launchApp()

        let addressField = app.textFields["HomeserverAddressField"]
        XCTAssertTrue(addressField.waitForExistence(timeout: 5))
        addressField.tap()
        addressField.typeText("http://example.org")
        app.buttons["HomeserverContinueButton"].tap()

        XCTAssertTrue(app.staticTexts["HomeserverErrorText"].waitForExistence(timeout: 5))
    }

    func testValidHomeserverNavigatesToLoginPlaceholder() {
        let app = launchApp()

        let addressField = app.textFields["HomeserverAddressField"]
        XCTAssertTrue(addressField.waitForExistence(timeout: 5))
        addressField.tap()
        addressField.typeText("matrix.org")
        app.buttons["HomeserverContinueButton"].tap()

        waitForLogin(app: app)
    }

    func testLoginValidationShowsNonSensitiveError() {
        let app = launchApp()

        let addressField = app.textFields["HomeserverAddressField"]
        XCTAssertTrue(addressField.waitForExistence(timeout: 5))
        addressField.tap()
        addressField.typeText("matrix.org")
        app.buttons["HomeserverContinueButton"].tap()

        waitForLogin(app: app)
        app.buttons["LoginSubmitButton"].tap()

        XCTAssertTrue(app.staticTexts["LoginErrorText"].waitForExistence(timeout: 5))
    }

    func testSuccessfulMockLoginShowsSignedInShell() {
        let app = launchApp()

        login(app: app)

        XCTAssertTrue(app.tabBars.buttons["Rooms"].waitForExistence(timeout: 5))
    }

    func testRoomListShowsStableRoomRows() {
        let app = launchApp()

        login(app: app)

        XCTAssertTrue(app.buttons["RoomRow-!project:matrix.org"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["RoomRow-!general:matrix.org"].exists)
        XCTAssertTrue(app.buttons["RoomRow-!agent-workflows:matrix.org"].exists)
    }

    func testRoomRowsKeepTitlesReadableAndExposeCombinedStatusAtLargeText() {
        let app = launchSignedInRoomsApp(
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXL"
        )
        let window = app.windows.firstMatch

        // The approval room is in the Ops space, listed first. Ops is in
        // recency order (Security, Security Agent, Agent Workflows) and rows
        // wrap at accessibility sizes, so the approval room can start below
        // the materialized rows: reach it as a user would, then verify its
        // combined status before moving on to the Workspace room below it.
        let roomList = app.collectionViews["RoomList"]
        let approvalRoom = app.buttons["RoomRow-!agent-workflows:matrix.org"]
        XCTAssertTrue(
            revealForDirectHit(approvalRoom, in: roomList, app: app),
            "The approval room in the Ops space must remain reachable at Accessibility XL"
        )
        XCTAssertGreaterThanOrEqual(approvalRoom.frame.minX, window.frame.minX)
        XCTAssertLessThanOrEqual(approvalRoom.frame.maxX, window.frame.maxX)
        XCTAssertTrue(approvalRoom.label.contains("Agent Workflows"))
        XCTAssertTrue(approvalRoom.label.contains("approval required"))

        let mentionedRoom = app.buttons["RoomRow-!project:matrix.org"]
        XCTAssertTrue(
            revealForDirectHit(mentionedRoom, in: roomList, app: app),
            "A room below the initially materialized Accessibility XL rows must remain reachable"
        )
        XCTAssertGreaterThanOrEqual(mentionedRoom.frame.minX, window.frame.minX)
        XCTAssertLessThanOrEqual(mentionedRoom.frame.maxX, window.frame.maxX)
        XCTAssertTrue(mentionedRoom.label.contains("Product"))
        XCTAssertTrue(mentionedRoom.label.contains("mentioned"))
        XCTAssertTrue(mentionedRoom.label.contains("3 unread"))
        let mentionedTitle = app.staticTexts["RoomRowTitle-!project:matrix.org"]
        XCTAssertTrue(mentionedTitle.exists, "The rendered room title must remain independently inspectable")
        XCTAssertGreaterThan(mentionedTitle.frame.width, 44, "The visible room title must not collapse behind status controls")
        XCTAssertGreaterThanOrEqual(mentionedTitle.frame.minX, mentionedRoom.frame.minX)
        XCTAssertLessThanOrEqual(mentionedTitle.frame.maxX, mentionedRoom.frame.maxX)
    }

    func testRoomHeaderAccountMenuShowsSettingsAndLogout() {
        let app = launchSignedInRoomsApp()

        XCTAssertTrue(app.collectionViews["RoomList"].waitForExistence(timeout: 5))
        tap(app.buttons["RoomHeaderAccountMenuButton"])

        XCTAssertTrue(app.collectionViews["AccountMenuSheet"].waitForExistence(timeout: 5))
        // The sheet must resolve the live app environment, not the signed-out
        // default; a mock environment here reads "Not signed in" and routes
        // Settings / Log Out against a router nobody observes.
        XCTAssertTrue(app.descendants(matching: .any)["AccountMenuUserRow"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["AccountMenuSignedOutText"].exists)
        XCTAssertTrue(app.buttons["AccountMenuSettingsButton"].exists)
        XCTAssertTrue(app.buttons["AccountMenuLogoutButton"].exists)

        tap(app.buttons["AccountMenuSettingsButton"])
        XCTAssertTrue(app.collectionViews["SettingsScreen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["AccountSettingsLink"].waitForExistence(timeout: 5))
    }

    func testRoomManagementCreatesPrivateEncryptedRoom() {
        let app = launchRoomManagementSheetApp()

        XCTAssertTrue(app.staticTexts["Create Room"].waitForExistence(timeout: 5))
        app.textFields["Name"].tap()
        app.textFields["Name"].typeText("Incident Room")
        app.textFields["Topic"].tap()
        app.textFields["Topic"].typeText("Operational response")
        tap(app.buttons["RoomManagementSubmitButton"])

        XCTAssertTrue(app.staticTexts["Incident Room"].waitForExistence(timeout: 5))
        XCTAssertTrue(timelineViewport(in: app).waitForExistence(timeout: 5))
    }

    func testRoomSearchFiltersByName() {
        let app = launchFilteredRoomsApp(query: "Alice")

        XCTAssertTrue(app.collectionViews["RoomList"].waitForExistence(timeout: 5))
        let searchField = app.textFields["RoomSearchField"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        XCTAssertEqual(searchField.value as? String, "Alice")

        XCTAssertTrue(app.buttons["RoomRow-!alice:matrix.org"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["RoomRow-!project:matrix.org"].exists)
    }

    func testSpaceFilterScopesRoomList() {
        let app = launchApp()

        login(app: app)

        // Spaces live in the title menu (review-2 IOSS-2); the item
        // identifiers are unchanged.
        XCTAssertTrue(app.buttons["RoomListTitleMenu"].waitForExistence(timeout: 5))
        tap(app.buttons["RoomListTitleMenu"])
        tap(app.buttons["SpaceFilter-!workspace:matrix.org"])
        XCTAssertTrue(app.buttons["RoomRow-!project:matrix.org"].waitForExistence(timeout: 5))
        tap(app.buttons["RoomListTitleMenu"])
        XCTAssertTrue(app.buttons["SpaceFilter-all"].waitForExistence(timeout: 5))
        app.buttons["SpaceFilter-all"].tap()
    }

    func testRoomFoldersShowAsSectionsAndFileARoom() {
        let app = launchRoomFoldersApp()

        let work = identifiedElement(in: app, "RoomListFolderHeader-work")
        XCTAssertTrue(work.waitForExistence(timeout: 5))
        XCTAssertTrue(identifiedElement(in: app, "RoomListFolderHeader-ops").exists)
        XCTAssertTrue(identifiedElement(in: app, "RoomListFolderHeader-side").exists)
        XCTAssertTrue(identifiedElement(in: app, "RoomListFolderEmpty-side").exists, "an empty folder says No rooms")
        // Folders sit between Favorites and the default sections, in order.
        let ops = identifiedElement(in: app, "RoomListFolderHeader-ops")
        XCTAssertLessThan(work.frame.minY, ops.frame.minY)
        XCTAssertLessThan(ops.frame.minY, identifiedElement(in: app, "RoomListFolderHeader-side").frame.minY)

        // Collapsing keeps the mention row and says so on the header.
        tap(work)
        XCTAssertTrue(work.label.contains("Work, 1 mention"), work.label)
        XCTAssertEqual(work.value as? String, "Collapsed")
        XCTAssertTrue(app.buttons["RoomRow-!project:matrix.org"].exists, "unread rows stay visible")
        XCTAssertFalse(app.buttons["RoomRow-!design:matrix.org"].exists, "read rows hide")
        tap(work)

        // File General in the empty folder from its long-press menu.
        let general = app.buttons["RoomRow-!general:matrix.org"]
        XCTAssertTrue(general.waitForExistence(timeout: 5))
        general.press(forDuration: 1.0)
        tap(app.buttons["Move to folder"])
        XCTAssertTrue(app.buttons["New folder…"].waitForExistence(timeout: 5))
        // The header carries the same name; the open menu's item comes last.
        tap(lastButton(in: app, labeled: "Side projects"))
        XCTAssertTrue(identifiedElement(in: app, "RoomListFolderEmpty-side").waitForNonExistence(timeout: 5))

        // A DM has no Move to folder.
        let alice = app.buttons["RoomRow-!alice:matrix.org"]
        app.swipeUp()
        XCTAssertTrue(alice.waitForExistence(timeout: 5))
        alice.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Add to Favorites"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Move to folder"].exists)
    }

    func testRoomFolderHeaderMenuMovesAndDeletesAFolder() {
        let app = launchRoomFoldersApp()

        let menu = identifiedElement(in: app, "RoomListFolderMenu-side")
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        tap(menu)
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Move down"].isEnabled, "the last folder cannot move down")
        tap(app.buttons["Move up"])
        let side = identifiedElement(in: app, "RoomListFolderHeader-side")
        let ops = identifiedElement(in: app, "RoomListFolderHeader-ops")
        XCTAssertTrue(side.waitForExistence(timeout: 5))
        let moved = NSPredicate { _, _ in side.frame.minY < ops.frame.minY }
        wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 5)

        tap(identifiedElement(in: app, "RoomListFolderMenu-side"))
        tap(app.buttons["Delete folder"])
        XCTAssertTrue(app.staticTexts["Its rooms go back to Rooms. You stay in every room, and your other devices update too."].waitForExistence(timeout: 5))
        tap(identifiedElement(in: app, "RoomFolderDeleteConfirm-side"))
        XCTAssertTrue(side.waitForNonExistence(timeout: 5))
    }

    func testRoomFolderNamePromptCreatesAndShowsCoreErrors() {
        let failing = launchRoomFoldersApp(error: "too-many-folders")
        tap(failing.buttons["RoomListTitleMenu"])
        tap(menuButton(in: failing, "RoomListNewFolderButton", labeled: "New folder"))
        let field = failing.textFields["RoomFolderNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(failing.buttons["RoomFolderNameSaveButton"].isEnabled, "save waits for a name")
        // The simulator may type on another hardware layout; any letters do.
        field.typeText("Plans")
        tap(failing.buttons["RoomFolderNameSaveButton"])
        let error = failing.staticTexts["RoomFolderNameError"]
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertEqual(error.label, "You can have up to 100 folders. Delete one to add another.")
        failing.terminate()

        let app = launchRoomFoldersApp()
        tap(app.buttons["RoomListTitleMenu"])
        tap(menuButton(in: app, "RoomListNewFolderButton", labeled: "New folder"))
        let name = app.textFields["RoomFolderNameField"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.typeText("Plans")
        tap(app.buttons["RoomFolderNameSaveButton"])
        XCTAssertTrue(identifiedElement(in: app, "RoomListFolderHeader-mock-folder-1").waitForExistence(timeout: 5))
    }

    func testReadOnlyRoomFoldersHideEveryManagementAction() {
        let app = launchRoomFoldersApp(readOnly: true)
        XCTAssertTrue(identifiedElement(in: app, "RoomListFolderHeader-work").waitForExistence(timeout: 5))
        XCTAssertFalse(identifiedElement(in: app, "RoomListFolderMenu-work").exists)
        tap(app.buttons["RoomListTitleMenu"])
        let recent = menuButton(in: app, "RoomListSortMenu-recent", labeled: "Sort by recent activity")
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["RoomListNewFolderButton"].exists)
        XCTAssertFalse(app.buttons["New folder"].exists)
        recent.tap()
        let general = app.buttons["RoomRow-!general:matrix.org"]
        XCTAssertTrue(general.waitForExistence(timeout: 5))
        general.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Add to Favorites"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Move to folder"].exists)
    }

    func testRoomManagementPublicDirectorySearchMockFlow() {
        let app = launchRoomManagementSheetApp()

        tap(app.buttons["Join"])
        let searchField = app.textFields["PublicRoomSearchField"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        searchField.tap()
        searchField.typeText("alerts")
        tap(app.buttons["PublicRoomSearchButton"])
        XCTAssertTrue(app.buttons["PublicRoomResult-!public-alerts:matrix.org"].waitForExistence(timeout: 5))
    }

    func testRoomRouteShowsTimeline() {
        let app = launchRoomApp()

        XCTAssertTrue(app.staticTexts["Project"].waitForExistence(timeout: 5))
        let viewport = timelineViewport(in: app)
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        // No read marker: the room opens live, at its newest message.
        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "pinned=true", timeout: 5))
        XCTAssertTrue(app.staticTexts["Can I take a pass on the reviewer roles?"].waitForExistence(timeout: 5))

        // The oldest message sits above the viewport, and the timeline lists
        // only on-screen rows to assistive technologies: scroll back to it
        // as a reader would.
        let oldest = app.staticTexts["Here's the latest spec for the new permissions model."]
        func oldestIsOnScreen() -> Bool {
            oldest.exists && viewport.frame.contains(CGPoint(x: oldest.frame.midX, y: oldest.frame.midY))
        }
        for _ in 0..<6 where oldestIsOnScreen() == false {
            viewport.swipeDown(velocity: .slow)
        }
        XCTAssertTrue(oldest.waitForExistence(timeout: 5))
        XCTAssertTrue(oldestIsOnScreen(), "The first message must be readable in the timeline viewport")
    }

    func testIPadRoomCanvasKeepsListAndConversationVisible() throws {
        let app = launchRoomApp()
        guard app.frame.width > 700 else {
            throw XCTSkip("Run this canvas test on a full-width iPad simulator.")
        }

        let room = app.descendants(matching: .any)["RoomRow-!project:matrix.org"]
        let timeline = timelineViewport(in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        XCTAssertTrue(room.exists, "The iPad sidebar must stay available while reading a room")
        XCTAssertLessThanOrEqual(room.frame.maxX, timeline.frame.minX + 8)
        XCTAssertGreaterThan(timeline.frame.width, room.frame.width)
        XCTAssertTrue(composerField(in: app).waitForExistence(timeout: 5))

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "ipad-room-split-canvas"
        attachment.lifetime = .keepAlways
        add(attachment)

        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        XCTAssertTrue(timeline.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(room.frame.maxX, timeline.frame.minX + 8)
        XCTAssertTrue(composerField(in: app).exists)
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        Thread.sleep(forTimeInterval: 1.0)
        let landscapeAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscapeAttachment.name = "ipad-room-split-landscape"
        landscapeAttachment.lifetime = .keepAlways
        add(landscapeAttachment)
    }

    func testIPadLaterItemOpensBesideList() throws {
        let app = launchLaterApp()
        guard app.frame.width > 700 else {
            throw XCTSkip("Run this canvas test on a full-width iPad simulator.")
        }

        let row = app.buttons["LaterRow-$text_!project_matrix.org"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        tap(row)
        let timeline = timelineViewport(in: app)
        XCTAssertTrue(timeline.waitForExistence(timeout: 10))
        XCTAssertTrue(row.exists, "The iPad Later list must remain visible beside the room")
        XCTAssertLessThanOrEqual(row.frame.maxX, timeline.frame.minX + 8)
    }

    func testQuietDepthSurfacesKeepRoomTimelineActionsAndComposerDiscoverable() {
        let app = launchSignedInRoomsApp()
        let projectRoom = app.buttons["RoomRow-!project:matrix.org"]
        XCTAssertTrue(projectRoom.waitForExistence(timeout: 5))

        let roomListScreenshot = XCTAttachment(screenshot: app.screenshot())
        roomListScreenshot.name = "quiet-depth-room-list"
        roomListScreenshot.lifetime = .keepAlways
        add(roomListScreenshot)

        tap(projectRoom)
        XCTAssertTrue(timelineViewport(in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(composerField(in: app).waitForExistence(timeout: 5))

        // Rows are flat with no visible actions button; a long-press on the
        // message opens its actions.
        let message = app.descendants(matching: .any)["TimelineItem-$alex-thread:!project:matrix.org"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["TimelineItemActions-$alex-thread:!project:matrix.org"].exists)

        let timelineScreenshot = XCTAttachment(screenshot: app.screenshot())
        timelineScreenshot.name = "quiet-depth-timeline"
        timelineScreenshot.lifetime = .keepAlways
        add(timelineScreenshot)

        app.staticTexts["Can I take a pass on the reviewer roles?"].press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["Reply"].waitForExistence(timeout: 5))
        if #available(iOS 17.0, *) {
            // The quick-reaction palette: six emoji, each its own button
            // that says what it does. The fixture user has no recent emoji,
            // so these are the padding set, in order. UIKit's palette keeps
            // no accessibility identifiers, so find each by what VoiceOver
            // speaks; a bare emoji label would fail here.
            let quickReactions = ["👍", "❤️", "😂", "😮", "😢", "🙏"].map { key in
                app.buttons["React with \(key)"]
            }
            for (index, reaction) in quickReactions.enumerated() {
                XCTAssertTrue(reaction.exists, "Quick reaction \(index) must be discoverable")
                XCTAssertTrue(reaction.isHittable, "Quick reaction \(index) must be tappable")
            }
            let lefts = quickReactions.map(\.frame.minX)
            XCTAssertEqual(lefts, lefts.sorted(), "The palette must keep its order: \(lefts)")
            XCTAssertEqual(Set(quickReactions.map(\.frame.minY)).count, 1, "The quick reactions share one row")
            XCTAssertFalse(app.buttons["React"].exists, "The palette replaces the old 👍-only React item")
        } else {
            XCTAssertTrue(app.buttons["React"].exists)
        }
        XCTAssertTrue(app.buttons["Pin to Notes"].exists)
        XCTAssertTrue(app.buttons["Select Text"].exists)

        app.buttons["Select Text"].tap()
        XCTAssertTrue(app.navigationBars["Select Text"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Copy All"].exists)
        XCTAssertTrue(app.buttons["Done"].exists)
    }

    func testComposerRetainsEveryCharacterDuringBusyTimelineUpdates() {
        let app = launchRoomApp(
            largeTimelineCount: 300,
            viewportScenario: "busy-composer"
        )
        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        let paragraph = "This paragraph must remain responsive and preserve every character while new room messages arrive in a sustained burst. The composer owns keyboard input and timeline refresh work must never queue ahead of it."

        composer.tap()
        composer.typeText(paragraph)

        XCTAssertEqual(composer.value as? String, paragraph)
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testComposerTypedTextScreenshot() {
        let app = launchRoomApp()
        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText("Dark composer text stays readable.")
        XCTAssertEqual(composer.value as? String, "Dark composer text stays readable.")

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "composer-typed-text"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testUnreadRoomRoutePositionsAfterSharedReadMarker() {
        let app = launchRoomApp(
            readMarkerEventID: "$synthetic-30:matrix.org",
            largeTimelineCount: 60
        )
        let viewport = timelineViewport(in: app)

        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Synthetic message 31"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            waitForViewportDiagnostics(viewport, containing: "topEvent=$synthetic-31:matrix.org", timeout: 5),
            "Unexpected viewport diagnostics: \(String(describing: viewport.value))"
        )
        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "pinned=false", timeout: 5))
        XCTAssertTrue(app.buttons["JumpToLatestButton"].waitForExistence(timeout: 5))
    }

    func testMissingLastReadOffersExplicitRecoveryWithoutMovingToUnknownHistory() {
        let app = launchRoomApp(
            readMarkerEventID: "$unavailable-last-read:matrix.org",
            largeTimelineCount: 60
        )
        let viewport = timelineViewport(in: app)
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["JumpToLastRead"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "pinned=true", timeout: 5))
        XCTAssertFalse(app.buttons["JumpToLatestButton"].exists)
        XCTAssertTrue(app.staticTexts["Synthetic message 59"].exists)
    }

    func testSendingFromUnreadHistoryReturnsToLatestWithoutAnotherGesture() {
        let app = launchRoomApp(
            readMarkerEventID: "$synthetic-30:matrix.org",
            largeTimelineCount: 60
        )
        let viewport = timelineViewport(in: app)
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "pinned=false", timeout: 5))
        let composer = composerField(in: app)
        composer.tap()
        composer.typeText("Sent from history to the live bottom")
        tap(app.buttons["ComposerSendButton"])
        let sent = app.staticTexts["Sent from history to the live bottom"]
        XCTAssertTrue(sent.waitForExistence(timeout: 8), "Send from unread history did not insert the new row")
        XCTAssertTrue(
            waitForViewportDiagnostics(viewport, containing: "pinned=true", timeout: 15),
            "Send from unread history did not pin to latest. Diagnostics: \(String(describing: viewport.value))"
        )
        XCTAssertTrue(sent.isHittable)
        XCTAssertFalse(app.buttons["JumpToLatestButton"].exists)
    }

    func testAttachmentFromUnreadHistorySurvivesLatestSnapshotWithoutAnotherGesture() {
        let app = launchRoomApp(
            readMarkerEventID: "$synthetic-30:matrix.org",
            largeTimelineCount: 60
        )
        let viewport = timelineViewport(in: app)
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "pinned=false", timeout: 5))
        tap(app.buttons["AttachmentButton"])
        tap(app.buttons["AttachmentOption-File"])
        XCTAssertTrue(identifiedElement(in: app, "ComposerAttachmentDraft-synara-upload.pdf").waitForExistence(timeout: 5))
        tap(app.buttons["ComposerSendButton"])
        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "pinned=true", timeout: 10))
        let sent = app.buttons["MediaPlaceholder-synara-upload.pdf"]
        XCTAssertTrue(sent.waitForExistence(timeout: 5))
        XCTAssertTrue(sent.isHittable)
        XCTAssertEqual(app.buttons.matching(identifier: "MediaPlaceholder-synara-upload.pdf").count, 1)
        XCTAssertFalse(app.buttons["JumpToLatestButton"].exists)
    }

    func testFailedAttachmentFromUnreadHistoryKeepsDraftAndProvider() {
        let app = launchRoomApp(
            readMarkerEventID: "$synthetic-30:matrix.org",
            largeTimelineCount: 60,
            uploadFails: true
        )
        let viewport = timelineViewport(in: app)
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "pinned=false", timeout: 5))
        let generation = (viewport.value as? String)?.components(separatedBy: ";").first { $0.hasPrefix("generation=") }
        XCTAssertNotNil(generation)
        tap(app.buttons["AttachmentButton"])
        tap(app.buttons["AttachmentOption-File"])
        let staged = identifiedElement(in: app, "ComposerAttachmentDraft-synara-upload.pdf")
        XCTAssertTrue(staged.waitForExistence(timeout: 5))
        tap(app.buttons["ComposerSendButton"])
        XCTAssertTrue(app.staticTexts["Media could not be uploaded."].waitForExistence(timeout: 5))
        XCTAssertTrue(staged.exists)
        XCTAssertFalse(app.buttons["MediaPlaceholder-synara-upload.pdf"].exists)
        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "pinned=false", timeout: 5))
        XCTAssertEqual((viewport.value as? String)?.components(separatedBy: ";").first { $0.hasPrefix("generation=") }, generation)
        XCTAssertTrue(app.buttons["JumpToLatestButton"].exists)
    }

    func testRoomDetailsInviteAndLeaveMockFlow() {
        let app = launchRoomApp()

        XCTAssertTrue(app.buttons["RoomDetailsButton"].waitForExistence(timeout: 5))
        tap(app.buttons["RoomDetailsButton"])
        XCTAssertTrue(app.collectionViews["RoomDetailsScreen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Room ID"].exists)
        XCTAssertTrue(app.staticTexts["Encryption"].exists)
        XCTAssertTrue(app.staticTexts["Members"].exists)
        XCTAssertTrue(revealRoomDetailsElement(app.staticTexts["Your level"], app: app, timeout: 5))
        XCTAssertTrue(revealRoomDetailsElement(app.staticTexts["Change topic"], app: app, timeout: 5))

        let inviteField = app.textFields["RoomInviteUserField"]
        XCTAssertTrue(revealRoomDetailsElement(inviteField, app: app, timeout: 12))
        inviteField.tap()
        inviteField.typeText("@newuser:matrix.org")
        dismissKeyboardIfPresent(app: app)
        XCTAssertTrue(revealRoomDetailsElement(app.buttons["RoomInviteUserButton"], app: app, timeout: 5))
        XCTAssertTrue(waitForEnabled(app.buttons["RoomInviteUserButton"], timeout: 5))

        XCTAssertTrue(revealRoomDetailsElement(app.buttons["LeaveRoomButton"], app: app, timeout: 8))
        tap(app.buttons["LeaveRoomButton"])
        tap(app.buttons["ConfirmLeaveRoomButton"].firstMatch, timeout: 5)
        XCTAssertTrue(
            waitForAnyElement(
                [
                    app.collectionViews["RoomList"],
                    app.collectionViews["RoomListLoading"],
                    app.buttons["RoomRow-!project:matrix.org"],
                    app.staticTexts["No rooms yet"],
                ],
                timeout: 10
            )
        )
    }

    func testRoomDetailsMemberActionsIncludeRemoveFromRoom() {
        let app = launchRoomApp()

        XCTAssertTrue(app.buttons["RoomDetailsButton"].waitForExistence(timeout: 5))
        tap(app.buttons["RoomDetailsButton"])
        XCTAssertTrue(app.collectionViews["RoomDetailsScreen"].waitForExistence(timeout: 5))

        let bobRow = app.buttons["RoomMemberRow-@bob:matrix.org"]
        XCTAssertTrue(revealRoomDetailsElement(bobRow, app: app, timeout: 12))
        tap(bobRow)
        XCTAssertTrue(app.collectionViews["RoomMemberActionsScreen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["RoomMemberRemoveButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["RoomMemberBanButton"].exists)
    }

    func testTappingAMessageSenderOpensTheirSheetAndSendMessageOpensTheDirectMessage() {
        let app = launchRoomApp()

        let senderNames = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'TimelineSenderName-' AND label == 'Mina'")
        )
        XCTAssertTrue(senderNames.firstMatch.waitForExistence(timeout: 8))
        tap(senderNames.firstMatch)

        XCTAssertTrue(app.collectionViews["RoomMemberActionsScreen"].waitForExistence(timeout: 5))
        let sendMessage = app.buttons["RoomMemberSendMessageButton"]
        XCTAssertTrue(sendMessage.waitForExistence(timeout: 5))
        tap(sendMessage)

        // The existing direct message with Mina opens; no new room is made.
        // Sender names are buttons, so the only "Mina" text is the header
        // of her room.
        XCTAssertTrue(app.staticTexts["Mina"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.collectionViews["RoomMemberActionsScreen"].exists)
        XCTAssertFalse(app.staticTexts["Project"].exists)
        XCTAssertTrue(timelineViewport(in: app).waitForExistence(timeout: 5))
    }

    func testRoomDetailsProfileEditMockFlow() {
        let app = launchRoomApp()

        XCTAssertTrue(app.buttons["RoomDetailsButton"].waitForExistence(timeout: 5))
        tap(app.buttons["RoomDetailsButton"])
        XCTAssertTrue(app.collectionViews["RoomDetailsScreen"].waitForExistence(timeout: 5))

        let nameField = app.textFields["RoomProfileNameField"]
        let topicField = app.textFields["RoomProfileTopicField"]
        XCTAssertTrue(waitForNonEmptyValue(nameField, timeout: 5))
        XCTAssertTrue(waitForNonEmptyValue(topicField, timeout: 5))
        nameField.tap()
        nameField.typeText(" Updated")
        dismissKeyboardIfPresent(app: app)
        let aliasField = app.textFields["RoomCanonicalAliasField"]
        XCTAssertTrue(revealRoomDetailsElement(aliasField, app: app, timeout: 10))
        dismissKeyboardIfPresent(app: app)
        XCTAssertTrue(app.buttons["RoomProfileSaveButton"].isEnabled)
        tap(app.buttons["RoomProfileSaveButton"])

        let profileMessage = app.staticTexts["RoomDetailsMessage"]
        XCTAssertTrue(revealRoomDetailsElement(profileMessage, app: app, timeout: 10, direction: .down))
        XCTAssertEqual(profileMessage.label, "Profile updated.")
    }

    func testRoomPersonalNotesRendersAndAddsPrivateNote() {
        let app = launchRoomApp(roomNotes: true)

        tap(app.buttons["RoomDetailsButton"], timeout: 5)
        XCTAssertTrue(app.collectionViews["RoomDetailsScreen"].waitForExistence(timeout: 5))
        let notesLink = app.buttons["RoomPersonalNotesLink"]
        XCTAssertTrue(revealRoomDetailsElement(notesLink, app: app, timeout: 5))
        tap(notesLink)

        XCTAssertTrue(app.collectionViews["RoomNotesScreen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Review the launch checklist"].exists)
        XCTAssertTrue(app.staticTexts["Discuss the migration privately"].exists)
        XCTAssertTrue(app.staticTexts["Private to your account. Synced across Synara clients; never posted to the room."].exists)

        let editor = app.textViews["RoomNotesBodyEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("iOS parity note")
        let keyboardDone = app.toolbars.buttons["Done"]
        XCTAssertTrue(keyboardDone.waitForExistence(timeout: 5))
        tap(keyboardDone)
        tap(app.buttons["RoomNotesAddButton"], timeout: 5)
        XCTAssertTrue(app.staticTexts["iOS parity note"].waitForExistence(timeout: 5))

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Room Personal Notes"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    /// Room Details → Links & Files lists what the room shared, narrows by
    /// kind and period, and a row jumps back to its message.
    func testRoomLinksAndFilesListsNarrowsAndJumpsToTheMessage() {
        let app = launchRoomApp()

        tap(app.buttons["RoomDetailsButton"], timeout: 5)
        XCTAssertTrue(app.collectionViews["RoomDetailsScreen"].waitForExistence(timeout: 5))
        let sharedLink = app.buttons["RoomSharedLink"]
        XCTAssertTrue(revealRoomDetailsElement(sharedLink, app: app, timeout: 5, direction: .down))
        tap(sharedLink)

        let list = app.collectionViews["RoomSharedScreen"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        // The fixture arrives in batches of four; the list keeps asking by
        // itself until the 30 days are covered.
        func allChip(_ label: String) -> XCUIElement {
            app.buttons.matching(
                NSPredicate(format: "identifier == %@ AND label == %@", "RoomSharedKind-all", label)
            ).firstMatch
        }
        XCTAssertTrue(allChip("All 7").waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["RoomSharedKind-links"].label, "Links 3")
        XCTAssertTrue(app.staticTexts["permissions-spec.pdf"].exists)
        XCTAssertTrue(app.staticTexts["docs.example.org/specs/permissions-v2"].exists)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Room Links and Files"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        list.swipeUp()
        XCTAssertTrue(app.staticTexts["That is everything from the last 30 days."].waitForExistence(timeout: 5))
        list.swipeDown()

        tap(app.buttons["RoomSharedKind-files"], timeout: 5)
        XCTAssertTrue(app.staticTexts["permissions-spec.pdf"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["whiteboard.jpg"].exists, "Files leaves photos out")
        tap(app.buttons["RoomSharedKind-all"], timeout: 5)

        tap(app.buttons["RoomSharedRangeMenu"], timeout: 5)
        tap(app.buttons["All time"], timeout: 5)
        XCTAssertTrue(allChip("All 10").waitForExistence(timeout: 10))
        tap(app.buttons["RoomSharedRangeMenu"], timeout: 5)
        tap(app.buttons["7 days"], timeout: 5)
        XCTAssertTrue(allChip("All 5").waitForExistence(timeout: 10))

        tap(app.buttons["RoomSharedJump-$text:!project:matrix.org"], timeout: 5)
        XCTAssertTrue(app.collectionViews["RoomDetailsScreen"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(timelineViewport(in: app).waitForExistence(timeout: 5))
    }

    func testRoomPersonalNotesExposesExistingItemEditor() {
        let app = launchRoomApp(roomNotes: true)

        tap(app.buttons["RoomDetailsButton"], timeout: 5)
        XCTAssertTrue(app.collectionViews["RoomDetailsScreen"].waitForExistence(timeout: 5))
        let notesLink = app.buttons["RoomPersonalNotesLink"]
        XCTAssertTrue(revealRoomDetailsElement(notesLink, app: app, timeout: 5))
        tap(notesLink)

        XCTAssertTrue(app.collectionViews["RoomNotesScreen"].waitForExistence(timeout: 5))
        let noteRow = app.staticTexts["Discuss the migration privately"]
        XCTAssertTrue(noteRow.waitForExistence(timeout: 5))
        noteRow.press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["Move Down"].waitForExistence(timeout: 5))
        tap(app.buttons["pencil"], timeout: 5)

        let editBody = app.textViews["RoomNotesEditBody"]
        XCTAssertTrue(editBody.waitForExistence(timeout: 5))
        XCTAssertEqual(editBody.value as? String, "Discuss the migration privately")
        XCTAssertTrue(app.buttons["RoomNotesEditSave"].exists)
        editBody.tap()
        editBody.typeText(" updated")
        tap(app.buttons["RoomNotesEditSave"], timeout: 5)
        let updatedText = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "updated")
        ).firstMatch
        XCTAssertTrue(updatedText.waitForExistence(timeout: 5))
    }

    func testLargeRoomFixtureRendersAndScrolls() {
        let app = launchLargeRoomsApp()

        let roomList = app.collectionViews["RoomList"]
        XCTAssertTrue(roomList.waitForExistence(timeout: 5))
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 5))

        roomList.swipeUp()
        XCTAssertTrue(app.cells.firstMatch.exists)
    }

    /// The table is flipped (newest row first in UIKit's order); assistive
    /// technologies must still meet the messages oldest to newest.
    func testTimelineAccessibilityOrderIsChronological() {
        let app = launchRoomApp()
        let viewport = timelineViewport(in: app)
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "pinned=true", timeout: 5))

        let cells = viewport.cells.allElementsBoundByIndex.filter { $0.frame.height > 1 }
        XCTAssertGreaterThan(cells.count, 2)
        let tops = cells.map(\.frame.minY)
        XCTAssertEqual(tops, tops.sorted(), "accessibility order must run top to bottom (oldest first): \(tops)")
    }

    func testLargeTimelineFixtureRendersAndScrolls() {
        let app = launchLargeTimelineApp()

        XCTAssertTrue(app.staticTexts["Synthetic message 999"].waitForExistence(timeout: 5))

        app.swipeDown()
        XCTAssertTrue(app.buttons["TimelineSearchButton"].exists)
    }

    func testVerticalTimelineDragStartingOnGroupedMessageRetainsScrollOwnership() {
        let app = launchRoomApp(timestampGestureRegression: true)
        let viewport = timelineViewport(in: app)
        let verticallyDraggedGroupedMessage = app.descendants(matching: .any)
            .matching(identifier: "TimelineItem-$gesture-b:!project:matrix.org")
            .firstMatch
        let horizontallySwipedGroupedMessage = app.descendants(matching: .any)
            .matching(identifier: "TimelineItem-$gesture-b:!project:matrix.org")
            .firstMatch

        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertTrue(verticallyDraggedGroupedMessage.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "pinned=true", timeout: 5))

        let start = verticallyDraggedGroupedMessage.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = start.withOffset(CGVector(dx: 0, dy: 220))
        start.press(forDuration: 0.05, thenDragTo: end)

        XCTAssertTrue(
            waitForViewportDiagnostics(viewport, containing: "pinned=false", timeout: 5),
            "A vertical drag beginning on a grouped message must scroll the native timeline. Diagnostics: \(String(describing: viewport.value))"
        )
        XCTAssertTrue(app.buttons["JumpToLatestButton"].waitForExistence(timeout: 5))

        tap(app.buttons["JumpToLatestButton"])
        XCTAssertTrue(horizontallySwipedGroupedMessage.waitForExistence(timeout: 5))
        XCTAssertTrue(
            waitForViewportDiagnostics(viewport, containing: "pinned=true", timeout: 5),
            "The timeline must settle at live before testing the horizontal affordance. Diagnostics: \(String(describing: viewport.value))"
        )
        let horizontalStart = horizontallySwipedGroupedMessage.coordinate(
            withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)
        )
        let horizontalEnd = horizontalStart.withOffset(CGVector(dx: -120, dy: 0))
        horizontalStart.press(forDuration: 0.05, thenDragTo: horizontalEnd)
        XCTAssertTrue(
            waitForViewportDiagnostics(
                viewport,
                containing: "revealedTimestamp=$gesture-b:!project:matrix.org",
                timeout: 1.5
            ),
            "A new left swipe must reveal only its own grouped row, never the row from a failed vertical gesture. Diagnostics: \(String(describing: viewport.value))"
        )
    }

    func testTimestampRevealIgnoresUngroupedMessageAfterGestureSettles() {
        let app = launchRoomApp(timestampGestureRegression: true)
        let viewport = timelineViewport(in: app)
        let ungroupedMessage = app.descendants(matching: .any)
            .matching(identifier: "TimelineItem-$alex-thread:!project:matrix.org")
            .firstMatch

        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertTrue(ungroupedMessage.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "pinned=true", timeout: 5))

        let start = ungroupedMessage.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        let end = start.withOffset(CGVector(dx: -120, dy: 0))
        start.press(forDuration: 0.05, thenDragTo: end)

        let gestureSettlement = expectation(description: "Allow any asynchronous reveal callback and snapshot to settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
            gestureSettlement.fulfill()
        }
        wait(for: [gestureSettlement], timeout: 1.5)

        XCTAssertTrue(
            String(describing: viewport.value).contains("revealedTimestamp=none"),
            "A deliberate swipe beginning on an ungrouped row must not reveal any timestamp. Diagnostics: \(String(describing: viewport.value))"
        )
    }

    func testStableViewportThreeMessageScrollJumpLatestAndFiveThousandEventBoundedness() {
        let app = launchLargeTimelineApp(count: 5000)
        let viewport = timelineViewport(in: app)

        XCTAssertTrue(viewport.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Synthetic message 4999"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "renderedEvents=300", timeout: 5))

        let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
        let end = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.68))
        start.press(forDuration: 0.05, thenDragTo: end)

        XCTAssertTrue(app.buttons["JumpToLatestButton"].waitForExistence(timeout: 5))
        tap(app.buttons["JumpToLatestButton"])
        XCTAssertTrue(app.staticTexts["Synthetic message 4999"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "pinned=true", timeout: 5))

        let diagnostics = viewportDiagnostics(viewport)
        let visibleCells = Int(diagnostics["visibleCells"] ?? "")
        XCTAssertNotNil(visibleCells)
        XCTAssertLessThan(visibleCells ?? .max, 40)
    }

    func testStableViewportPreservesAnchorAcrossVariableHeightReplacement() {
        let app = launchLargeTimelineApp(count: 40, scenario: "height-change")
        let viewport = timelineViewport(in: app)

        XCTAssertTrue(viewport.waitForExistence(timeout: 8))
        viewport.swipeDown(velocity: .slow)
        let anchorBefore = viewportDiagnostics(viewport)["topEvent"]
        XCTAssertNotNil(anchorBefore)

        // Message 137 grows by 180 lines below the reading position. The
        // timeline lists only on-screen rows to assistive technologies, so
        // the off-screen row's text is not the signal that the replacement
        // landed: the viewport reports the rows it redrew in place, after
        // restoring the anchor.
        let replacementDeadline = Date().addingTimeInterval(12)
        func replacementLanded() -> Bool {
            (viewportDiagnostics(viewport)["reconfiguredEvents"] ?? "")
                .split(separator: ",")
                .contains("$synthetic-137:matrix.org")
        }
        while replacementLanded() == false, Date() < replacementDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(
            replacementLanded(),
            "The variable-height replacement must redraw message 137. Diagnostics: \(String(describing: viewport.value))"
        )
        XCTAssertEqual(viewportDiagnostics(viewport)["topEvent"], anchorBefore)

        // The replaced row really is the expanded message: scroll down to it
        // as a reader would.
        let expanded = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Expanded variable-height message 137")
        ).firstMatch
        for _ in 0..<6 where expanded.exists == false {
            viewport.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(expanded.waitForExistence(timeout: 5))
    }

    func testStableViewportPreservesAnchorAcrossPrependSnapshot() {
        let app = launchLargeTimelineApp(count: 40, scenario: "prepend")
        let viewport = timelineViewport(in: app)

        XCTAssertTrue(viewport.waitForExistence(timeout: 8))
        viewport.swipeDown(velocity: .slow)
        let anchorBefore = viewportDiagnostics(viewport)["topEvent"]
        XCTAssertNotNil(anchorBefore)

        XCTAssertTrue(waitForViewportDiagnostics(viewport, containing: "renderedEvents=90", timeout: 12))
        XCTAssertEqual(viewportDiagnostics(viewport)["topEvent"], anchorBefore)
    }

    func testStableViewportRapidRoomSwitchingRejectsStaleRouteUpdates() {
        let app = launchSignedInRoomsApp()

        tap(app.buttons["RoomRow-!project:matrix.org"], timeout: 5)
        let initialProjectViewport = timelineViewport(in: app)
        XCTAssertTrue(waitForViewportDiagnostics(initialProjectViewport, containing: "routeID=!project:matrix.org", timeout: 5))
        XCTAssertTrue(waitForViewportDiagnostics(initialProjectViewport, containing: "newestEvent=$alex-thread:!project:matrix.org", timeout: 5))
        let initialDiagnostics = viewportDiagnostics(initialProjectViewport)
        let initialRouteID = initialDiagnostics["routeID"]
        let initialGeneration = Int(initialDiagnostics["generation"] ?? "")
        XCTAssertNotNil(initialRouteID)
        XCTAssertEqual(initialGeneration, 1)
        tap(app.buttons["Back"], timeout: 5)
        tap(app.buttons["RoomRow-!general:matrix.org"], timeout: 5)
        let generalViewport = timelineViewport(in: app)
        XCTAssertTrue(waitForViewportDiagnostics(generalViewport, containing: "routeID=!general:matrix.org", timeout: 5))
        XCTAssertTrue(waitForViewportDiagnostics(generalViewport, containing: "newestEvent=$alex-thread:!general:matrix.org", timeout: 5))
        let generalRouteID = viewportDiagnostics(generalViewport)["routeID"]
        XCTAssertNotNil(generalRouteID)
        tap(app.buttons["Back"], timeout: 5)
        tap(app.buttons["RoomRow-!project:matrix.org"], timeout: 5)

        let finalViewport = timelineViewport(in: app)
        XCTAssertTrue(waitForViewportDiagnostics(finalViewport, containing: "routeID=!project:matrix.org", timeout: 8))
        XCTAssertTrue(waitForViewportDiagnostics(finalViewport, containing: "newestEvent=$alex-thread:!project:matrix.org", timeout: 5))
        XCTAssertTrue(waitForViewportDiagnostics(finalViewport, containing: "pinned=true", timeout: 5))
        let diagnostics = viewportDiagnostics(finalViewport)
        let finalRouteID = diagnostics["routeID"]
        let finalGeneration = Int(diagnostics["generation"] ?? "")
        XCTAssertNotNil(finalRouteID)
        XCTAssertEqual(finalGeneration, 1)
        XCTAssertNotEqual(finalRouteID, initialRouteID)
        XCTAssertNotEqual(finalRouteID, generalRouteID)
        XCTAssertEqual(diagnostics["newestEvent"], "$alex-thread:!project:matrix.org")
        XCTAssertFalse(finalViewport.value.debugDescription.contains("!general:matrix.org"))
    }

    func testComposerSendsMockMessage() {
        let app = launchRoomApp()

        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText("hello from ui")
        XCTAssertTrue(app.buttons["ComposerSendButton"].waitForExistence(timeout: 5))
        tap(app.buttons["ComposerSendButton"])

        let sentMessage = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "hello from ui")).firstMatch
        XCTAssertTrue(sentMessage.waitForExistence(timeout: 5))
    }

    func testAccessibilityComposerContainsEditorAndPrimaryToolsAreActuallyHittable() {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_ID"] = "!project:matrix.org"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_TITLE"] = "Project"
        launch(app, contentSizeCategory: "UICTContentSizeCategoryAccessibilityXL")

        let window = app.windows.firstMatch
        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(composer.frame.minX, window.frame.minX)
        XCTAssertLessThanOrEqual(composer.frame.maxX, window.frame.maxX)
        XCTAssertGreaterThan(composer.frame.height, 34)

        for identifier in ["AttachmentButton", "ComposerFormattingToggle"] {
            let control = app.buttons[identifier]
            XCTAssertTrue(control.waitForExistence(timeout: 5), "Missing \(identifier)")
            assertNominalMinimumHitRegion(control, identifier: identifier)
            XCTAssertTrue(control.isHittable, "Obscured hit region for \(identifier)")
        }
        XCTAssertFalse(app.buttons["StickerPackButton"].exists)

        app.buttons["ComposerFormattingToggle"].tap()
        let formattingBar = app.scrollViews["ComposerFormattingBar"]
        XCTAssertTrue(formattingBar.waitForExistence(timeout: 5))
        let visibleFormatActions = formattingBar.buttons.allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertGreaterThanOrEqual(visibleFormatActions.count, 2)
        for action in visibleFormatActions {
            assertNominalMinimumHitRegion(action, identifier: action.identifier)
        }
        let bold = app.buttons["ComposerFormat-bold"]
        XCTAssertTrue(bold.isHittable)
        bold.tap()

        app.buttons["AttachmentButton"].tap()
        XCTAssertTrue(app.otherElements["AttachmentOptionsSheet"].waitForExistence(timeout: 5))
        tap(app.buttons["AttachmentOption-Photo or Video"])

        let sheetDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: app.otherElements["AttachmentOptionsSheet"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [sheetDismissed], timeout: 5), .completed)
        XCTAssertTrue(composer.isHittable)
        composer.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Tapping the composer must restore keyboard focus")
        composer.typeText("Accessible send")
        let send = app.buttons["ComposerSendButton"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        assertNominalMinimumHitRegion(send, identifier: "ComposerSendButton")
        XCTAssertTrue(send.isHittable)
        send.tap()
        let sentMessage = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "Accessible send")
        ).firstMatch
        XCTAssertTrue(sentMessage.waitForExistence(timeout: 5))
    }

    func testComposerFormattingToolbarSendsRenderedMessage() {
        let app = launchRoomApp()

        tap(app.buttons["ComposerFormattingToggle"])
        XCTAssertTrue(app.scrollViews["ComposerFormattingBar"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["ComposerFormat-bold"].exists)
        XCTAssertTrue(app.buttons["ComposerFormat-bulletList"].exists)
        XCTAssertTrue(app.buttons["ComposerFormat-underline"].exists)
        XCTAssertTrue(app.buttons["ComposerFormat-spoiler"].exists)
        XCTAssertTrue(app.buttons["ComposerFormat-heading1"].exists)
        XCTAssertTrue(app.buttons["ComposerFormat-heading2"].exists)
        XCTAssertTrue(app.buttons["ComposerFormat-heading3"].exists)

        tap(app.buttons["ComposerFormat-bold"])
        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertEqual(composer.value as? String, "**bold text**")

        tap(app.buttons["ComposerSendButton"])
        XCTAssertTrue(app.staticTexts["bold text"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["**bold text**"].exists)
    }

    func testMediaUploadAddsAttachmentPlaceholder() {
        let app = launchRoomApp()

        tap(app.buttons["AttachmentButton"])
        XCTAssertTrue(app.otherElements["AttachmentOptionsSheet"].waitForExistence(timeout: 5))
        tap(app.buttons["AttachmentOption-Photo or Video"])

        let draftList = identifiedElement(in: app, "ComposerAttachmentDraftList")
        XCTAssertTrue(draftList.waitForExistence(timeout: 5))
        XCTAssertTrue(identifiedElement(in: app, "ComposerAttachmentDraft-synara-upload.jpg").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["MediaPlaceholder-synara-upload.jpg"].exists)
        XCTAssertTrue(app.buttons["ComposerSendButton"].waitForExistence(timeout: 5))
        tap(app.buttons["ComposerSendButton"])

        XCTAssertTrue(app.buttons["MediaPlaceholder-synara-upload.jpg"].waitForExistence(timeout: 5))
        XCTAssertFalse(draftList.exists)
    }

    func testFileUploadAddsAttachmentPlaceholder() {
        let app = launchRoomApp()
        let viewport = timelineViewport(in: app)
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        let generation = (viewport.value as? String)?.components(separatedBy: ";").first { $0.hasPrefix("generation=") }
        XCTAssertNotNil(generation)

        tap(app.buttons["AttachmentButton"])
        XCTAssertTrue(app.otherElements["AttachmentOptionsSheet"].waitForExistence(timeout: 5))
        tap(app.buttons["AttachmentOption-File"])

        let draftList = identifiedElement(in: app, "ComposerAttachmentDraftList")
        XCTAssertTrue(draftList.waitForExistence(timeout: 5))
        XCTAssertTrue(identifiedElement(in: app, "ComposerAttachmentDraft-synara-upload.pdf").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["MediaPlaceholder-synara-upload.pdf"].exists)
        XCTAssertTrue(app.buttons["ComposerSendButton"].waitForExistence(timeout: 5))
        tap(app.buttons["ComposerSendButton"])

        XCTAssertTrue(app.buttons["MediaPlaceholder-synara-upload.pdf"].waitForExistence(timeout: 5))
        XCTAssertFalse(draftList.exists)
        XCTAssertEqual((viewport.value as? String)?.components(separatedBy: ";").first { $0.hasPrefix("generation=") }, generation)
    }

    func testThreadViewOpensAndRepliesFromTimeline() {
        let app = launchRoomApp(environment: ["SYNARA_UI_TEST_THREAD_DISPLAY": "full"])
        let threadButton = app.buttons["ThreadButton-$security:!project:matrix.org"]

        XCTAssertTrue(threadButton.waitForExistence(timeout: 5))
        tap(threadButton)
        XCTAssertTrue(app.staticTexts["ThreadTimelineTitle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.scrollViews["ThreadTimelineList"].exists)

        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText("replying in thread")
        tap(app.buttons["ComposerSendButton"])

        XCTAssertTrue(app.staticTexts["replying in thread"].waitForExistence(timeout: 5))
    }

    func testInlineThreadExpandsBeneathRootAndOpensSheet() {
        let app = launchRoomApp()
        let root = "$security:!project:matrix.org"
        let threadButton = app.buttons["ThreadButton-\(root)"]

        XCTAssertTrue(threadButton.waitForExistence(timeout: 5))
        tap(threadButton)
        XCTAssertTrue(app.buttons["InlineThreadOpen-\(root)"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["InlineThreadReply-\(root)"].exists)
        XCTAssertFalse(app.staticTexts["ThreadTimelineTitle"].exists)

        tap(app.buttons["InlineThreadReply-\(root)"])
        XCTAssertTrue(app.staticTexts["ThreadTimelineTitle"].waitForExistence(timeout: 5))
        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText("inline thread reply")
        tap(app.buttons["ComposerSendButton"])
        XCTAssertTrue(app.staticTexts["inline thread reply"].waitForExistence(timeout: 5))
    }

    func testSheetThreadDisplayPresentsThreadOverRoom() {
        let app = launchRoomApp(environment: ["SYNARA_UI_TEST_THREAD_DISPLAY": "sheet"])
        let threadButton = app.buttons["ThreadButton-$security:!project:matrix.org"]

        XCTAssertTrue(threadButton.waitForExistence(timeout: 5))
        tap(threadButton)
        XCTAssertTrue(app.staticTexts["ThreadTimelineTitle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.scrollViews["ThreadTimelineList"].exists)
    }

    func testEncryptedTimelineShowsCryptoStatusRecoveryBannerAndSafePlaceholder() {
        let app = launchEncryptedRoomApp()

        XCTAssertTrue(timelineViewport(in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(
            waitForTimelineElement(app.otherElements["EncryptedRecoveryBanner"], app: app, timeout: 5, preferredSwipe: .down)
        )
        XCTAssertTrue(
            waitForTimelineElement(app.staticTexts["Encrypted history needs attention"], app: app, timeout: 5, preferredSwipe: .down)
        )
        XCTAssertTrue(waitForTimelineElement(app.buttons["Retry Decryption"], app: app, timeout: 5, preferredSwipe: .down))
        XCTAssertTrue(waitForTimelineElement(app.buttons["Review Security"], app: app, timeout: 5, preferredSwipe: .down))
        XCTAssertTrue(waitForTimelineElement(app.staticTexts["Decrypted encrypted-room message"], app: app, timeout: 5))
        XCTAssertTrue(
            waitForTimelineElement(
                app.staticTexts["Encrypted content unavailable. Actions and media downloads are blocked until keys are available."],
                app: app,
                timeout: 5
            )
        )
    }

    func testFavoritesStartImmediatelyBelowRoomFilters() {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_FAVORITES"] = "1"
        launch(app)
        let favorites = app.staticTexts["Favorites"]
        XCTAssertTrue(favorites.waitForExistence(timeout: 5))
        let filters = identifiedElement(in: app, "RoomFilterStrip")
        XCTAssertTrue(filters.exists)
        XCTAssertGreaterThanOrEqual(favorites.frame.minY, filters.frame.maxY)
        XCTAssertLessThanOrEqual(favorites.frame.minY - filters.frame.maxY, 32)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Favorites spacing"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testUnverifiedDeviceWithReadableMessagesDoesNotOfferDecryptionRetry() {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_ID"] = "!project:matrix.org"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_TITLE"] = "Project"
        app.launchEnvironment["SYNARA_UI_TEST_CRYPTO_VERIFICATION_ONLY"] = "1"
        launch(app)
        XCTAssertTrue(timelineViewport(in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(waitForTimelineElement(app.staticTexts["Verify this device"], app: app, timeout: 5, preferredSwipe: .down))
        XCTAssertFalse(app.staticTexts["Encrypted history needs attention"].exists)
        XCTAssertFalse(app.buttons["EncryptedRecoveryRetryButton"].exists)
        XCTAssertTrue(app.buttons["EncryptedRecoverySettingsButton"].exists)
    }

    func testComposerJoinsTheSoftwareKeyboardWithoutHomeIndicatorPadding() {
        let app = launchRoomApp()
        let field = composerField(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        // The keyboard's AX frame excludes QuickType / Write with Siri.
        // Its inputView is the full system surface, including that assistant.
        let inputView = app.otherElements["inputView"].firstMatch
        XCTAssertTrue(inputView.exists)
        let gap = inputView.frame.minY - field.frame.maxY
        XCTAssertGreaterThanOrEqual(gap, 0)
        XCTAssertLessThanOrEqual(gap, 16, "The composer must keep only its normal inner padding above the system input surface")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Composer keyboard join"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testActivityInboxShowsUnreadRooms() {
        let app = launchSignedInActivityApp()

        XCTAssertTrue(app.staticTexts["Activity"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["ActivityRow-!project:matrix.org"].waitForExistence(timeout: 10))

        let unreadRoomsDisclosure = app.buttons["Unread rooms"]
        if unreadRoomsDisclosure.waitForExistence(timeout: 2) {
            tap(unreadRoomsDisclosure)
            XCTAssertTrue(app.buttons["ActivityRow-!general:matrix.org"].waitForExistence(timeout: 5))
        }
    }

    func testAccessibilityNotificationFinalRowCanScrollAboveAndReceiveTap() {
        let app = launchSignedInActivityApp(
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXL"
        )
        let disclosure = identifiedElement(in: app, "ActivityUnreadRoomsDisclosure")
        let inbox = app.collectionViews["ActivityInboxList"]
        XCTAssertTrue(revealForExistence(disclosure, in: inbox))
        tap(disclosure)

        let row = app.buttons["ActivityRow-!general:matrix.org"]
        XCTAssertTrue(revealForDirectHit(row, in: inbox, app: app))
        assertAboveFloatingTabBar(row, app: app)
        row.tap()
        XCTAssertTrue(timelineViewport(in: app).waitForExistence(timeout: 8))
    }

    func testLogoutReturnsToSignedOutShell() {
        let app = launchSignedInSettingsApp()

        tapSettingsElement(app.buttons["LogoutButton"], app: app, timeout: 10)
        tap(app.buttons["ConfirmLogoutButton"].firstMatch, timeout: 5)

        XCTAssertTrue(app.textFields["HomeserverAddressField"].waitForExistence(timeout: 5))
    }

    func testAccessibilitySettingsFinalActionCanScrollAboveAndReceiveTap() {
        let app = launchSignedInSettingsApp(
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXL"
        )
        let logout = app.buttons["LogoutButton"]
        XCTAssertTrue(revealForDirectHit(logout, in: app.collectionViews["SettingsScreen"], app: app))
        assertAboveFloatingTabBar(logout, app: app)
        logout.tap()
        XCTAssertTrue(app.buttons["ConfirmLogoutButton"].waitForExistence(timeout: 5))
    }

    func testAccessibilityPushedSettingsFinalActionCanScrollAboveAndReceiveTap() throws {
        let app = launchSignedInSettingsApp(
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXL"
        )
        // Media & links ends with a toggle (Appearance's last one moved to Privacy).
        tapSettingsElement(app.buttons["RichLinkSettingsLink"], app: app, timeout: 10)
        let mediaList = app.collectionViews["RichLinkSettingsScreen"]
        XCTAssertTrue(mediaList.waitForExistence(timeout: 5))

        let finalAction = app.switches["RichLinkShortenLinksToggle"]
        XCTAssertTrue(revealForDirectHit(finalAction, in: mediaList, app: app))
        assertAboveFloatingTabBar(finalAction, app: app)
        let originalValue = try XCTUnwrap(finalAction.value as? String)
        XCTAssertTrue(["0", "1"].contains(originalValue))
        // SwiftUI exposes both the combined label/control row and the native
        // switch. Target the actual control rather than a relative point in
        // the much larger row, whose geometry changes with Dynamic Type.
        let rowFrame = finalAction.frame
        let nativeSwitches = app.switches.allElementsBoundByIndex.filter {
            $0.identifier.isEmpty && rowFrame.contains($0.frame) && $0.frame.width < rowFrame.width
        }
        XCTAssertEqual(nativeSwitches.count, 1)
        let nativeSwitch = try XCTUnwrap(nativeSwitches.first)
        assertAboveFloatingTabBar(nativeSwitch, app: app)
        nativeSwitch.tap()
        let valueChanged = NSPredicate(format: "value == %@", originalValue == "0" ? "1" : "0")
        expectation(for: valueChanged, evaluatedWith: finalAction)
        // Read the SwiftUI row's value after the single native-control tap.
        waitForExpectations(timeout: 10)
    }

    func testSettingsShowsNotificationSectionsAndReleaseLinks() {
        let app = launchSignedInSettingsApp()

        tapSettingsElement(app.buttons["NotificationSettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.collectionViews["NotificationSettingsScreen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["NotificationPermissionButton"].waitForExistence(timeout: 5))
        // Push registration is on Diagnostics (review-2 IOSS-18); Notifications links to it.
        tapSettingsElement(app.buttons["NotificationDiagnosticsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.collectionViews["NotificationDiagnosticsScreen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["PushRegistrationButton"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.collectionViews["NotificationSettingsScreen"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        tapSettingsElement(app.buttons["AppearanceSettingsLink"], app: app, timeout: 10)
        let appearanceScreen = app.collectionViews["AppearanceSettingsScreen"]
        XCTAssertTrue(appearanceScreen.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Appearance"].exists)
        XCTAssertTrue(
            revealForDirectHit(
                identifiedElement(in: app, "AppearanceTextSizeRow"),
                in: appearanceScreen,
                app: app
            )
        )
        app.navigationBars.buttons.element(boundBy: 0).tap()

        tapSettingsElement(app.buttons["SecuritySettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.collectionViews["SecuritySettingsScreen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Device verification"].exists)
        XCTAssertTrue(app.staticTexts["Key recovery"].exists)
        XCTAssertTrue(app.staticTexts["Key backup"].exists)
        XCTAssertFalse(app.staticTexts["Session storage"].exists, "implementation readouts are on Advanced")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        tapSettingsElement(app.buttons["AdvancedSettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.collectionViews["AdvancedSettingsScreen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Session storage"].exists)
        XCTAssertTrue(identifiedElement(in: app, "SettingsRtcTransportsDiagnostic").exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Licenses, Privacy policy and Support are rows of About now.
        XCTAssertTrue(revealSettingsElement(app.buttons["AboutSettingsLink"], app: app, timeout: 10))
        XCTAssertFalse(app.buttons["LicensesSettingsLink"].exists)
        XCTAssertFalse(app.buttons["PrivacyPolicySettingsLink"].exists)
        XCTAssertFalse(app.buttons["SupportSettingsLink"].exists)
    }

    /// Every row of the regrouped root list opens its page (App, Chat,
    /// Account, Advanced, as on desktop) and returns to the list.
    func testSettingsRootListOpensEveryPage() {
        let app = launchSignedInSettingsApp()
        XCTAssertTrue(app.collectionViews["SettingsScreen"].waitForExistence(timeout: 10))

        let pages: [(link: String, screen: String)] = [
            ("AccountSettingsLink", "AccountSettingsScreen"),
            ("GeneralSettingsLink", "GeneralSettingsScreen"),
            ("AppearanceSettingsLink", "AppearanceSettingsScreen"),
            ("NotificationSettingsLink", "NotificationSettingsScreen"),
            ("MessagesSettingsLink", "MessagesSettingsScreen"),
            ("RichLinkSettingsLink", "RichLinkSettingsScreen"),
            ("PrivacySettingsLink", "PrivacySettingsScreen"),
            ("SecuritySettingsLink", "SecuritySettingsScreen"),
            ("SessionsSettingsLink", "SessionsSettingsScreen"),
            ("AdvancedSettingsLink", "AdvancedSettingsScreen"),
            ("DiagnosticsSettingsLink", "NotificationDiagnosticsScreen"),
            ("AboutSettingsLink", "AboutSettingsScreen"),
        ]
        for page in pages {
            tapSettingsElement(app.buttons[page.link], app: app, timeout: 10)
            XCTAssertTrue(
                identifiedElement(in: app, page.screen).waitForExistence(timeout: 10),
                "\(page.link) did not open \(page.screen)"
            )
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.collectionViews["SettingsScreen"].waitForExistence(timeout: 5))
        }

        // The moved switches, top to bottom (the reveal helper only scrolls down).
        app.collectionViews["SettingsScreen"].swipeDown()
        app.collectionViews["SettingsScreen"].swipeDown()
        tapSettingsElement(app.buttons["GeneralSettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.switches["AppearanceHour24Toggle"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tapSettingsElement(app.buttons["MessagesSettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.switches["SyncDraftsToggle"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tapSettingsElement(app.buttons["PrivacySettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.switches["AppearanceHideActivityToggle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["SettingsBlockUserButton"].exists)
    }

    func testRichLinkSettingsDefaultOnAndGifSearchNeedsAKey() {
        let app = launchSignedInSettingsApp()

        tapSettingsElement(app.buttons["RichLinkSettingsLink"], app: app, timeout: 10)
        let screen = app.collectionViews["RichLinkSettingsScreen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 5))
        let gifSearch = app.switches["RichLinkGifSearchToggle"]
        let inlineGifs = app.switches["RichLinkInlineGifToggle"]
        let trustedPreviews = app.descendants(matching: .any)
            .matching(
                NSPredicate(
                    format: "(elementType == %lu OR elementType == %lu) AND label == %@",
                    XCUIElement.ElementType.button.rawValue,
                    XCUIElement.ElementType.staticText.rawValue,
                    "Trusted rooms"
                )
            )
            .firstMatch
        let trustedDetail = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS %@", "Load previews automatically in direct messages"))
            .firstMatch
        let xPosts = app.switches["RichLinkXPostsToggle"]
        XCTAssertTrue(revealForDirectHit(gifSearch, in: screen, app: app))
        // Test builds carry no Klipy key, so GIF search is off and cannot be turned on.
        XCTAssertEqual(gifSearch.value as? String, "0")
        XCTAssertFalse(gifSearch.isEnabled)
        XCTAssertTrue(app.staticTexts["GIF search is not set up for this build."].exists)
        XCTAssertTrue(revealForDirectHit(inlineGifs, in: screen, app: app))
        XCTAssertEqual(inlineGifs.value as? String, "1")
        XCTAssertTrue(revealForDirectHit(trustedPreviews, in: screen, app: app))
        XCTAssertTrue(trustedDetail.waitForExistence(timeout: 5))
        XCTAssertTrue(revealForDirectHit(xPosts, in: screen, app: app))
        XCTAssertEqual(xPosts.value as? String, "1")
    }

    func testSettingsShowsEncryptedRecoveryControlsWhenNeeded() {
        let app = launchEncryptedSettingsApp()

        tapSettingsElement(app.buttons["SecuritySettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.collectionViews["SecuritySettingsScreen"].waitForExistence(timeout: 5))
        let verificationRow = identifiedElement(in: app, "SecurityDeviceVerificationRow")
        XCTAssertTrue(revealSettingsElement(verificationRow, app: app, timeout: 10))
        XCTAssertEqual(verificationRow.value as? String, "Unverified")
        let recoveryRow = identifiedElement(in: app, "SecurityKeyRecoveryRow")
        XCTAssertTrue(revealSettingsElement(recoveryRow, app: app, timeout: 10))
        XCTAssertEqual(recoveryRow.value as? String, "Needs Recovery")
        let backupRow = identifiedElement(in: app, "SecurityKeyBackupRow")
        XCTAssertTrue(revealSettingsElement(backupRow, app: app, timeout: 10))
        XCTAssertEqual(backupRow.value as? String, "Unavailable")
        XCTAssertTrue(revealSettingsElement(app.buttons["RequestDeviceVerificationButton"], app: app, timeout: 10))
        XCTAssertTrue(revealSettingsElement(app.secureTextFields["RecoveryKeyField"], app: app, timeout: 10))
        app.secureTextFields["RecoveryKeyField"].tap()
        app.secureTextFields["RecoveryKeyField"].typeText("mock-recovery-key")
        XCTAssertTrue(revealSettingsElement(app.buttons["RecoverKeysButton"], app: app, timeout: 10))
    }

    func testAboutScreenShowsVersionBuildLicenseSupportAndPrivacyLinks() {
        let app = launchSignedInSettingsApp()
        XCTAssertTrue(app.collectionViews["SettingsScreen"].waitForExistence(timeout: 10))

        tapSettingsElement(app.buttons["AboutSettingsLink"], app: app, timeout: 10)
        let aboutScreen = identifiedElement(in: app, "AboutSettingsScreen")
        if aboutScreen.waitForExistence(timeout: 5) == false {
            tapSettingsElement(app.buttons["AboutSettingsLink"], app: app, timeout: 10)
        }
        XCTAssertTrue(aboutScreen.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Synara"].exists)
        XCTAssertTrue(app.staticTexts["Version"].exists)
        XCTAssertTrue(app.staticTexts["Build"].exists)
        XCTAssertTrue(revealForDirectHit(app.buttons["PrivacyPolicySettingsLink"], in: aboutScreen, app: app))
        XCTAssertTrue(revealForDirectHit(app.buttons["SupportSettingsLink"], in: aboutScreen, app: app))

        tapSettingsElement(app.buttons["LicensesSettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.collectionViews["LicensesSettingsScreen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["AGPL-3.0-only"].exists)
    }

    /// After an update (an older version "last seen"), Rooms shows the
    /// "What's New" card once; closing it removes it, and About › What's New
    /// shows the same notes. Other UI tests never see the card.
    func testWhatsNewCardAfterAnUpdateClosesAndStaysInAbout() {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_WHATS_NEW_SEEN_VERSION"] = "0.0.1"
        launch(app)

        let card = identifiedElement(in: app, "WhatsNewCard")
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        XCTAssertTrue(identifiedElement(in: app, "WhatsNewHeadline").exists)
        XCTAssertTrue(identifiedElement(in: app, "WhatsNewItem-0").exists)
        XCTAssertTrue(app.buttons["WhatsNewReleaseNotesLink"].exists)

        tap(app.buttons["WhatsNewDismissButton"])
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: card)
        waitForExpectations(timeout: 5)

        tap(app.buttons["SettingsTab"], timeout: 10)
        tapSettingsElement(app.buttons["AboutSettingsLink"], app: app, timeout: 10)
        let aboutScreen = identifiedElement(in: app, "AboutSettingsScreen")
        if aboutScreen.waitForExistence(timeout: 5) == false {
            tapSettingsElement(app.buttons["AboutSettingsLink"], app: app, timeout: 10)
        }
        XCTAssertTrue(aboutScreen.waitForExistence(timeout: 10))
        let whatsNewRow = app.buttons["AboutWhatsNewLink"]
        XCTAssertTrue(revealForDirectHit(whatsNewRow, in: aboutScreen, app: app))
        whatsNewRow.tap()
        XCTAssertTrue(identifiedElement(in: app, "WhatsNewSettingsScreen").waitForExistence(timeout: 10))
        XCTAssertTrue(identifiedElement(in: app, "WhatsNewItem-0").exists)
        XCTAssertTrue(app.buttons["WhatsNewSettingsReleaseNotesLink"].exists)
    }

    func testSettingsNavigationDestinationsOpenAndReturn() {
        let app = launchSignedInSettingsApp()

        tapSettingsElement(app.buttons["AboutSettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(identifiedElement(in: app, "AboutSettingsScreen").waitForExistence(timeout: 10))
        tapSettingsElement(app.buttons["PrivacyPolicySettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.collectionViews["PrivacyPolicySettingsScreen"].waitForExistence(timeout: 5))
        XCTAssertTrue(identifiedElement(in: app, "PrivacyPolicyExternalLink").exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        tapSettingsElement(app.buttons["SupportSettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.collectionViews["SupportSettingsScreen"].waitForExistence(timeout: 5))
        XCTAssertTrue(identifiedElement(in: app, "SupportExternalLink").exists)
        XCTAssertEqual(identifiedElement(in: app, "SupportExternalLink").label, "support@whylandcreative.com")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(identifiedElement(in: app, "AboutSettingsScreen").waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        XCTAssertTrue(app.collectionViews["SettingsScreen"].waitForExistence(timeout: 5))
    }

    func testAcceptInviteTransitionsRowToJoinedRoom() {
        let app = launchInviteApp()

        XCTAssertTrue(app.buttons["AcceptInvite-!alerts:matrix.org"].waitForExistence(timeout: 5))
        tap(app.buttons["AcceptInvite-!alerts:matrix.org"])

        XCTAssertTrue(app.buttons["RoomRow-!alerts:matrix.org"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["AcceptInvite-!alerts:matrix.org"].exists)
    }

    func testRejectInviteRemovesInviteRow() {
        let app = launchInviteApp()

        XCTAssertTrue(app.buttons["RejectInvite-!alerts:matrix.org"].waitForExistence(timeout: 5))
        tap(app.buttons["RejectInvite-!alerts:matrix.org"])

        // Sentence-case empty state since review 2 (2.8.0).
        XCTAssertTrue(app.staticTexts["No rooms yet"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["RejectInvite-!alerts:matrix.org"].exists)
    }

    func testLaterListRendersStatesAndUnavailableDestinations() {
        let app = launchLaterApp()

        XCTAssertTrue(app.collectionViews["LaterList"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["LaterRow-$text_!project_matrix.org"].exists)
        XCTAssertTrue(app.buttons["LaterRow-$done"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["LaterRow-reminder-missing-destination"].exists)
        XCTAssertTrue(app.staticTexts["Completed"].exists)
        XCTAssertTrue(app.staticTexts["Destination unavailable"].exists)
    }

    func testLaterItemNavigatesToRoomAnchor() {
        let app = launchLaterApp()

        let row = app.buttons["LaterRow-$text_!project_matrix.org"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        tap(row)

        XCTAssertTrue(app.buttons["TimelineSearchButton"].waitForExistence(timeout: 10))
    }

    func testAccessibilityLaterFinalRowCanScrollAboveAndReceiveTap() {
        let app = launchLaterApp(contentSizeCategory: "UICTContentSizeCategoryAccessibilityXL")
        let row = app.buttons["LaterRow-$done"]
        XCTAssertTrue(revealForDirectHit(row, in: app.collectionViews["LaterList"], app: app))
        assertAboveFloatingTabBar(row, app: app)
        row.tap()
        XCTAssertTrue(app.buttons["TimelineSearchButton"].waitForExistence(timeout: 8))
    }

    func testAccessibilityRoomsFinalRowCanScrollAboveAndReceiveTap() {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        launch(app, contentSizeCategory: "UICTContentSizeCategoryAccessibilityXL")

        let row = app.buttons["RoomRow-!mina:matrix.org"]
        XCTAssertTrue(revealForDirectHit(row, in: app.collectionViews["RoomList"], app: app))
        assertAboveFloatingTabBar(row, app: app)
        row.tap()
        XCTAssertTrue(timelineViewport(in: app).waitForExistence(timeout: 8))
    }

    func testLinkPreviewCardShowsForTheFirstLinkOnly() {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_ID"] = "!project:matrix.org"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_TITLE"] = "Product"
        app.launchEnvironment["SYNARA_UI_TEST_LINK_PREVIEW"] = "1"
        launch(app)

        let card = app.buttons["LinkPreviewCard"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(card.label.contains("Synara 2.7: calmer look"), card.label)
        XCTAssertTrue(card.label.contains("Example"), card.label)
        // The second message's preview is for its second link, so it gets none.
        XCTAssertEqual(app.buttons.matching(identifier: "LinkPreviewCard").count, 1)
    }

    func testAgentCardApproveActionShowsSubmittedState() {
        let app = launchAgentCardRoomApp()

        XCTAssertTrue(app.staticTexts["Deploy to Production"].waitForExistence(timeout: 5))
        tap(app.buttons["AgentCardAction-approve-deploy"])

        // A sent decision shows on the card, not in an alert.
        XCTAssertFalse(app.alerts["Agent Action"].waitForExistence(timeout: 2))
    }

    func testAgentCardApprovalFailureIsVisibleAndRetryable() {
        let app = launchAgentCardRoomApp(approvalError: "failed")

        XCTAssertTrue(app.staticTexts["Deploy to Production"].waitForExistence(timeout: 5))
        tap(app.buttons["AgentCardAction-reject-deploy"])

        let alert = app.alerts["Agent Action"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts["Agent action could not be submitted. Try again."].exists)
    }

    func testAgentApprovalPromptShowsCoreDecisionActions() {
        let app = launchAgentApprovalPromptRoomApp()

        XCTAssertTrue(app.staticTexts["Approval Required: Dangerous Command"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["AgentApprovalPromptReaction-approveOnce-$agent-approval-prompt"].exists)
        XCTAssertTrue(app.buttons["AgentApprovalPromptReaction-approveAlways-$agent-approval-prompt"].exists)
        XCTAssertTrue(app.buttons["AgentApprovalPromptReaction-deny-$agent-approval-prompt"].exists)

        tap(app.buttons["AgentApprovalPromptReaction-approveOnce-$agent-approval-prompt"])

        // A sent decision shows on the card, not in an alert.
        XCTAssertFalse(app.alerts["Agent Action"].waitForExistence(timeout: 2))
    }

    func testLongComposerTextStaysInsideTheComposer() {
        let app = launchAgentQuestionRoomApp()
        let field = composerField(in: app)
        tap(field)
        field.typeText(String(repeating: "A long draft that wraps over many lines in the composer. ", count: 12))

        let surface = identifiedElement(in: app, "ComposerInputSurface")
        XCTAssertTrue(surface.waitForExistence(timeout: 5))
        let fieldFrame = field.frame
        let surfaceFrame = surface.frame
        print("COMPOSER_FRAMES field=\(fieldFrame) surface=\(surfaceFrame)")
        // The text field grows to its cap and then scrolls; it never draws
        // past the rounded input surface (it overflowed both edges before).
        XCTAssertGreaterThanOrEqual(fieldFrame.minY, surfaceFrame.minY - 0.5)
        XCTAssertLessThanOrEqual(fieldFrame.maxY, surfaceFrame.maxY + 0.5)
    }

    func testTappingAMentionOpensTheProfileInTheApp() {
        let app = launchAgentQuestionRoomApp()

        let timeline = app.descendants(matching: .any)["TimelineList"]
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        let message = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "the cover is ready")).firstMatch
        for _ in 0 ..< 4 where message.exists == false {
            timeline.swipeDown()
        }
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        let mention = app.links["https://matrix.to/#/@ada:matrix.example.com"]
        XCTAssertTrue(mention.waitForExistence(timeout: 5))
        mention.tap()

        // Ada is not in the fixture room: Synara shows its profile note
        // instead of handing matrix.to to Safari.
        XCTAssertTrue(app.staticTexts["Not a member of this room."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["@ada:matrix.example.com"].exists)
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testSlashCommandSuggestionRunsThroughCore() {
        let app = launchRoomApp(environment: ["SYNARA_UI_TEST_COMPOSER_COMMANDS": "1"])
        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText("/to")

        let suggestion = app.buttons["CommandSuggestion-topic"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["CommandSuggestion-ban"].exists, "only commands matching the prefix")
        tap(suggestion)

        // The pick leaves "/topic " (a space ends the suggestions).
        composer.typeText("Launch day")
        XCTAssertFalse(suggestion.exists)
        tap(app.buttons["ComposerSendButton"])

        // Core's confirmation shows above the composer; nothing is sent as text.
        let notice = identifiedElement(in: app, "ComposerCommandNotice")
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertTrue(notice.label.contains("Topic changed."), notice.label)
        XCTAssertFalse(app.staticTexts["/topic Launch day"].exists)
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testDestructiveSlashCommandAsksBeforeItRuns() {
        let app = launchRoomApp(environment: ["SYNARA_UI_TEST_COMPOSER_COMMANDS": "1"])
        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText("/ban spammer")
        tap(app.buttons["ComposerSendButton"])

        let alert = app.alerts["Ban spammer?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Ban"].tap()

        let notice = identifiedElement(in: app, "ComposerCommandNotice")
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertTrue(notice.label.contains("Banned spammer."), notice.label)
    }

    func testUnknownSlashCommandShowsCoresErrorAndKeepsTheText() {
        let app = launchRoomApp(environment: ["SYNARA_UI_TEST_COMPOSER_COMMANDS": "1"])
        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText("/nope")
        tap(app.buttons["ComposerSendButton"])

        let error = identifiedElement(in: app, "ComposerCommandError")
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(error.label.contains("Synara does not know the command /nope."), error.label)
        XCTAssertTrue(app.buttons["ComposerSendButton"].exists, "the command stays in the composer")
    }

    func testAgentQuestionChoiceAnswersWithoutAnAlert() {
        let app = launchAgentQuestionRoomApp()

        XCTAssertTrue(app.staticTexts["Which colour should the cover use?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["AgentQuestionChoice-1-$agent-question-multi"].exists)
        tap(app.buttons["AgentQuestionChoice-2-$agent-question-single"])

        XCTAssertTrue(app.otherElements["AgentQuestionSettled-$agent-question-single"].waitForExistence(timeout: 5)
            || app.staticTexts["AgentQuestionSettled-$agent-question-single"].waitForExistence(timeout: 1))
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 1))
    }

    func testAgentApprovalPromptRequiresConfirmationBeforeApproveAlways() {
        let app = launchAgentApprovalPromptRoomApp()

        XCTAssertTrue(app.staticTexts["Approval Required: Dangerous Command"].waitForExistence(timeout: 5))
        tap(app.buttons["AgentApprovalPromptReaction-approveAlways-$agent-approval-prompt"])

        let confirmation = app.buttons["AgentApprovalPromptConfirmApproveAlways-$agent-approval-prompt"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertFalse(
            app.alerts["Agent Action"].waitForExistence(timeout: 0.5),
            "Approve always must not submit before confirmation."
        )
        tap(confirmation)

        // A sent decision shows on the card, not in an alert.
        XCTAssertFalse(app.alerts["Agent Action"].waitForExistence(timeout: 2))
    }

    func testAgentApprovalPromptCancelApproveAlwaysDoesNotSubmit() {
        let app = launchAgentApprovalPromptRoomApp()

        XCTAssertTrue(app.staticTexts["Approval Required: Dangerous Command"].waitForExistence(timeout: 5))
        tap(app.buttons["AgentApprovalPromptReaction-approveAlways-$agent-approval-prompt"])

        let confirmation = app.buttons["AgentApprovalPromptConfirmApproveAlways-$agent-approval-prompt"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertFalse(
            app.alerts["Agent Action"].waitForExistence(timeout: 0.5),
            "Approve always must not submit before confirmation."
        )
        tap(app.buttons["Cancel"])

        expectation(
            for: NSPredicate(format: "exists == false"),
            evaluatedWith: confirmation
        )
        waitForExpectations(timeout: 5)
        XCTAssertFalse(
            app.alerts["Agent Action"].waitForExistence(timeout: 0.5),
            "Cancelling approve always must not submit a decision."
        )
    }

    func testAgentApprovalPromptDenialUsesCoreDecisionPath() {
        let app = launchAgentApprovalPromptRoomApp()

        XCTAssertTrue(app.staticTexts["Approval Required: Dangerous Command"].waitForExistence(timeout: 5))
        tap(app.buttons["AgentApprovalPromptReaction-deny-$agent-approval-prompt"])

        // A sent decision shows on the card, not in an alert.
        XCTAssertFalse(app.alerts["Agent Action"].waitForExistence(timeout: 2))
    }

    func testAgentApprovalPromptSurfacesAlreadyDecidedReadback() {
        let app = launchAgentApprovalPromptRoomApp(decisionOutcome: "already-decided")

        XCTAssertTrue(app.staticTexts["Approval Required: Dangerous Command"].waitForExistence(timeout: 5))
        tap(app.buttons["AgentApprovalPromptReaction-approveOnce-$agent-approval-prompt"])

        let alert = app.alerts["Agent Action"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(
            alert.staticTexts["This approval was already decided on this account."].waitForExistence(timeout: 5)
        )
    }

    func testAgentApprovalPromptFailureIsVisibleAndRetryable() {
        let app = launchAgentApprovalPromptRoomApp(approvalError: "failed")

        XCTAssertTrue(app.staticTexts["Approval Required: Dangerous Command"].waitForExistence(timeout: 5))
        tap(app.buttons["AgentApprovalPromptReaction-approveOnce-$agent-approval-prompt"])

        let alert = app.alerts["Agent Action"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(
            alert.staticTexts["Agent action could not be submitted. Try again."].waitForExistence(timeout: 5)
        )
        tap(alert.buttons["OK"])
        expectation(
            for: NSPredicate(format: "exists == false"),
            evaluatedWith: alert
        )
        waitForExpectations(timeout: 5)

        tap(app.buttons["AgentApprovalPromptReaction-approveOnce-$agent-approval-prompt"])
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(
            alert.staticTexts["Agent action could not be submitted. Try again."].waitForExistence(timeout: 5)
        )
    }

    func testLiveStaleCacheSmokeWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_LIVE_STALE_CACHE_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_LIVE_STALE_CACHE_SMOKE=1 for stale-cache live simulator smoke.")
        }

        guard let homeserver = liveEnvironmentValue("SYNARA_LIVE_HOMESERVER", in: environment),
              let username = liveEnvironmentValue("SYNARA_LIVE_USERNAME", in: environment),
              let password = liveEnvironmentValue("SYNARA_LIVE_PASSWORD", in: environment)
        else {
            throw XCTSkip("Stale-cache live smoke needs homeserver, username, and password environment variables.")
        }

        let roomID: String
        if let configuredRoomID = liveEnvironmentValue("SYNARA_LIVE_ROOM_ID", in: environment) {
            roomID = configuredRoomID
        } else {
            let liveClient = try MatrixLiveTestClient.login(
                homeserver: homeserver,
                username: username,
                password: password
            )
            let alias = liveEnvironmentValue("SYNARA_LIVE_ROOM_ALIAS", in: environment) ?? "#test-e2e-room:matrix.example.com"
            roomID = try liveClient.resolveRoomAlias(alias)
        }

        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_RESET_SESSION_ON_LAUNCH"] = "1"
        app.launchEnvironment["SYNARA_AUTO_OPEN_ROOM_ID"] = roomID
        launch(app)

        if app.textFields["HomeserverAddressField"].waitForExistence(timeout: 5) {
            loginLive(app: app, homeserver: homeserver, username: username, password: password)
            dismissPasswordSavePromptIfPresent(app: app)
        }

        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 60))

        let liveClient = try MatrixLiveTestClient.login(
            homeserver: homeserver,
            username: username,
            password: password
        )
        let message = "Synara stale-cache smoke \(Int(Date().timeIntervalSince1970))"
        _ = try liveClient.sendRoomMessage(roomID: roomID, body: message)

        XCTAssertTrue(waitForTimelineElement(app.staticTexts[message], app: app, timeout: 90))
    }

    func testLiveAutomaticReadWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_LIVE_READ_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_LIVE_READ_SMOKE=1 for signed live read acknowledgement proof.")
        }
        guard let homeserver = liveEnvironmentValue("SYNARA_LIVE_HOMESERVER", in: environment),
              let username = liveEnvironmentValue("SYNARA_LIVE_USERNAME", in: environment),
              let password = liveEnvironmentValue("SYNARA_LIVE_PASSWORD", in: environment),
              let secondUsername = liveEnvironmentValue("SYNARA_LIVE_SECOND_USERNAME", in: environment),
              let secondPassword = liveEnvironmentValue("SYNARA_LIVE_SECOND_PASSWORD", in: environment)
        else {
            throw XCTSkip("Two dedicated live test accounts are required.")
        }
        let cleanup = LiveReadFixtureCleanup()
        // XCTest still runs registered teardown when fail-fast assertions abort
        // the test body. Register before setup and retain each acquired handle.
        addTeardownBlock {
            cleanup.run { failures in
                XCTFail("Live read cleanup failed: \(failures.map(\.rawValue).joined(separator: ", "))")
            }
        }
        let reader = try MatrixLiveTestClient.login(homeserver: homeserver, username: username, password: password)
        cleanup.readerLogout = { try reader.logout() }
        let writer = try MatrixLiveTestClient.login(homeserver: homeserver, username: secondUsername, password: secondPassword)
        cleanup.writerLogout = { try writer.logout() }
        let roomID = try reader.createPrivateRoom(name: "Synara read proof \(UUID().uuidString.prefix(8))")
        cleanup.readerLeave = { try reader.leaveRoom(roomID: roomID) }
        cleanup.writerLeave = { try writer.leaveRoom(roomID: roomID) }
        try reader.invite(writer, roomID: roomID)
        try writer.joinRoom(roomID: roomID)
        let initialBody = "Read proof initial \(UUID().uuidString.prefix(8))"
        let initialEvent = try writer.sendRoomMessage(roomID: roomID, body: initialBody)
        XCTAssertNotEqual(try reader.fullyReadEventID(roomID: roomID), initialEvent)

        // Helper sessions and room memberships are cleaned below. The app's
        // separately created login remains on the dedicated simulator; this
        // proof does not claim all-device session revocation.
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_RESET_SESSION_ON_LAUNCH"] = "1"
        app.launch()
        loginLive(app: app, homeserver: homeserver, username: username, password: password)
        dismissPasswordSavePromptIfPresent(app: app)
        let roomRow = app.buttons["RoomRow-\(roomID)"]
        XCTAssertTrue(roomRow.waitForExistence(timeout: 60))
        roomRow.tap()
        let initialRow = app.descendants(matching: .any).matching(identifier: "TimelineItem-\(initialEvent)").firstMatch
        XCTAssertTrue(initialRow.waitForExistence(timeout: 30))
        XCTAssertTrue(initialRow.isHittable)
        XCTAssertTrue(reader.waitForFullyRead(roomID: roomID, eventID: initialEvent, timeout: 20),
                      "Opening a short unread room must acknowledge its visible tail through the app.")

        let liveBody = "Read proof live \(UUID().uuidString.prefix(8))"
        let liveEvent = try writer.sendRoomMessage(roomID: roomID, body: liveBody)
        let liveRow = app.descendants(matching: .any).matching(identifier: "TimelineItem-\(liveEvent)").firstMatch
        XCTAssertTrue(liveRow.waitForExistence(timeout: 30))
        XCTAssertTrue(liveRow.isHittable)
        XCTAssertTrue(reader.waitForFullyRead(roomID: roomID, eventID: liveEvent, timeout: 20),
                      "A new visible live event must be acknowledged without another gesture.")

        // Edits/reactions are distinct Matrix receipt targets but retain the
        // same rendered message row. Each must re-arm after the prior ack.
        let editEvent = try writer.editRoomMessage(roomID: roomID, eventID: liveEvent,
                                                  body: "Read proof edited tool status")
        XCTAssertTrue(reader.waitForFullyRead(roomID: roomID, eventID: editEvent, timeout: 20),
                      "Editing an already-read visible message must advance the private frontier without a gesture.")
        XCTAssertTrue(liveRow.isHittable)
        try assertServerReadState(reader, roomID: roomID, eventID: editEvent, phase: "edit")
        let reactionEvent = try writer.reactToRoomMessage(roomID: roomID, eventID: liveEvent)
        XCTAssertTrue(reader.waitForFullyRead(roomID: roomID, eventID: reactionEvent, timeout: 20),
                      "A folded reaction after the edit was read must re-arm the same visible row.")
        XCTAssertTrue(liveRow.isHittable)
        try assertServerReadState(reader, roomID: roomID, eventID: reactionEvent, phase: "reaction")

        XCUIDevice.shared.press(.home)
        let backgroundBody = "Read proof background \(UUID().uuidString.prefix(8))"
        let backgroundEvent = try writer.sendRoomMessage(roomID: roomID, body: backgroundBody)
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertEqual(try reader.fullyReadEventID(roomID: roomID), reactionEvent,
                       "An event received while the app is backgrounded must stay unread.")
        app.activate()
        let backgroundRow = app.descendants(matching: .any).matching(identifier: "TimelineItem-\(backgroundEvent)").firstMatch
        XCTAssertTrue(backgroundRow.waitForExistence(timeout: 30))
        XCTAssertTrue(backgroundRow.isHittable)
        XCTAssertTrue(reader.waitForFullyRead(roomID: roomID, eventID: backgroundEvent, timeout: 20),
                      "Returning to the visible live tail must acknowledge the background event.")

        tap(app.buttons["Back"])
        XCTAssertTrue(roomRow.waitForExistence(timeout: 10))
        let cleared = NSPredicate { _, _ in !roomRow.label.localizedCaseInsensitiveContains("unread") }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: cleared, object: nil)], timeout: 15), .completed)
        try assertServerReadState(reader, roomID: roomID, eventID: backgroundEvent, phase: "foreground")

        let offscreenEvent = try writer.sendRoomMessage(roomID: roomID, body: "Read proof offscreen \(UUID().uuidString.prefix(8))")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertEqual(try reader.fullyReadEventID(roomID: roomID), backgroundEvent,
                       "Being active in the room list must not acknowledge an unopened room's new event.")
        roomRow.tap()
        let offscreenRow = app.descendants(matching: .any).matching(identifier: "TimelineItem-\(offscreenEvent)").firstMatch
        XCTAssertTrue(offscreenRow.waitForExistence(timeout: 30))
        XCTAssertTrue(offscreenRow.isHittable)
        XCTAssertTrue(reader.waitForFullyRead(roomID: roomID, eventID: offscreenEvent, timeout: 20))
        try assertServerReadState(reader, roomID: roomID, eventID: offscreenEvent, phase: "reopened")
    }

    func testLiveReadCleanupAttemptsAllOperationsBeforeReportingFailure() {
        enum InjectedFailure: Error { case expected }
        let cleanup = LiveReadFixtureCleanup()
        var calls: [String] = []
        cleanup.writerLeave = {
            calls.append("writer leave")
            throw InjectedFailure.expected
        }
        cleanup.readerLeave = { calls.append("reader leave") }
        cleanup.writerLogout = {
            calls.append("writer logout")
            throw InjectedFailure.expected
        }
        cleanup.readerLogout = { calls.append("reader logout") }
        var reported: [[LiveReadFixtureCleanup.Failure]] = []
        cleanup.run { failures in
            calls.append("report failure")
            reported.append(failures)
        }
        XCTAssertEqual(calls, ["writer leave", "reader leave", "writer logout", "reader logout", "report failure"])
        XCTAssertEqual(reported, [[.writerLeave, .writerLogout]])
    }

    func testLiveReadCleanupRetainsHandlesFromPartialSetup() {
        for writerWasCreated in [false, true] {
            let cleanup = LiveReadFixtureCleanup()
            var calls: [String] = []
            cleanup.readerLogout = { calls.append("reader logout") }
            if writerWasCreated {
                cleanup.writerLogout = { calls.append("writer logout") }
            }
            // Writer login or room creation failed: there is no room handle.
            cleanup.run { _ in XCTFail("Successful partial cleanup must not report failure") }
            XCTAssertEqual(calls, writerWasCreated ? ["writer logout", "reader logout"] : ["reader logout"])
        }
    }

    private func assertServerReadState(
        _ reader: MatrixLiveTestClient,
        roomID: String,
        eventID: String,
        phase: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let state = try reader.readState(roomID: roomID, eventID: eventID)
        let diagnostic = "phase=\(phase), \(state.diagnostic)"
        print("Live read server observation: \(diagnostic)")
        XCTAssertTrue(state.hasExpectedPrivateReceipt, diagnostic, file: file, line: line)
        XCTAssertEqual(state.notificationCount, 0, diagnostic, file: file, line: line)
    }

    func testLiveNotificationTapContextWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_LIVE_NOTIFICATION_TAP_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Requires the authorized simulator push fixture runner.")
        }
        func required(_ key: String) throws -> String {
            try XCTUnwrap(liveEnvironmentValue(key, in: environment), "Missing notification fixture input")
        }
        let homeserver = try required("SYNARA_LIVE_HOMESERVER")
        let username = try required("SYNARA_LIVE_USERNAME")
        let password = try required("SYNARA_LIVE_PASSWORD")
        let roomID = try required("SYNARA_LIVE_NOTIFICATION_ROOM_ID")
        let roomName = try required("SYNARA_LIVE_NOTIFICATION_ROOM_NAME")
        let target = try required("SYNARA_LIVE_NOTIFICATION_EVENT_ID")
        let previous = try required("SYNARA_LIVE_NOTIFICATION_PREVIOUS_EVENT_ID")
        let following = try required("SYNARA_LIVE_NOTIFICATION_FOLLOWING_EVENT_ID")
        let bannerTitle = try required("SYNARA_LIVE_NOTIFICATION_BANNER_TITLE")
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_RESET_SESSION_ON_LAUNCH"] = "1"
        app.launch()
        loginLive(app: app, homeserver: homeserver, username: username, password: password)
        dismissPasswordSavePromptIfPresent(app: app)
        XCTAssertTrue(app.buttons["RoomRow-\(roomID)"].waitForExistence(timeout: 60))
        app.launchEnvironment.removeValue(forKey: "SYNARA_RESET_SESSION_ON_LAUNCH")
        tap(app.buttons["SettingsTab"], timeout: 20)
        tapSettingsElement(app.buttons["NotificationSettingsLink"], app: app, timeout: 10)
        let permission = app.buttons["NotificationPermissionButton"]
        XCTAssertTrue(permission.waitForExistence(timeout: 10))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if permission.label == "Enable notifications" {
            permission.tap()
            let alert = springboard.alerts.firstMatch
            if alert.waitForExistence(timeout: 5) { tap(alert.buttons["Allow"]) }
        }
        // The external runner delivers an actual simulator remote notification
        // after each closed-vocabulary readiness marker. No app route is injected.
        for phase in ["warm", "cold"] {
            if phase == "cold" {
                app.terminate()
                app.launchEnvironment.removeValue(forKey: "SYNARA_RESET_SESSION_ON_LAUNCH")
            }
            XCUIDevice.shared.press(.home)
            print("synara_notification_tap phase=\(phase)-ready")
            let banner = springboard.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", bannerTitle)).firstMatch
            XCTAssertTrue(banner.waitForExistence(timeout: 45), "Expected simulator notification banner")
            // SpringBoard's notification accessibility container can report
            // isHittable=false while the visible banner has a valid frame.
            XCTAssertFalse(banner.frame.isEmpty)
            print("synara_notification_tap banner_frame=\(banner.frame)")
            banner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let roomTitle = app.staticTexts["TimelineRoomTitle"]
            let titleReady = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND label == %@", roomName), object: roomTitle
            )
            XCTAssertEqual(XCTWaiter.wait(for: [titleReady], timeout: 60), .completed,
                           "A notification destination must hydrate the room's real name.")
            let targetRow = app.descendants(matching: .any).matching(identifier: "TimelineItem-\(target)").firstMatch
            XCTAssertTrue(targetRow.waitForExistence(timeout: 30))
            XCTAssertTrue(targetRow.isHittable, "The notified event must remain the focused target.")
            for neighbor in [previous, following] {
                let row = app.descendants(matching: .any).matching(identifier: "TimelineItem-\(neighbor)").firstMatch
                XCTAssertTrue(row.waitForExistence(timeout: 15), "Notification must open surrounding room history.")
            }
            XCTAssertTrue(app.buttons["RoomDetailsButton"].exists)
            print("synara_notification_tap phase=\(phase)-confirmed")
        }
    }

    func testLiveSmokeWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_LIVE_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_LIVE_SMOKE=1 for local live simulator smoke.")
        }

        let roomName = liveEnvironmentValue("SYNARA_LIVE_ROOM_NAME", in: environment) ?? "Alerts"
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_RESET_SESSION_ON_LAUNCH"] = "1"
        if let roomID = liveEnvironmentValue("SYNARA_LIVE_ROOM_ID", in: environment) {
            app.launchEnvironment["SYNARA_AUTO_OPEN_ROOM_ID"] = roomID
        } else {
            app.launchEnvironment["SYNARA_AUTO_OPEN_ROOM_NAME"] = roomName
        }
        launch(app)

        if app.textFields["HomeserverAddressField"].waitForExistence(timeout: 5) {
            guard let homeserver = liveEnvironmentValue("SYNARA_LIVE_HOMESERVER", in: environment),
                  let username = liveEnvironmentValue("SYNARA_LIVE_USERNAME", in: environment),
                  let password = liveEnvironmentValue("SYNARA_LIVE_PASSWORD", in: environment)
            else {
                throw XCTSkip("Live smoke needs an existing session or live credentials in environment variables.")
            }
            loginLive(app: app, homeserver: homeserver, username: username, password: password)
            dismissPasswordSavePromptIfPresent(app: app)
        }

        let composer = composerField(in: app)
        if composer.waitForExistence(timeout: 5) == false {
            XCTAssertTrue(app.tabBars.buttons["Rooms"].waitForExistence(timeout: 60))
        }
        guard composer.waitForExistence(timeout: 30) else {
            XCTFail("Expected encrypted room timeline composer to appear.")
            return
        }

        let message = "Synara live smoke \(Int(Date().timeIntervalSince1970))"
        composer.tap()
        composer.typeText(message)
        tap(app.buttons["ComposerSendButton"], timeout: 10)

        XCTAssertTrue(waitForTimelineElement(app.staticTexts[message], app: app, timeout: 60))
    }

    func testLiveRoomNotesSyncWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_LIVE_ROOM_NOTES_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_LIVE_ROOM_NOTES_SMOKE=1 for the live room-notes sync smoke.")
        }
        guard let homeserver = liveEnvironmentValue("SYNARA_LIVE_HOMESERVER", in: environment),
              let username = liveEnvironmentValue("SYNARA_LIVE_USERNAME", in: environment),
              let password = liveEnvironmentValue("SYNARA_LIVE_PASSWORD", in: environment)
        else {
            throw XCTSkip("Live room-notes sync needs homeserver, username, and password environment variables.")
        }

        let liveClient = try MatrixLiveTestClient.login(
            homeserver: homeserver,
            username: username,
            password: password
        )
        try liveClient.cleanupDisposableRooms(namePrefixes: ["Synara Notes Smoke "])

        let smokeID = Int(Date().timeIntervalSince1970)
        let roomID = try liveClient.createPrivateRoom(name: "Synara Notes Smoke \(smokeID)")
        let externalNoteID = "note:external-\(smokeID)"
        let externalNoteBody = "External client note \(smokeID)"
        let iosNoteBody = "iOS account-data note \(smokeID)"
        let now = Int64(Date().timeIntervalSince1970 * 1_000)

        defer {
            try? liveClient.removeRoomNotesRoom(roomID: roomID)
            try? liveClient.leaveRoom(roomID: roomID)
            try? liveClient.cleanupDisposableRooms(namePrefixes: ["Synara Notes Smoke "])
            try? liveClient.logout()
        }

        try liveClient.replaceRoomNotesRoom(
            roomID: roomID,
            items: [
                externalNoteID: [
                    "id": externalNoteID,
                    "kind": "note",
                    "roomId": roomID,
                    "createdAt": now,
                    "updatedAt": now,
                    "body": externalNoteBody,
                ],
            ]
        )

        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_RESET_SESSION_ON_LAUNCH"] = "1"
        app.launchEnvironment["SYNARA_AUTO_OPEN_ROOM_ID"] = roomID
        launch(app)

        if app.textFields["HomeserverAddressField"].waitForExistence(timeout: 5) {
            loginLive(app: app, homeserver: homeserver, username: username, password: password)
            dismissPasswordSavePromptIfPresent(app: app)
        }

        XCTAssertTrue(composerField(in: app).waitForExistence(timeout: 90))
        tap(app.buttons["RoomDetailsButton"], timeout: 15)
        XCTAssertTrue(app.collectionViews["RoomDetailsScreen"].waitForExistence(timeout: 30))
        XCTAssertTrue(revealRoomDetailsElement(app.buttons["RoomPersonalNotesLink"], app: app, timeout: 15))
        tap(app.buttons["RoomPersonalNotesLink"], timeout: 10)

        XCTAssertTrue(app.collectionViews["RoomNotesScreen"].waitForExistence(timeout: 30))
        XCTAssertTrue(
            app.staticTexts[externalNoteBody].waitForExistence(timeout: 30),
            "A note written by another Matrix client must be visible in iOS."
        )

        let editor = app.textViews["RoomNotesBodyEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        editor.typeText(iosNoteBody)
        if app.toolbars.buttons["Done"].waitForExistence(timeout: 5) {
            tap(app.toolbars.buttons["Done"])
        }
        tap(app.buttons["RoomNotesAddButton"], timeout: 10)
        XCTAssertTrue(app.staticTexts[iosNoteBody].waitForExistence(timeout: 30))
        XCTAssertTrue(
            liveClient.waitForRoomNote(roomID: roomID, body: iosNoteBody, timeout: 30),
            "The iOS write must be readable from Matrix global account data."
        )
    }

    func testLiveRichFormattingSmokeWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_LIVE_RICH_TEXT_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_LIVE_RICH_TEXT_SMOKE=1 for live rich-text simulator smoke.")
        }
        guard let homeserver = liveEnvironmentValue("SYNARA_LIVE_HOMESERVER", in: environment),
              let username = liveEnvironmentValue("SYNARA_LIVE_USERNAME", in: environment),
              let password = liveEnvironmentValue("SYNARA_LIVE_PASSWORD", in: environment)
        else {
            throw XCTSkip("Live rich-text smoke needs homeserver, username, and password environment variables.")
        }

        let liveClient = try MatrixLiveTestClient.login(
            homeserver: homeserver,
            username: username,
            password: password
        )
        try liveClient.cleanupDisposableRooms(namePrefixes: ["Synara Rich Text Smoke "])
        let timestamp = Int(Date().timeIntervalSince1970)
        let roomID = try liveClient.createPrivateRoom(name: "Synara Rich Text Smoke \(timestamp)")
        defer {
            try? liveClient.leaveRoom(roomID: roomID)
            try? liveClient.cleanupDisposableRooms(namePrefixes: ["Synara Rich Text Smoke "])
        }

        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_RESET_SESSION_ON_LAUNCH"] = "1"
        app.launchEnvironment["SYNARA_AUTO_OPEN_ROOM_ID"] = roomID
        launch(app)

        if app.textFields["HomeserverAddressField"].waitForExistence(timeout: 5) {
            loginLive(app: app, homeserver: homeserver, username: username, password: password)
            dismissPasswordSavePromptIfPresent(app: app)
        }

        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 90))
        composer.tap()
        let prefix = "Synara rich smoke \(timestamp) "
        composer.typeText(prefix)
        tap(app.buttons["ComposerFormattingToggle"], timeout: 10)
        XCTAssertTrue(app.buttons["ComposerFormat-bold"].waitForExistence(timeout: 5))
        tap(app.buttons["ComposerFormat-bold"])
        tap(app.buttons["ComposerSendButton"], timeout: 10)

        let body = "\(prefix)**bold text**"
        guard let content = liveClient.waitForMessageContent(roomID: roomID, body: body, timeout: 60) else {
            XCTFail("Formatted message did not reach the homeserver.")
            return
        }
        XCTAssertEqual(content["format"] as? String, "org.matrix.custom.html")
        XCTAssertTrue((content["formatted_body"] as? String)?.contains("<strong>bold text</strong>") == true)
        XCTAssertTrue(waitForTimelineElement(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "bold text")).firstMatch, app: app, timeout: 30))
        XCTAssertFalse(app.staticTexts[body].exists)
    }

    func testLiveAgentApprovalSmokeWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_LIVE_AGENT_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_LIVE_AGENT_SMOKE=1 for local live agent approval smoke.")
        }

        guard let homeserver = liveEnvironmentValue("SYNARA_LIVE_HOMESERVER", in: environment),
              let username = liveEnvironmentValue("SYNARA_LIVE_USERNAME", in: environment),
              let password = liveEnvironmentValue("SYNARA_LIVE_PASSWORD", in: environment)
        else {
            throw XCTSkip("Live agent smoke needs homeserver, username, and password environment variables.")
        }

        let liveClient = try MatrixLiveTestClient.login(
            homeserver: homeserver,
            username: username,
            password: password
        )
        let roomID = try liveAgentRoomID(environment: environment, client: liveClient)
        let smokeID = Int(Date().timeIntervalSince1970)
        let title = "Synara approval smoke \(smokeID)"
        let seededEventID = try liveClient.seedAgentApprovalCard(
            roomID: roomID,
            title: title,
            actionID: "live-approve-\(smokeID)"
        )

        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_RESET_SESSION_ON_LAUNCH"] = "1"
        app.launchEnvironment["SYNARA_AUTO_OPEN_ROOM_ID"] = roomID
        launch(app)

        if app.textFields["HomeserverAddressField"].waitForExistence(timeout: 5) {
            loginLive(app: app, homeserver: homeserver, username: username, password: password)
            dismissPasswordSavePromptIfPresent(app: app)
        }

        XCTAssertTrue(waitForTimelineElement(app.staticTexts[title], app: app, timeout: 60))
        XCTAssertTrue(waitForTimelineElement(app.buttons["AgentCardAction-live-approve-\(smokeID)"], app: app, timeout: 10))
        tap(app.buttons["AgentCardAction-live-approve-\(smokeID)"], timeout: 1)

        XCTAssertFalse(app.alerts["Agent Action"].waitForExistence(timeout: 2))

        XCTAssertTrue(
            liveClient.waitForApprovalEvent(
                roomID: roomID,
                sourceEventID: seededEventID,
                actionID: "live-approve-\(smokeID)",
                decision: "approve",
                timeout: 20
            )
        )
    }

    func testLiveEncryptedRoomSmokeWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_LIVE_E2EE_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_LIVE_E2EE_SMOKE=1 for local encrypted-room simulator smoke.")
        }

        guard let homeserver = liveEnvironmentValue("SYNARA_LIVE_HOMESERVER", in: environment),
              let username = liveEnvironmentValue("SYNARA_LIVE_USERNAME", in: environment),
              let password = liveEnvironmentValue("SYNARA_LIVE_PASSWORD", in: environment)
        else {
            throw XCTSkip("Live encrypted smoke needs homeserver, username, and password environment variables.")
        }

        let roomID = try liveEncryptedRoomID(environment: environment, homeserver: homeserver, username: username, password: password)
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_RESET_SESSION_ON_LAUNCH"] = "1"
        app.launchEnvironment["SYNARA_AUTO_OPEN_ROOM_ID"] = roomID
        launch(app)

        if app.textFields["HomeserverAddressField"].waitForExistence(timeout: 5) {
            loginLive(app: app, homeserver: homeserver, username: username, password: password)
            dismissPasswordSavePromptIfPresent(app: app)
        }

        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 60))
        XCTAssertTrue(
            waitForAnyStaticText(
                ["Encrypted", "Recovery Needed", "No Key Backup", "Unverified", "Encryption Unknown"],
                app: app,
                timeout: 30
            )
        )

        let message = "Synara encrypted smoke \(Int(Date().timeIntervalSince1970))"
        composer.tap()
        composer.typeText(message)
        tap(app.buttons["ComposerSendButton"], timeout: 10)

        XCTAssertTrue(waitForTimelineElement(app.staticTexts[message], app: app, timeout: 90))
        XCTAssertFalse(
            app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "m.room.encrypted")
            ).firstMatch.exists
        )
        XCTAssertFalse(
            app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "\"ciphertext\"")
            ).firstMatch.exists
        )

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "SYNARA_RESET_SESSION_ON_LAUNCH")
        app.launchEnvironment["SYNARA_AUTO_OPEN_ROOM_ID"] = roomID
        launch(app)

        XCTAssertTrue(composerField(in: app).waitForExistence(timeout: 60))
        XCTAssertTrue(waitForTimelineElement(app.staticTexts[message], app: app, timeout: 90))
        XCTAssertTrue(
            waitForAnyStaticText(
                ["Encrypted", "Recovery Needed", "No Key Backup", "Unverified", "Encryption Unknown"],
                app: app,
                timeout: 30
            )
        )
    }

    func testLiveRoomManagementSmokeWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_LIVE_ROOM_MANAGEMENT_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_LIVE_ROOM_MANAGEMENT_SMOKE=1 for local room-management simulator smoke.")
        }

        guard let homeserver = liveEnvironmentValue("SYNARA_LIVE_HOMESERVER", in: environment),
              let username = liveEnvironmentValue("SYNARA_LIVE_USERNAME", in: environment),
              let password = liveEnvironmentValue("SYNARA_LIVE_PASSWORD", in: environment)
        else {
            throw XCTSkip("Live room-management smoke needs homeserver, username, and password environment variables.")
        }

        let inviteUserID = liveEnvironmentValue("SYNARA_LIVE_INVITE_USER_ID", in: environment)
        let roomName = "Synara UI Room \(Int(Date().timeIntervalSince1970))"
        let liveClient = try MatrixLiveTestClient.login(
            homeserver: homeserver,
            username: username,
            password: password
        )
        try liveClient.cleanupDisposableRooms(namePrefixes: ["Synara UI Room "])
        defer {
            try? liveClient.cleanupDisposableRooms(namePrefixes: ["Synara UI Room "])
        }

        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_RESET_SESSION_ON_LAUNCH"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SELECTED_TAB"] = "settings"
        launch(app)

        if app.textFields["HomeserverAddressField"].waitForExistence(timeout: 5) {
            loginLive(app: app, homeserver: homeserver, username: username, password: password)
            dismissPasswordSavePromptIfPresent(app: app)
        }

        XCTAssertTrue(app.collectionViews["RoomList"].waitForExistence(timeout: 60))
        XCTAssertTrue(openRoomManagementSheet(app: app, timeout: 20))
        app.textFields["CreateRoomNameField"].tap()
        app.textFields["CreateRoomNameField"].typeText(roomName)
        app.textFields["CreateRoomTopicField"].tap()
        app.textFields["CreateRoomTopicField"].typeText("Disposable live room-management smoke")
        tap(app.buttons["RoomManagementSubmitButton"], timeout: 10)

        XCTAssertTrue(composerField(in: app).waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["RoomDetailsButton"].waitForExistence(timeout: 10))
        tap(app.buttons["RoomDetailsButton"], timeout: 10)

        XCTAssertTrue(app.collectionViews["RoomDetailsScreen"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Room ID"].exists)
        XCTAssertTrue(app.staticTexts["Encryption"].exists)
        XCTAssertTrue(app.staticTexts["Members"].exists)

        if let inviteUserID, inviteUserID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
            let inviteField = app.textFields["RoomInviteUserField"]
            XCTAssertTrue(revealRoomDetailsElement(inviteField, app: app, timeout: 15))
            inviteField.tap()
            inviteField.typeText(inviteUserID)
            dismissKeyboardIfPresent(app: app)
            XCTAssertTrue(revealRoomDetailsElement(app.buttons["RoomInviteUserButton"], app: app, timeout: 10))
            XCTAssertTrue(waitForEnabled(app.buttons["RoomInviteUserButton"], timeout: 10))
            tap(app.buttons["RoomInviteUserButton"], timeout: 1)
            XCTAssertTrue(revealRoomDetailsElement(app.staticTexts["Invitation sent."], app: app, timeout: 30, direction: .down))
        }

        XCTAssertTrue(revealRoomDetailsElement(app.buttons["LeaveRoomButton"], app: app, timeout: 10))
        tap(app.buttons["LeaveRoomButton"], timeout: 1)
        tap(app.buttons["ConfirmLeaveRoomButton"].firstMatch, timeout: 10)
        XCTAssertTrue(
            waitForAnyElement(
                [
                    app.collectionViews["RoomList"],
                    app.collectionViews["RoomListLoading"],
                    app.staticTexts["No rooms yet"],
                ],
                timeout: 60
            )
        )
        XCTAssertFalse(app.staticTexts[roomName].exists)
    }

    func testLiveVisualMockupScreenshotsWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_LIVE_VISUAL_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_LIVE_VISUAL_SMOKE=1 for local visual smoke screenshots.")
        }

        guard let homeserver = liveEnvironmentValue("SYNARA_LIVE_HOMESERVER", in: environment),
              let username = liveEnvironmentValue("SYNARA_LIVE_USERNAME", in: environment),
              let password = liveEnvironmentValue("SYNARA_LIVE_PASSWORD", in: environment),
              let screenshotDirectory = liveEnvironmentValue("SYNARA_SCREENSHOT_DIR", in: environment)
        else {
            throw XCTSkip("Live visual smoke needs homeserver, username, password, and screenshot directory.")
        }

        let roomID = liveEnvironmentValue("SYNARA_LIVE_ROOM_ID", in: environment)
        let roomName = liveEnvironmentValue("SYNARA_LIVE_ROOM_NAME", in: environment) ?? "Alerts"
        let liveClient = try MatrixLiveTestClient.login(
            homeserver: homeserver,
            username: username,
            password: password
        )
        try liveClient.cleanupDisposableRooms(
            namePrefixes: [
                "Synara Rich Text Smoke ",
                "Synara UI Room ",
                "Synara Live Smoke ",
                "Prism integration",
                "Prism dual-user test",
            ]
        )
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_RESET_SESSION_ON_LAUNCH"] = "1"
        launch(app)

        if app.textFields["HomeserverAddressField"].waitForExistence(timeout: 5) {
            loginLive(app: app, homeserver: homeserver, username: username, password: password)
            dismissPasswordSavePromptIfPresent(app: app)
        }

        XCTAssertTrue(app.collectionViews["RoomList"].waitForExistence(timeout: 60))
        if let roomID {
            let preview = "Synara room-list preview smoke \(Int(Date().timeIntervalSince1970))"
            _ = try liveClient.sendRoomMessage(roomID: roomID, body: preview)
            XCTAssertTrue(
                app.staticTexts[preview].waitForExistence(timeout: 60),
                "A newly streamed event must update the visible room preview."
            )
        }
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "01-live-room-list")

        if let roomID {
            tap(app.buttons["RoomRow-\(roomID)"], timeout: 15)
        } else {
            tap(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", roomName)).firstMatch, timeout: 15)
        }

        XCTAssertTrue(composerField(in: app).waitForExistence(timeout: 60))
        XCTAssertTrue(timelineViewport(in: app).waitForExistence(timeout: 60))
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "02-live-room-timeline")

        let composer = composerField(in: app)
        composer.tap()
        composer.typeText("Visual validation draft")
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "03-live-composer-typing")

        tap(app.buttons["AttachmentButton"], timeout: 10)
        XCTAssertTrue(app.otherElements["AttachmentOptionsSheet"].waitForExistence(timeout: 5))
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "04-live-attachment-sheet")
    }

    func testLiveSettingsVisualScreenshotsWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_LIVE_SETTINGS_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_LIVE_SETTINGS_SMOKE=1 for local live Settings screenshots.")
        }
        guard let homeserver = liveEnvironmentValue("SYNARA_LIVE_HOMESERVER", in: environment),
              let username = liveEnvironmentValue("SYNARA_LIVE_USERNAME", in: environment),
              let password = liveEnvironmentValue("SYNARA_LIVE_PASSWORD", in: environment),
              let screenshotDirectory = liveEnvironmentValue("SYNARA_SCREENSHOT_DIR", in: environment)
        else {
            throw XCTSkip("Live Settings smoke needs homeserver, username, password, and screenshot directory.")
        }

        let app = XCUIApplication()
        if liveEnvironmentValue("SYNARA_LIVE_SETTINGS_REUSE_SESSION", in: environment) != "1" {
            app.launchEnvironment["SYNARA_RESET_SESSION_ON_LAUNCH"] = "1"
        }
        launch(app)

        if app.textFields["HomeserverAddressField"].waitForExistence(timeout: 5) {
            loginLive(app: app, homeserver: homeserver, username: username, password: password)
            dismissPasswordSavePromptIfPresent(app: app)
        }

        // A reused signed-in session may reopen the last Settings subpage.
        // Route through the product URL so this visual audit always starts at
        // the top-level Settings screen without mutating the session.
        app.launchEnvironment.removeValue(forKey: "SYNARA_RESET_SESSION_ON_LAUNCH")
        if #available(iOS 16.4, *) {
            app.open(URL(string: "synara://settings")!)
        } else {
            tap(app.buttons["SettingsTab"], timeout: 20)
        }

        XCTAssertTrue(app.collectionViews["SettingsScreen"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["AccountSettingsLink"].waitForExistence(timeout: 10))
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "08-live-settings-top")

        tapSettingsElement(app.buttons["AccountSettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.collectionViews["AccountSettingsScreen"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["User"].exists)
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "09-live-settings-account")
        navigateBack(app: app)

        tapSettingsElement(app.buttons["NotificationSettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.collectionViews["NotificationSettingsScreen"].waitForExistence(timeout: 10))
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "10-live-settings-notifications")
        navigateBack(app: app)

        tapSettingsElement(app.buttons["AppearanceSettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.collectionViews["AppearanceSettingsScreen"].waitForExistence(timeout: 10))
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "11-live-settings-appearance")
        navigateBack(app: app)

        tapSettingsElement(app.buttons["SecuritySettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.collectionViews["SecuritySettingsScreen"].waitForExistence(timeout: 10))
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "12-live-settings-security")
        navigateBack(app: app)

        XCTAssertTrue(revealSettingsElement(app.buttons["AboutSettingsLink"], app: app, timeout: 15))
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "13-live-settings-lower")

        tap(app.buttons["AboutSettingsLink"])
        XCTAssertTrue(identifiedElement(in: app, "AboutSettingsScreen").waitForExistence(timeout: 10))
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "14-live-settings-about")
        navigateBack(app: app)

        XCTAssertTrue(revealSettingsElement(app.buttons["LogoutButton"], app: app, timeout: 15))
        XCTAssertTrue(app.buttons["LogoutButton"].isHittable)
        let settingsTab = app.buttons["SettingsTab"]
        XCTAssertTrue(settingsTab.exists)
        XCTAssertLessThanOrEqual(
            app.buttons["LogoutButton"].frame.maxY + 8,
            settingsTab.frame.minY,
            "The floating tab bar must not obscure the final Settings action."
        )
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "15-live-settings-logout")
    }

    func testLiveNotificationPreviewOptInWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_LIVE_NOTIFICATION_PREVIEW_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_LIVE_NOTIFICATION_PREVIEW_SMOKE=1 for the local notification-preview smoke.")
        }

        let app = XCUIApplication()
        launch(app)
        XCTAssertTrue(app.buttons["SettingsTab"].waitForExistence(timeout: 60))

        if #available(iOS 16.4, *) {
            app.open(URL(string: "synara://settings")!)
        } else {
            tap(app.buttons["SettingsTab"], timeout: 20)
        }

        XCTAssertTrue(app.collectionViews["SettingsScreen"].waitForExistence(timeout: 20))
        tapSettingsElement(app.buttons["NotificationSettingsLink"], app: app, timeout: 10)
        XCTAssertTrue(app.collectionViews["NotificationSettingsScreen"].waitForExistence(timeout: 10))

        let permissionButton = app.buttons["NotificationPermissionButton"]
        XCTAssertTrue(permissionButton.waitForExistence(timeout: 5))
        if permissionButton.label == "Enable notifications" {
            permissionButton.tap()
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let alert = springboard.alerts.firstMatch
            if alert.waitForExistence(timeout: 5) {
                let allow = alert.buttons["Allow"]
                XCTAssertTrue(allow.waitForExistence(timeout: 2))
                allow.tap()
            }
        }

        let toggle = app.switches["LockScreenMessagePreviewsToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        if (toggle.value as? String) != "1" {
            XCTAssertTrue(toggle.isHittable)
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        expectation(
            for: NSPredicate(format: "value == %@", "1"),
            evaluatedWith: toggle
        )
        waitForExpectations(timeout: 5)
    }

    func testLiveDeviceVerificationAcrossSimulatorsWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_LIVE_VERIFICATION_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_LIVE_VERIFICATION_SMOKE=1 for the paired live verification smoke.")
        }
        guard let homeserver = liveEnvironmentValue("SYNARA_LIVE_HOMESERVER", in: environment),
              let username = liveEnvironmentValue("SYNARA_LIVE_USERNAME", in: environment),
              let password = liveEnvironmentValue("SYNARA_LIVE_PASSWORD", in: environment),
              let role = liveEnvironmentValue("SYNARA_LIVE_VERIFICATION_ROLE", in: environment),
              ["initiator", "responder"].contains(role)
        else {
            throw XCTSkip("Paired verification needs credentials and an initiator or responder role.")
        }

        let app = XCUIApplication()
        if liveEnvironmentValue("SYNARA_VERIFICATION_DIAGNOSTICS", in: environment) == "1" {
            app.launchEnvironment["SYNARA_VERIFICATION_DIAGNOSTICS"] = "1"
        }
        if let screenshotDirectory = liveEnvironmentValue("SYNARA_SCREENSHOT_DIR", in: environment),
           let proofID = liveEnvironmentValue("SYNARA_LIVE_VERIFICATION_PROOF_ID", in: environment)
        {
            let directory = URL(fileURLWithPath: screenshotDirectory, isDirectory: true)
            for suffix in ["sas", "sas-captured", "device", "user"] {
                try? FileManager.default.removeItem(
                    at: directory.appendingPathComponent("\(proofID)-\(role)-\(suffix).txt")
                )
            }
        }
        if role == "initiator" {
            // The device under test must start as a genuinely fresh,
            // un-cross-signed session. Never let the authority reuse flag
            // weaken this starting-state requirement.
            app.launchEnvironment["SYNARA_RESET_SESSION_ON_LAUNCH"] = "1"
        } else {
            guard liveEnvironmentValue(
                "SYNARA_LIVE_VERIFICATION_REUSE_SESSION",
                in: environment
            ) == "1" else {
                XCTFail(
                    "The responder must reuse a pre-existing persisted, cross-signed authority session."
                )
                return
            }
        }
        launch(app)
        if app.textFields["HomeserverAddressField"].waitForExistence(timeout: 5) {
            if role == "responder" {
                XCTFail(
                    "The responder authority session was not persisted; signing in now would create an ineligible fresh device."
                )
                return
            }
            loginLive(app: app, homeserver: homeserver, username: username, password: password)
            // Login starts the native crypto restore before the signed-in shell
            // appears. Opening the Settings URL while that work is in flight
            // relaunches the app too early and can return to Choose Server.
            XCTAssertTrue(app.buttons["SettingsTab"].waitForExistence(timeout: 240))
            dismissPasswordSavePromptIfPresent(app: app)
        }

        // Exercise the production URL router to reach Settings. This keeps the
        // paired smoke independent of floating-tab accessibility hit testing.
        // `open` may relaunch the process, so do not carry the one-shot session
        // reset into that second launch.
        app.launchEnvironment.removeValue(forKey: "SYNARA_RESET_SESSION_ON_LAUNCH")
        if #available(iOS 16.4, *) {
            app.open(URL(string: "synara://settings")!)
        } else {
            let settingsTab = app.buttons["SettingsTab"]
            XCTAssertTrue(settingsTab.waitForExistence(timeout: 60))
            tap(settingsTab)
        }
        // Restoring the native crypto store can make the first signed-in task
        // materially slower on a freshly provisioned simulator. The router
        // replays this pending deep link after that production startup work.
        XCTAssertTrue(app.collectionViews["SettingsScreen"].waitForExistence(timeout: 90))

        _ = try coordinateVerificationDevices(
            app: app,
            role: role,
            environment: environment
        )

        navigateBack(app: app)
        tapSettingsElement(identifiedElement(in: app, "SecuritySettingsLink"), app: app, timeout: 20)
        XCTAssertTrue(app.collectionViews["SecuritySettingsScreen"].waitForExistence(timeout: 20))

        let ownVerification = identifiedElement(in: app, "SecurityDeviceVerificationRow")
        XCTAssertTrue(ownVerification.waitForExistence(timeout: 30))
        let requiredStartingState = role == "initiator" ? "Unverified" : "Verified"
        expectation(
            for: exactVerificationStatePredicate(requiredStartingState),
            evaluatedWith: ownVerification
        )
        waitForExpectations(timeout: 60)

        if role == "initiator" {
            // This is the production current-device entry point. It passes a
            // nil target through Swift/UniFFI so OwnUserIdentity selects the
            // already cross-signed authority. Never substitute a session row.
            let verifyButton = app.buttons["RequestDeviceVerificationButton"]
            expectation(
                for: NSPredicate(format: "exists == true AND enabled == true"),
                evaluatedWith: verifyButton
            )
            waitForExpectations(timeout: 180)
            tap(verifyButton, timeout: 1)
            XCTAssertTrue(app.staticTexts["Request sent"].waitForExistence(timeout: 30))
        } else {
            let acceptButton = app.buttons["AcceptDeviceVerificationButton"]
            XCTAssertTrue(acceptButton.waitForExistence(timeout: 300))
            tap(acceptButton, timeout: 1)
        }

        // Keep SAS ownership deterministic across real devices. Only the
        // requester starts comparison from Ready. Rust direction-independently
        // accepts the transitioned SAS handle for both participants, so the
        // recipient must not issue a second begin/start action from Started.
        if role == "initiator" {
            let startButton = app.buttons["StartDeviceVerificationSasButton"]
            XCTAssertTrue(startButton.waitForExistence(timeout: 120))
            tap(startButton, timeout: 1)
        }

        let confirmButton = app.buttons["ConfirmDeviceVerificationButton"]
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 120))
        let signature = try verificationSasSignature(in: app)
        XCTAssertFalse(signature.isEmpty, "The comparison must expose non-empty user-readable values.")
        if let screenshotDirectory = liveEnvironmentValue("SYNARA_SCREENSHOT_DIR", in: environment),
           let proofID = liveEnvironmentValue("SYNARA_LIVE_VERIFICATION_PROOF_ID", in: environment)
        {
            let directory = URL(fileURLWithPath: screenshotDirectory, isDirectory: true)
            let ownSignature = directory.appendingPathComponent("\(proofID)-\(role)-sas.txt")
            let peerRole = role == "initiator" ? "responder" : "initiator"
            let peerSignature = directory.appendingPathComponent("\(proofID)-\(peerRole)-sas.txt")
            try signature.write(to: ownSignature, atomically: true, encoding: .utf8)
            let deadline = Date().addingTimeInterval(30)
            while FileManager.default.fileExists(atPath: peerSignature.path) == false, Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: peerSignature.path))
            XCTAssertEqual(try String(contentsOf: peerSignature, encoding: .utf8), signature)
        }
        // Let the large-detent transition and text rendering settle before the
        // visual proof is captured and the comparison is confirmed.
        // Concurrent simulator runs can leave one scene inactive even though
        // its accessibility tree has advanced. Activate this exact app before
        // capture so the proof records painted SAS values, not stale card
        // backgrounds from the previous state.
        if let screenshotDirectory = liveEnvironmentValue("SYNARA_SCREENSHOT_DIR", in: environment),
           let proofID = liveEnvironmentValue("SYNARA_LIVE_VERIFICATION_PROOF_ID", in: environment)
        {
            let directory = URL(fileURLWithPath: screenshotDirectory, isDirectory: true)
            let initiatorCaptured = directory.appendingPathComponent("\(proofID)-initiator-sas-captured.txt")
            let responderCaptured = directory.appendingPathComponent("\(proofID)-responder-sas-captured.txt")
            if role == "responder" {
                let deadline = Date().addingTimeInterval(15)
                while FileManager.default.fileExists(atPath: initiatorCaptured.path) == false,
                      Date() < deadline
                {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                }
                XCTAssertTrue(
                    FileManager.default.fileExists(atPath: initiatorCaptured.path),
                    "The initiator did not finish its serialized SAS visual capture."
                )
            }
            // Two concurrent simulator runners otherwise race for the active
            // scene and one screenshot can capture unpainted emoji cards even
            // though the accessibility values are complete and identical.
            // A real background/foreground transition forces SwiftUI and the
            // emoji font layers to repaint on the simulator that was not most
            // recently frontmost, while also proving the live SAS survives a
            // normal app lifecycle transition.
            XCUIDevice.shared.press(.home)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            app.activate()
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            try saveScreenshot(
                app: app,
                directory: screenshotDirectory,
                name: "16-live-verification-\(role)-sas"
            )
            if role == "initiator" {
                try "captured".write(to: initiatorCaptured, atomically: true, encoding: .utf8)
                let deadline = Date().addingTimeInterval(15)
                while FileManager.default.fileExists(atPath: responderCaptured.path) == false,
                      Date() < deadline
                {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                }
                XCTAssertTrue(
                    FileManager.default.fileExists(atPath: responderCaptured.path),
                    "The responder did not finish its serialized SAS visual capture."
                )
            } else {
                try "captured".write(to: responderCaptured, atomically: true, encoding: .utf8)
            }
        }
        tap(confirmButton, timeout: 1)
        XCTAssertTrue(app.staticTexts["Device verified"].waitForExistence(timeout: 90))
        if let screenshotDirectory = liveEnvironmentValue("SYNARA_SCREENSHOT_DIR", in: environment) {
            try saveScreenshot(
                app: app,
                directory: screenshotDirectory,
                name: "17-live-verification-\(role)-done"
            )
        }
        try assertOwnDeviceVerifiedAfterRelaunch(
            app: app,
            screenshotDirectory: liveEnvironmentValue("SYNARA_SCREENSHOT_DIR", in: environment),
            role: role
        )
    }

    private func assertOwnDeviceVerifiedAfterRelaunch(
        app: XCUIApplication,
        screenshotDirectory: String?,
        role: String
    ) throws {
        guard let settingsURL = URL(string: "synara://settings") else {
            XCTFail("The Settings deep link must be valid.")
            return
        }
        app.terminate()
        if #available(iOS 16.4, *) {
            app.open(settingsURL)
        } else {
            throw XCTSkip("The durable verification readback needs Settings deep-link support.")
        }
        XCTAssertTrue(app.collectionViews["SettingsScreen"].waitForExistence(timeout: 30))
        tapSettingsElement(identifiedElement(in: app, "SecuritySettingsLink"), app: app, timeout: 20)
        let securityScreen = app.collectionViews["SecuritySettingsScreen"]
        XCTAssertTrue(securityScreen.waitForExistence(timeout: 20))
        let ownVerification = identifiedElement(in: app, "SecurityDeviceVerificationRow")
        XCTAssertTrue(ownVerification.waitForExistence(timeout: 30))
        expectation(
            for: exactVerificationStatePredicate("Verified"),
            evaluatedWith: ownVerification
        )
        waitForExpectations(timeout: 60)
        XCTAssertTrue(
            revealForDirectHit(ownVerification, in: securityScreen, app: app),
            "The durable own-device value must clear the floating tab bar for visual proof."
        )
        assertAboveFloatingTabBar(ownVerification, app: app)
        if let screenshotDirectory {
            app.activate()
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            try saveScreenshot(
                app: app,
                directory: screenshotDirectory,
                name: "18-live-verification-\(role)-durable-own-device"
            )
        }
    }

    private func coordinateVerificationDevices(
        app: XCUIApplication,
        role: String,
        environment: [String: String]
    ) throws -> String {
        tapSettingsElement(identifiedElement(in: app, "AccountSettingsLink"), app: app, timeout: 20)
        XCTAssertTrue(app.collectionViews["AccountSettingsScreen"].waitForExistence(timeout: 20))
        let device = identifiedElement(in: app, "SettingsAccountDevice")
        let user = identifiedElement(in: app, "SettingsAccountUser")
        XCTAssertTrue(user.waitForExistence(timeout: 20))
        XCTAssertTrue(device.waitForExistence(timeout: 20))
        let userPrefix = "User, "
        let prefix = "Device, "
        let userLabel = user.label.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = device.label.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(userLabel.hasPrefix(userPrefix), "The account row must expose its Matrix user ID.")
        XCTAssertTrue(label.hasPrefix(prefix), "The account device row must expose its current device ID.")
        let ownUserID = String(userLabel.dropFirst(userPrefix.count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ownDeviceID = String(label.dropFirst(prefix.count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertFalse(ownUserID.isEmpty)
        XCTAssertFalse(ownDeviceID.isEmpty)

        guard let screenshotDirectory = liveEnvironmentValue("SYNARA_SCREENSHOT_DIR", in: environment),
              let proofID = liveEnvironmentValue("SYNARA_LIVE_VERIFICATION_PROOF_ID", in: environment)
        else {
            throw XCTSkip("Paired verification device coordination needs a proof directory and ID.")
        }
        let directory = URL(fileURLWithPath: screenshotDirectory, isDirectory: true)
        let ownDevice = directory.appendingPathComponent("\(proofID)-\(role)-device.txt")
        let ownUser = directory.appendingPathComponent("\(proofID)-\(role)-user.txt")
        let peerRole = role == "initiator" ? "responder" : "initiator"
        let peerDevice = directory.appendingPathComponent("\(proofID)-\(peerRole)-device.txt")
        let peerUser = directory.appendingPathComponent("\(proofID)-\(peerRole)-user.txt")
        try ownDeviceID.write(to: ownDevice, atomically: true, encoding: .utf8)
        try ownUserID.write(to: ownUser, atomically: true, encoding: .utf8)

        let deadline = Date().addingTimeInterval(120)
        while (
            FileManager.default.fileExists(atPath: peerDevice.path) == false
                || FileManager.default.fileExists(atPath: peerUser.path) == false
        ), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: peerDevice.path)
                && FileManager.default.fileExists(atPath: peerUser.path),
            "The paired simulator did not publish its account identity."
        )
        let peerDeviceID = try String(contentsOf: peerDevice, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let peerUserID = try String(contentsOf: peerUser, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(
            peerUserID == ownUserID,
            "Paired session verification requires two device sessions for the same Matrix user."
        )
        XCTAssertFalse(peerDeviceID.isEmpty)
        XCTAssertNotEqual(
            peerDeviceID,
            ownDeviceID,
            "Paired simulators must use distinct Matrix device sessions."
        )
        return peerDeviceID
    }

    private func verificationSasSignature(in app: XCUIApplication) throws -> String {
        let firstEmoji = identifiedElement(in: app, "VerificationEmoji-0")
        if firstEmoji.waitForExistence(timeout: 5) {
            let values = (0..<7).map { identifiedElement(in: app, "VerificationEmoji-\($0)") }
            for value in values {
                XCTAssertTrue(value.exists)
                XCTAssertFalse(value.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            return values.map(\.label).joined(separator: "|")
        }

        let firstDecimal = identifiedElement(in: app, "VerificationDecimal-0")
        XCTAssertTrue(firstDecimal.waitForExistence(timeout: 5))
        let values = (0..<3).map { identifiedElement(in: app, "VerificationDecimal-\($0)") }
        for value in values {
            XCTAssertTrue(value.exists)
            XCTAssertFalse(value.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        return values.map(\.label).joined(separator: "|")
    }

    func testExactVerificationStatePredicateRejectsSubstringFalsePositive() {
        let predicate = exactVerificationStatePredicate("Verified")

        XCTAssertTrue(predicate.evaluate(with: ["value": "Verified"]))
        XCTAssertFalse(
            predicate.evaluate(with: ["value": "Unverified"]),
            "Unverified must never satisfy the Verified completion predicate."
        )
        XCTAssertFalse(predicate.evaluate(with: ["value": "Device Verification, Verified"]))
    }

    func testMockThreadVisualScreenshotWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_MOCK_THREAD_VISUAL_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_MOCK_THREAD_VISUAL_SMOKE=1 for thread visual smoke screenshots.")
        }
        guard let screenshotDirectory = liveEnvironmentValue("SYNARA_SCREENSHOT_DIR", in: environment) else {
            throw XCTSkip("Thread visual smoke needs screenshot directory.")
        }

        let app = launchRoomApp()
        let threadButton = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "repl")).firstMatch
        XCTAssertTrue(threadButton.waitForExistence(timeout: 5))
        tap(threadButton)
        XCTAssertTrue(app.staticTexts["ThreadTimelineTitle"].waitForExistence(timeout: 5))
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "05-mock-thread")

        let composer = composerField(in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText("Thread validation draft")
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "06-mock-thread-typing")
    }

    func testMockAgentVisualScreenshotWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_MOCK_AGENT_VISUAL_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_MOCK_AGENT_VISUAL_SMOKE=1 for agent visual smoke screenshots.")
        }
        guard let screenshotDirectory = liveEnvironmentValue("SYNARA_SCREENSHOT_DIR", in: environment) else {
            throw XCTSkip("Agent visual smoke needs screenshot directory.")
        }

        let app = launchAgentCardRoomApp()
        XCTAssertTrue(app.staticTexts["Deploy to Production"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["AgentCardAction-approve-deploy"].exists)
        XCTAssertTrue(app.buttons["AgentCardAction-reject-deploy"].exists)
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "07-mock-agent-approval")
    }

    func testMockRoomsVisualScreenshotsWhenConfigured() throws {
        let environment = ProcessInfo.processInfo.environment
        guard liveEnvironmentValue("SYNARA_MOCK_ROOMS_VISUAL_SMOKE", in: environment) == "1" else {
            throw XCTSkip("Set SYNARA_MOCK_ROOMS_VISUAL_SMOKE=1 for room visual smoke screenshots.")
        }
        guard let screenshotDirectory = liveEnvironmentValue("SYNARA_SCREENSHOT_DIR", in: environment) else {
            throw XCTSkip("Room visual smoke needs screenshot directory.")
        }

        let app = launchSignedInRoomsApp()
        XCTAssertTrue(app.collectionViews["RoomList"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["RoomRow-!project:matrix.org"].waitForExistence(timeout: 5))
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "01-mock-room-list")

        tap(app.buttons["RoomRow-!project:matrix.org"], timeout: 5)
        XCTAssertTrue(timelineViewport(in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(composerField(in: app).waitForExistence(timeout: 5))
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "02-mock-room-timeline")

        let composer = composerField(in: app)
        composer.tap()
        composer.typeText("Sounds good. I'll prep some notes before our sync.")
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "03-mock-composer-typing")

        tap(app.buttons["AttachmentButton"], timeout: 5)
        XCTAssertTrue(app.otherElements["AttachmentOptionsSheet"].waitForExistence(timeout: 5))
        try saveScreenshot(app: app, directory: screenshotDirectory, name: "04-mock-attachment-sheet")
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        launch(app)
        return app
    }

    private func launchRoomApp(
        readMarkerEventID: String? = nil,
        largeTimelineCount: Int? = nil,
        roomNotes: Bool = false,
        viewportScenario: String? = nil,
        timestampGestureRegression: Bool = false,
        uploadFails: Bool = false,
        environment: [String: String] = [:]
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_ID"] = "!project:matrix.org"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_TITLE"] = "Project"
        for (key, value) in environment {
            app.launchEnvironment[key] = value
        }
        if uploadFails {
            app.launchEnvironment["SYNARA_UI_TEST_UPLOAD_FAIL"] = "1"
        }
        if let readMarkerEventID {
            app.launchEnvironment["SYNARA_UI_TEST_READ_MARKER_EVENT_ID"] = readMarkerEventID
        }
        if let largeTimelineCount {
            app.launchEnvironment["SYNARA_UI_TEST_LARGE_TIMELINE"] = "1"
            app.launchEnvironment["SYNARA_UI_TEST_LARGE_TIMELINE_COUNT"] = "\(largeTimelineCount)"
        }
        if let viewportScenario {
            app.launchEnvironment["SYNARA_UI_TEST_VIEWPORT_SCENARIO"] = viewportScenario
        }
        if roomNotes {
            app.launchEnvironment["SYNARA_UI_TEST_ROOM_NOTES"] = "1"
        }
        if timestampGestureRegression {
            app.launchEnvironment["SYNARA_UI_TEST_TIMESTAMP_GESTURE"] = "1"
        }
        launch(app)
        return app
    }

    private func launchSignedInRoomsApp(contentSizeCategory: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        launch(app, contentSizeCategory: contentSizeCategory)
        return app
    }

    private func launchRoomFoldersApp(error: String? = nil, readOnly: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_FOLDERS"] = "1"
        if let error {
            app.launchEnvironment["SYNARA_UI_TEST_ROOM_FOLDERS_ERROR"] = error
        }
        if readOnly {
            app.launchEnvironment["SYNARA_UI_TEST_ROOM_FOLDERS_READ_ONLY"] = "1"
        }
        launch(app)
        return app
    }

    private func launchLargeRoomsApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_LARGE_ROOMS"] = "1"
        launch(app)
        return app
    }

    private func launchFilteredRoomsApp(query: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_SEARCH"] = query
        launch(app)
        return app
    }

    private func launchLargeTimelineApp(count: Int = 1000, scenario: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_ID"] = "!large:matrix.org"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_TITLE"] = "Large Timeline"
        app.launchEnvironment["SYNARA_UI_TEST_LARGE_TIMELINE"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_LARGE_TIMELINE_COUNT"] = "\(count)"
        if let scenario {
            app.launchEnvironment["SYNARA_UI_TEST_VIEWPORT_SCENARIO"] = scenario
        }
        launch(app)
        return app
    }

    private func launchSignedInActivityApp(contentSizeCategory: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SELECTED_TAB"] = "activity"
        launch(app, contentSizeCategory: contentSizeCategory)
        return app
    }

    private func launchSignedInSettingsApp(contentSizeCategory: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SELECTED_TAB"] = "settings"
        launch(app, contentSizeCategory: contentSizeCategory)
        return app
    }

    private func launchEncryptedSettingsApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SELECTED_TAB"] = "settings"
        app.launchEnvironment["SYNARA_UI_TEST_ENCRYPTED_TIMELINE"] = "1"
        launch(app)
        return app
    }

    private func launchEncryptedRoomApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_ID"] = "!encrypted:matrix.org"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_TITLE"] = "Secret"
        app.launchEnvironment["SYNARA_UI_TEST_ENCRYPTED_TIMELINE"] = "1"
        launch(app)
        return app
    }

    private func launchInviteApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_INVITE"] = "1"
        launch(app)
        return app
    }

    private func launchRoomManagementSheetApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_MANAGEMENT_SHEET"] = "1"
        launch(app)
        return app
    }

    private func launchLaterApp(contentSizeCategory: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SIGNED_IN"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_SELECTED_TAB"] = "later"
        app.launchEnvironment["SYNARA_UI_TEST_LATER_ITEMS"] = "1"
        launch(app, contentSizeCategory: contentSizeCategory)
        return app
    }

    private func launchAgentCardRoomApp(approvalError: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_ID"] = "!agent:matrix.org"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_TITLE"] = "Agent"
        app.launchEnvironment["SYNARA_UI_TEST_AGENT_CARD"] = "1"
        if let approvalError {
            app.launchEnvironment["SYNARA_UI_TEST_AGENT_APPROVAL_ERROR"] = approvalError
        }
        launch(app)
        return app
    }

    private func launchAgentQuestionRoomApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_ID"] = "!agent:matrix.org"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_TITLE"] = "Agent"
        app.launchEnvironment["SYNARA_UI_TEST_AGENT_QUESTION"] = "1"
        launch(app)
        return app
    }

    private func launchAgentApprovalPromptRoomApp(
        approvalError: String? = nil,
        decisionOutcome: String? = nil
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SYNARA_UI_TESTS"] = "1"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_ID"] = "!agent:matrix.org"
        app.launchEnvironment["SYNARA_UI_TEST_ROOM_TITLE"] = "Agent"
        app.launchEnvironment["SYNARA_UI_TEST_AGENT_APPROVAL_PROMPT"] = "1"
        if let approvalError {
            app.launchEnvironment["SYNARA_UI_TEST_AGENT_APPROVAL_ERROR"] = approvalError
        }
        if let decisionOutcome {
            app.launchEnvironment["SYNARA_UI_TEST_AGENT_APPROVAL_DECISION_OUTCOME"] = decisionOutcome
        }
        launch(app)
        return app
    }

    private func launch(_ app: XCUIApplication, contentSizeCategory: String? = nil) {
        app.launchEnvironment["SYNARA_DISABLE_ANIMATIONS"] = "1"
        let stableArguments = [
            "-ApplePersistenceIgnoreState",
            "YES",
            "-UIPreferredContentSizeCategoryName",
            contentSizeCategory ?? "UICTContentSizeCategoryM",
        ]
        for argument in stableArguments {
            if app.launchArguments.contains(argument) == false {
                app.launchArguments.append(argument)
            }
        }
        app.launch()
    }

    private func login(app: XCUIApplication) {
        let addressField = app.textFields["HomeserverAddressField"]
        XCTAssertTrue(addressField.waitForExistence(timeout: 5))
        addressField.tap()
        addressField.typeText("matrix.org")
        app.buttons["HomeserverContinueButton"].tap()

        waitForLogin(app: app)
        app.textFields["LoginUsernameField"].tap()
        app.textFields["LoginUsernameField"].typeText("alice")
        app.secureTextFields["LoginPasswordField"].tap()
        app.secureTextFields["LoginPasswordField"].typeText("password")
        app.swipeUp()
        tap(app.buttons["LoginSubmitButton"])
    }

    private func loginLive(app: XCUIApplication, homeserver: String, username: String, password: String) {
        let addressField = app.textFields["HomeserverAddressField"]
        XCTAssertTrue(addressField.waitForExistence(timeout: 10))
        addressField.tap()
        addressField.typeText(homeserver)
        app.buttons["HomeserverContinueButton"].tap()

        waitForLogin(app: app)
        app.textFields["LoginUsernameField"].tap()
        app.textFields["LoginUsernameField"].typeText(username)
        app.secureTextFields["LoginPasswordField"].tap()
        app.secureTextFields["LoginPasswordField"].typeText(password)
        app.swipeUp()
        tap(app.buttons["LoginSubmitButton"])
    }

    private func waitForLogin(app: XCUIApplication) {
        XCTAssertTrue(app.textFields["LoginUsernameField"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.secureTextFields["LoginPasswordField"].exists)
        XCTAssertTrue(app.buttons["LoginSubmitButton"].exists)
    }

    private func liveEnvironmentValue(_ key: String, in environment: [String: String]) -> String? {
        environment[key] ?? environment["TEST_RUNNER_\(key)"]
    }

    private func liveAgentRoomID(environment: [String: String], client: MatrixLiveTestClient) throws -> String {
        if let roomID = liveEnvironmentValue("SYNARA_LIVE_AGENT_ROOM_ID", in: environment)
            ?? liveEnvironmentValue("SYNARA_LIVE_ROOM_ID", in: environment)
        {
            return roomID
        }

        let alias = liveEnvironmentValue("SYNARA_LIVE_AGENT_ROOM_ALIAS", in: environment)
            ?? liveEnvironmentValue("SYNARA_LIVE_ROOM_ALIAS", in: environment)
            ?? "#test-e2e-room:matrix.example.com"
        return try client.resolveRoomAlias(alias)
    }

    private func liveEncryptedRoomID(environment: [String: String], homeserver: String, username: String, password: String) throws -> String {
        if let roomID = liveEnvironmentValue("SYNARA_LIVE_E2EE_ROOM_ID", in: environment)
            ?? liveEnvironmentValue("SYNARA_LIVE_ROOM_ID", in: environment)
        {
            return roomID
        }

        let liveClient = try MatrixLiveTestClient.login(
            homeserver: homeserver,
            username: username,
            password: password
        )
        let alias = liveEnvironmentValue("SYNARA_LIVE_E2EE_ROOM_ALIAS", in: environment)
            ?? "#test-e2e-room:matrix.example.com"
        return try liveClient.resolveRoomAlias(alias)
    }

    private func composerField(in app: XCUIApplication) -> XCUIElement {
        identifiedElement(in: app, "ComposerTextField")
    }

    /// A menu item by identifier, or by label where the OS drops menu
    /// items' identifiers (seen on the iOS 27 simulator).
    private func menuButton(in app: XCUIApplication, _ identifier: String, labeled label: String) -> XCUIElement {
        let byIdentifier = app.buttons[identifier]
        if byIdentifier.waitForExistence(timeout: 2) {
            return byIdentifier
        }
        return lastButton(in: app, labeled: label)
    }

    /// A menu item by label, never the list's own header or row with that name.
    private func lastButton(in app: XCUIApplication, labeled label: String) -> XCUIElement {
        let matches = app.buttons.matching(NSPredicate(
            format: "(label == %@ OR label == %@) AND NOT (identifier BEGINSWITH 'RoomList') AND NOT (identifier BEGINSWITH 'RoomRow')",
            label,
            label == "Sort by recent activity" ? "Recent" : label
        ))
        _ = matches.firstMatch.waitForExistence(timeout: 5)
        return matches.element(boundBy: max(0, matches.count - 1))
    }

    private func identifiedElement(in app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: identifier)
            .firstMatch
    }

    private func tap(_ element: XCUIElement, timeout: TimeInterval = 5) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout))
        if element.isHittable {
            element.tap()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    private func revealSettingsElement(_ element: XCUIElement, app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        let settingsList: XCUIElement
        if app.collectionViews["AccountSettingsScreen"].exists {
            settingsList = app.collectionViews["AccountSettingsScreen"]
        } else if app.collectionViews["SessionsSettingsScreen"].exists {
            settingsList = app.collectionViews["SessionsSettingsScreen"]
        } else if app.collectionViews["SettingsScreen"].exists {
            settingsList = app.collectionViews["SettingsScreen"]
        } else {
            settingsList = app.collectionViews.firstMatch
        }

        while Date() < deadline {
            if element.exists && element.isHittable {
                return true
            }
            if settingsList.exists {
                settingsList.swipeUp()
            } else {
                app.swipeUp()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }

        return element.exists && element.isHittable
    }

    /// A newly logged-in peer can become visible after Account Settings took
    /// its first homeserver snapshot. Refresh explicitly, then scan that fresh
    /// snapshot. Repeatedly scrolling one stale list cannot prove discovery.
    private func revealVerificationSession(
        _ element: XCUIElement,
        app: XCUIApplication,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        let refresh = app.buttons["RefreshSessionsButton"]
        let account = app.collectionViews["SessionsSettingsScreen"]

        while Date() < deadline {
            if revealSettingsElement(element, app: app, timeout: 8) {
                return true
            }

            if refresh.waitForExistence(timeout: 2) {
                tap(refresh, timeout: 1)
            } else if account.exists {
                account.swipeDown()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }

        return revealSettingsElement(element, app: app, timeout: 1)
    }

    private func tapSettingsElement(_ element: XCUIElement, app: XCUIApplication, timeout: TimeInterval) {
        XCTAssertTrue(revealSettingsElement(element, app: app, timeout: timeout))
        tap(element, timeout: 1)
    }

    private func revealForDirectHit(
        _ element: XCUIElement,
        in scrollView: XCUIElement,
        app: XCUIApplication,
        maxSwipes: Int = 28
    ) -> Bool {
        guard scrollView.waitForExistence(timeout: 5) else {
            return false
        }
        for _ in 0..<maxSwipes {
            if clearsFloatingTabBar(element, app: app) {
                // The drags below release with momentum. A tap that lands while
                // the list is still decelerating is consumed by the scroll view
                // as "stop scrolling" and never reaches the row, so hand back a
                // target only once its frame has stopped moving.
                waitForFrameToSettle(element)
                return clearsFloatingTabBar(element, app: app)
            }
            let scrollFrame = scrollView.frame
            if element.exists, element.frame.maxY < scrollFrame.minY + 80 {
                let start = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
                let end = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
                start.press(forDuration: 0.05, thenDragTo: end)
            } else {
                // Move one row-sized step. A full swipe can carry a row from
                // beneath the floating bar straight past the navigation bar,
                // making an actually reachable row look permanently blocked.
                let start = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
                let end = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52))
                start.press(forDuration: 0.05, thenDragTo: end)
            }
        }
        return clearsFloatingTabBar(element, app: app)
    }

    private func revealForExistence(
        _ element: XCUIElement,
        in scrollView: XCUIElement,
        maxSwipes: Int = 14
    ) -> Bool {
        guard scrollView.waitForExistence(timeout: 5) else {
            return false
        }
        for _ in 0..<maxSwipes {
            if element.exists {
                return true
            }
            scrollView.swipeUp()
        }
        return element.exists
    }

    private func waitForFrameToSettle(_ element: XCUIElement, timeout: TimeInterval = 3) {
        let deadline = Date().addingTimeInterval(timeout)
        var previous = element.frame
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            let current = element.frame
            if abs(current.minY - previous.minY) < 0.5, abs(current.minX - previous.minX) < 0.5 {
                return
            }
            previous = current
        }
    }

    private func clearsFloatingTabBar(_ element: XCUIElement, app: XCUIApplication) -> Bool {
        guard element.exists, element.isHittable else {
            return false
        }
        let tabBar = app.tabBars.firstMatch
        guard tabBar.exists else {
            return true
        }
        return element.frame.maxY + 8 <= tabBar.frame.minY
    }

    private func assertNominalMinimumHitRegion(
        _ element: XCUIElement,
        identifier: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // XCUI geometry can round an exact 44-point SwiftUI frame to
        // 43.99999999999994. A hundredth-point tolerance distinguishes that
        // representation artifact from a genuinely undersized hit region.
        XCTAssertGreaterThanOrEqual(
            element.frame.width + 0.01,
            44,
            "Narrow hit region for \(identifier)",
            file: file,
            line: line
        )
        XCTAssertGreaterThanOrEqual(
            element.frame.height + 0.01,
            44,
            "Short hit region for \(identifier)",
            file: file,
            line: line
        )
    }

    private func assertAboveFloatingTabBar(
        _ element: XCUIElement,
        app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 2), file: file, line: line)
        XCTAssertTrue(element.isHittable, file: file, line: line)
        XCTAssertLessThanOrEqual(
            element.frame.maxY + 8,
            tabBar.frame.minY,
            "The final action remains beneath the floating tab bar",
            file: file,
            line: line
        )
    }

    private func exactVerificationStatePredicate(_ expected: String) -> NSPredicate {
        NSPredicate(format: "value == %@", expected)
    }

    private func navigateBack(app: XCUIApplication) {
        let backButton = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(app.buttons["AccountSettingsLink"].waitForExistence(timeout: 5))
    }

    private enum ScrollDirection {
        case up
        case down
    }

    private func revealRoomDetailsElement(
        _ element: XCUIElement,
        app: XCUIApplication,
        timeout: TimeInterval,
        direction: ScrollDirection = .up
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        let detailsList = app.collectionViews["RoomDetailsScreen"].exists
            ? app.collectionViews["RoomDetailsScreen"]
            : app.collectionViews.firstMatch

        while Date() < deadline {
            if element.exists && element.isHittable {
                return true
            }
            if detailsList.exists {
                switch direction {
                case .up:
                    detailsList.swipeUp()
                case .down:
                    detailsList.swipeDown()
                }
            } else {
                switch direction {
                case .up:
                    app.swipeUp()
                case .down:
                    app.swipeDown()
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }

        return element.exists && element.isHittable
    }

    private func dismissPasswordSavePromptIfPresent(app: XCUIApplication) {
        let notNow = app.buttons["Not Now"]
        guard notNow.waitForExistence(timeout: 3) else {
            return
        }

        let deadline = Date().addingTimeInterval(10)
        while notNow.exists && Date() < deadline {
            if notNow.isHittable {
                notNow.tap()
            } else {
                notNow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }

        XCTAssertFalse(
            notNow.exists,
            "The iOS password-save prompt must be fully dismissed before app interactions continue."
        )
    }

    private func dismissKeyboardIfPresent(app: XCUIApplication) {
        guard app.keyboards.firstMatch.exists else {
            return
        }
        if app.keyboards.buttons["Done"].exists {
            app.keyboards.buttons["Done"].tap()
        } else if app.keyboards.buttons["Return"].exists {
            app.keyboards.buttons["Return"].tap()
        } else {
            app.swipeDown()
        }
    }

    private func waitForEnabled(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists && element.isEnabled {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return element.exists && element.isEnabled
    }

    private func timelineViewport(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "TimelineList").firstMatch
    }

    private func viewportDiagnostics(_ viewport: XCUIElement) -> [String: String] {
        guard let value = viewport.value as? String else {
            return [:]
        }
        return Dictionary(uniqueKeysWithValues: value.split(separator: ";").compactMap { field in
            let parts = field.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else {
                return nil
            }
            return (parts[0], parts[1])
        })
    }

    private func waitForViewportDiagnostics(
        _ viewport: XCUIElement,
        containing expectedValue: String,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (viewport.value as? String)?.contains(expectedValue) == true {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return (viewport.value as? String)?.contains(expectedValue) == true
    }

    private func openRoomManagementSheet(app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if app.staticTexts["Create Room"].exists {
                return true
            }
            let button = app.buttons["NewRoomButton"]
            if button.waitForExistence(timeout: 2) {
                tap(button, timeout: 1)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return app.staticTexts["Create Room"].exists
    }

    private enum TimelineSwipeDirection {
        case up
        case down
    }

    private func waitForTimelineElement(
        _ element: XCUIElement,
        app: XCUIApplication,
        timeout: TimeInterval,
        preferredSwipe: TimelineSwipeDirection = .up
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        let timeline = timelineViewport(in: app)
        var nextSwipe = preferredSwipe

        while Date() < deadline {
            if element.exists {
                return true
            }
            if timeline.exists {
                switch nextSwipe {
                case .up:
                    timeline.swipeUp()
                    nextSwipe = .down
                case .down:
                    timeline.swipeDown()
                    nextSwipe = .up
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }

        return element.exists
    }

    private func waitForAnyElement(_ elements: [XCUIElement], timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline {
            if elements.contains(where: \.exists) {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }

        return elements.contains(where: \.exists)
    }

    private func waitForAnyStaticText(_ values: [String], app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if values.contains(where: { app.staticTexts[$0].exists }) {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return values.contains(where: { app.staticTexts[$0].exists })
    }

    private func waitForNonEmptyValue(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let value = element.value as? String,
               value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return (element.value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private func saveScreenshot(app: XCUIApplication, directory: String, name: String) throws {
        let directoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try app.screenshot().pngRepresentation.write(to: directoryURL.appendingPathComponent("\(name).png"))
    }
}

/// Test-only cleanup for the live read fixture. No assertion may run until all
/// known operations have been attempted: this suite uses continueAfterFailure=false.
private final class LiveReadFixtureCleanup {
    enum Failure: String {
        case writerLeave = "writer leave"
        case readerLeave = "reader leave"
        case writerLogout = "writer helper logout"
        case readerLogout = "reader helper logout"
    }

    var writerLeave: (() throws -> Void)?
    var readerLeave: (() throws -> Void)?
    var writerLogout: (() throws -> Void)?
    var readerLogout: (() throws -> Void)?

    func run(reportFailure: ([Failure]) -> Void) {
        let operations: [(Failure, (() throws -> Void)?)] = [
            (.writerLeave, writerLeave),
            (.readerLeave, readerLeave),
            (.writerLogout, writerLogout),
            (.readerLogout, readerLogout),
        ]
        var failures: [Failure] = []
        for (failure, operation) in operations {
            guard let operation else { continue }
            do { try operation() }
            catch { failures.append(failure) }
        }
        if failures.isEmpty == false { reportFailure(failures) }
    }
}

private final class MatrixLiveTestClient {
    private let homeserverURL: URL
    private let accessToken: String
    private let userID: String
    private var readObservationBatch: String?
    private var readObservationExpectedEventID: String?

    private init(homeserverURL: URL, accessToken: String, userID: String) {
        self.homeserverURL = homeserverURL
        self.accessToken = accessToken
        self.userID = userID
    }

    static func login(homeserver: String, username: String, password: String) throws -> MatrixLiveTestClient {
        guard let homeserverURL = URL(string: homeserver.hasPrefix("http") ? homeserver : "https://\(homeserver)") else {
            throw LiveMatrixError.invalidHomeserver
        }

        let requestBody: [String: Any] = [
            "type": "m.login.password",
            "identifier": [
                "type": "m.id.user",
                "user": username,
            ],
            "password": password,
            "initial_device_display_name": "Synara iOS UI smoke",
        ]

        var request = URLRequest(url: homeserverURL.appendingMatrixPath(["client", "v3", "login"]))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)

        let data = try perform(request).data
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = object["access_token"] as? String,
              let userID = object["user_id"] as? String
        else {
            throw LiveMatrixError.invalidResponse
        }

        return MatrixLiveTestClient(homeserverURL: homeserverURL, accessToken: token, userID: userID)
    }

    func replaceRoomNotesRoom(roomID: String, items: [String: [String: Any]]) throws {
        var content = try roomNotesContent()
        var rooms = content["rooms"] as? [String: Any] ?? [:]
        rooms[roomID] = ["items": items]
        content["version"] = 1
        content["rooms"] = rooms
        try setRoomNotesContent(content)
    }

    func removeRoomNotesRoom(roomID: String) throws {
        var content = try roomNotesContent()
        var rooms = content["rooms"] as? [String: Any] ?? [:]
        rooms.removeValue(forKey: roomID)
        content["version"] = 1
        content["rooms"] = rooms
        try setRoomNotesContent(content)
    }

    func waitForRoomNote(roomID: String, body: String, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (try? hasRoomNote(roomID: roomID, body: body)) == true {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        return (try? hasRoomNote(roomID: roomID, body: body)) == true
    }

    private func hasRoomNote(roomID: String, body: String) throws -> Bool {
        let content = try roomNotesContent()
        guard let rooms = content["rooms"] as? [String: Any],
              let room = rooms[roomID] as? [String: Any],
              let items = room["items"] as? [String: Any]
        else {
            return false
        }
        return items.values.contains { value in
            (value as? [String: Any])?["body"] as? String == body
        }
    }

    private func roomNotesContent() throws -> [String: Any] {
        do {
            let response = try authenticatedRequest(
                method: "GET",
                path: ["client", "v3", "user", userID, "account_data", "in.synara.room_notes"],
                body: nil
            )
            guard let content = try JSONSerialization.jsonObject(with: response.data) as? [String: Any] else {
                throw LiveMatrixError.invalidResponse
            }
            return content
        } catch LiveMatrixError.httpStatus(404) {
            return ["version": 1, "rooms": [String: Any]()]
        }
    }

    private func setRoomNotesContent(_ content: [String: Any]) throws {
        _ = try authenticatedRequest(
            method: "PUT",
            path: ["client", "v3", "user", userID, "account_data", "in.synara.room_notes"],
            body: content
        )
    }

    func resolveRoomAlias(_ alias: String) throws -> String {
        let response = try authenticatedRequest(
            method: "GET",
            path: ["client", "v3", "directory", "room", alias],
            body: nil
        )
        guard let object = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let roomID = object["room_id"] as? String
        else {
            throw LiveMatrixError.invalidResponse
        }
        return roomID
    }

    func logout() throws {
        _ = try authenticatedRequest(
            method: "POST",
            path: ["client", "v3", "logout"],
            body: [:]
        )
    }

    func sendRoomMessage(roomID: String, body: String) throws -> String {
        let content: [String: Any] = [
            "msgtype": "m.text",
            "body": body,
        ]

        let response = try authenticatedRequest(
            method: "PUT",
            path: ["client", "v3", "rooms", roomID, "send", "m.room.message", UUID().uuidString],
            body: content
        )
        guard let object = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let eventID = object["event_id"] as? String
        else {
            throw LiveMatrixError.invalidResponse
        }
        return eventID
    }

    func editRoomMessage(roomID: String, eventID: String, body: String) throws -> String {
        try sendFixtureEvent(roomID: roomID, type: "m.room.message", content: [
            "msgtype": "m.text", "body": "* \(body)",
            "m.new_content": ["msgtype": "m.text", "body": body],
            "m.relates_to": ["rel_type": "m.replace", "event_id": eventID],
        ])
    }

    func reactToRoomMessage(roomID: String, eventID: String) throws -> String {
        try sendFixtureEvent(roomID: roomID, type: "m.reaction", content: [
            "m.relates_to": ["rel_type": "m.annotation", "event_id": eventID, "key": "👍"],
        ])
    }

    private func sendFixtureEvent(roomID: String, type: String, content: [String: Any]) throws -> String {
        let response = try authenticatedRequest(method: "PUT",
            path: ["client", "v3", "rooms", roomID, "send", type, UUID().uuidString], body: content)
        guard let object = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let eventID = object["event_id"] as? String else { throw LiveMatrixError.invalidResponse }
        return eventID
    }

    func invite(_ member: MatrixLiveTestClient, roomID: String) throws {
        _ = try authenticatedRequest(method: "POST", path: ["client", "v3", "rooms", roomID, "invite"], body: ["user_id": member.userID])
    }

    func joinRoom(roomID: String) throws {
        _ = try authenticatedRequest(method: "POST", path: ["client", "v3", "join", roomID], body: [:])
    }

    func fullyReadEventID(roomID: String) throws -> String? {
        do {
            let response = try authenticatedRequest(method: "GET", path: ["client", "v3", "user", userID, "rooms", roomID, "account_data", "m.fully_read"], body: nil)
            let content = try JSONSerialization.jsonObject(with: response.data) as? [String: Any]
            return content?["event_id"] as? String
        } catch LiveMatrixError.httpStatus(404) {
            return nil
        }
    }

    func waitForFullyRead(roomID: String, eventID: String, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (try? fullyReadEventID(roomID: roomID)) == eventID { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return (try? fullyReadEventID(roomID: roomID)) == eventID
    }

    struct ReadState {
        let roomPresent: Bool
        let notificationCount: Int?
        let hasExpectedPrivateReceipt: Bool
        let ownPrivateReceiptTargets: Int
        let repeatsPreviousBatch: Bool
        let containsPreviousExpectedReceipt: Bool

        // No tokens, room/user/event IDs or message contents in test logs.
        var diagnostic: String {
            "roomPresent=\(roomPresent), notificationCount=\(notificationCount.map(String.init) ?? "missing"), expectedPrivateReceipt=\(hasExpectedPrivateReceipt), ownPrivateReceiptTargets=\(ownPrivateReceiptTargets), repeatsPreviousBatch=\(repeatsPreviousBatch), containsPreviousExpectedReceipt=\(containsPreviousExpectedReceipt)"
        }
    }

    func readState(roomID: String, eventID: String) throws -> ReadState {
        let filter: [String: Any] = [
            "room": ["rooms": [roomID], "timeline": ["limit": 0], "ephemeral": ["types": ["m.receipt"]]],
            "presence": ["types": [String]()],
        ]
        let filterData = try JSONSerialization.data(withJSONObject: filter, options: .sortedKeys)
        var queryItems = [
            URLQueryItem(name: "timeout", value: "0"),
            URLQueryItem(name: "filter", value: String(decoding: filterData, as: UTF8.self)),
        ]
        // Continue this observer's sync stream. Repeating an initial /sync
        // can replay Synapse's cached earlier receipt even after the app's
        // next acknowledgement completed. This is one readback, not a retry.
        if let readObservationBatch {
            queryItems.append(URLQueryItem(name: "since", value: readObservationBatch))
        }
        let response = try authenticatedRequest(
            method: "GET", path: ["client", "v3", "sync"],
            queryItems: queryItems,
            body: nil
        )
        let sync = try JSONSerialization.jsonObject(with: response.data) as? [String: Any]
        let rooms = sync?["rooms"] as? [String: Any]
        let joined = rooms?["join"] as? [String: Any]
        let room = joined?[roomID] as? [String: Any]
        let notifications = room?["unread_notifications"] as? [String: Any]
        let notificationCount = notifications?["notification_count"] as? Int
        let ephemeral = room?["ephemeral"] as? [String: Any]
        let events = ephemeral?["events"] as? [[String: Any]] ?? []
        var ownPrivateReceiptEventIDs = Set<String>()
        for event in events where event["type"] as? String == "m.receipt" {
            guard let content = event["content"] as? [String: Any] else { continue }
            for (receiptEventID, value) in content {
                guard let receipts = value as? [String: Any],
                      let privateReceipt = receipts["m.read.private"] as? [String: Any],
                      privateReceipt[userID] != nil else { continue }
                ownPrivateReceiptEventIDs.insert(receiptEventID)
            }
        }
        guard let nextBatch = sync?["next_batch"] as? String, !nextBatch.isEmpty else {
            throw LiveMatrixError.invalidResponse
        }
        let repeatsPreviousBatch = nextBatch == readObservationBatch
        let containsPreviousExpectedReceipt = readObservationExpectedEventID.map {
            ownPrivateReceiptEventIDs.contains($0)
        } ?? false
        readObservationBatch = nextBatch
        readObservationExpectedEventID = eventID
        return ReadState(
            roomPresent: room != nil,
            notificationCount: notificationCount,
            hasExpectedPrivateReceipt: ownPrivateReceiptEventIDs.contains(eventID),
            ownPrivateReceiptTargets: ownPrivateReceiptEventIDs.count,
            repeatsPreviousBatch: repeatsPreviousBatch,
            containsPreviousExpectedReceipt: containsPreviousExpectedReceipt
        )
    }

    func createPrivateRoom(name: String) throws -> String {
        let response = try authenticatedRequest(
            method: "POST",
            path: ["client", "v3", "createRoom"],
            body: [
                "name": name,
                "preset": "private_chat",
                "visibility": "private",
            ]
        )
        guard let object = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let roomID = object["room_id"] as? String
        else {
            throw LiveMatrixError.invalidResponse
        }
        return roomID
    }

    func leaveRoom(roomID: String) throws {
        _ = try authenticatedRequest(
            method: "POST",
            path: ["client", "v3", "rooms", roomID, "leave"],
            body: [:]
        )
    }

    func cleanupDisposableRooms(namePrefixes: [String]) throws {
        guard namePrefixes.isEmpty == false else {
            return
        }

        let response = try authenticatedRequest(
            method: "GET",
            path: ["client", "v3", "joined_rooms"],
            body: nil
        )
        guard let object = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let roomIDs = object["joined_rooms"] as? [String]
        else {
            throw LiveMatrixError.invalidResponse
        }

        for roomID in roomIDs {
            guard let roomName = try? joinedRoomName(roomID: roomID),
                  namePrefixes.contains(where: roomName.hasPrefix)
            else {
                continue
            }
            try leaveRoom(roomID: roomID)
        }
    }

    private func joinedRoomName(roomID: String) throws -> String {
        let response = try authenticatedRequest(
            method: "GET",
            path: ["client", "v3", "rooms", roomID, "state", "m.room.name"],
            body: nil
        )
        guard let object = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let roomName = object["name"] as? String
        else {
            throw LiveMatrixError.invalidResponse
        }
        return roomName
    }

    func waitForMessageContent(roomID: String, body: String, timeout: TimeInterval) -> [String: Any]? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let content = try? messageContent(roomID: roomID, body: body) {
                return content
            }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        return try? messageContent(roomID: roomID, body: body)
    }

    private func messageContent(roomID: String, body: String) throws -> [String: Any]? {
        let response = try authenticatedRequest(
            method: "GET",
            path: ["client", "v3", "rooms", roomID, "messages"],
            queryItems: [
                URLQueryItem(name: "dir", value: "b"),
                URLQueryItem(name: "limit", value: "40"),
            ],
            body: nil
        )
        guard let object = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let chunk = object["chunk"] as? [[String: Any]]
        else {
            throw LiveMatrixError.invalidResponse
        }
        return chunk.compactMap { $0["content"] as? [String: Any] }.first { content in
            content["body"] as? String == body
        }
    }

    func seedAgentApprovalCard(roomID: String, title: String, actionID: String) throws -> String {
        let agentPayload: [String: Any] = [
            "title": title,
            "status": "pending",
            "summary": "Live approval smoke test card.",
            "actions": [
                [
                    "id": actionID,
                    "title": "Approve",
                    "kind": "approve",
                    "prompt": "approve live smoke",
                ],
            ],
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: [
            "hermes": true,
            "payload": agentPayload,
        ])
        let body = String(data: bodyData, encoding: .utf8) ?? title

        let content: [String: Any] = [
            "msgtype": "m.notice",
            "body": body,
            "in.synara.agent": agentPayload,
        ]

        let response = try authenticatedRequest(
            method: "PUT",
            path: ["client", "v3", "rooms", roomID, "send", "m.room.message", UUID().uuidString],
            body: content
        )
        guard let object = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let eventID = object["event_id"] as? String
        else {
            throw LiveMatrixError.invalidResponse
        }
        return eventID
    }

    func waitForApprovalEvent(
        roomID: String,
        sourceEventID: String,
        actionID: String,
        decision: String,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (try? hasApprovalEvent(
                roomID: roomID,
                sourceEventID: sourceEventID,
                actionID: actionID,
                decision: decision
            )) == true {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }

        return false
    }

    private func hasApprovalEvent(
        roomID: String,
        sourceEventID: String,
        actionID: String,
        decision: String
    ) throws -> Bool {
        let response = try authenticatedRequest(
            method: "GET",
            path: ["client", "v3", "rooms", roomID, "messages"],
            queryItems: [
                URLQueryItem(name: "dir", value: "b"),
                URLQueryItem(name: "limit", value: "40"),
            ],
            body: nil
        )
        guard let object = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let chunk = object["chunk"] as? [[String: Any]]
        else {
            throw LiveMatrixError.invalidResponse
        }

        return chunk.contains { event in
            guard let content = event["content"] as? [String: Any],
                  let action = content["in.synara.agent.action"] as? [String: Any]
            else {
                return false
            }
            return action["source_event_id"] as? String == sourceEventID
                && action["action_id"] as? String == actionID
                && action["decision"] as? String == decision
        }
    }

    private func authenticatedRequest(
        method: String,
        path: [String],
        queryItems: [URLQueryItem] = [],
        body: [String: Any]?
    ) throws -> (data: Data, statusCode: Int) {
        var components = URLComponents(url: homeserverURL.appendingMatrixPath(path), resolvingAgainstBaseURL: false)
        if queryItems.isEmpty == false {
            components?.queryItems = queryItems
        }

        guard let url = components?.url else {
            throw LiveMatrixError.invalidHomeserver
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        return try Self.perform(request)
    }

    private static func perform(_ request: URLRequest) throws -> (data: Data, statusCode: Int) {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<(Data, Int), Error>?

        URLSession.shared.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }
            if let error {
                result = .failure(error)
                return
            }
            guard let http = response as? HTTPURLResponse,
                  let data
            else {
                result = .failure(LiveMatrixError.invalidResponse)
                return
            }
            guard (200 ... 299).contains(http.statusCode) else {
                result = .failure(LiveMatrixError.httpStatus(http.statusCode))
                return
            }
            result = .success((data, http.statusCode))
        }.resume()

        guard semaphore.wait(timeout: .now() + 30) == .success else {
            throw LiveMatrixError.timeout
        }

        switch result {
        case let .success(value):
            return value
        case let .failure(error):
            throw error
        case nil:
            throw LiveMatrixError.invalidResponse
        }
    }
}

private enum LiveMatrixError: Error {
    case invalidHomeserver
    case invalidResponse
    case httpStatus(Int)
    case timeout
}

private extension URL {
    func appendingMatrixPath(_ components: [String]) -> URL {
        var url = self
        url.appendPathComponent("_matrix")
        for component in components {
            url.appendPathComponent(component)
        }
        return url
    }
}
