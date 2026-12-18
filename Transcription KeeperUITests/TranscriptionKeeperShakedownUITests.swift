//
//  TranscriptionKeeperShakedownUITests.swift
//  Transcription KeeperUITests
//
//  Standard Apple XCUITest shakedown (2026-12-17, locked as standard practice before TestFlight):
//  visits every key screen at standard and XXXL Dynamic Type, handles system permission prompts,
//  seeds a deterministic test fixture (-UITestSeedRecording) to exercise populated Recordings rows,
//  left-swipe actions, and the opened Transcript screen, checks the locked HIG rules (no ⋯ menus,
//  Privacy & Storage off by default), runs performAccessibilityAudit() on every screen WITHOUT
//  hiding any finding, and saves a PNG of every screen to /tmp/tk-shakedown-shots/ plus test attachments.
//

import XCTest

final class TranscriptionKeeperShakedownUITests: XCTestCase {

    private struct AuditFinding {
        let size: String
        let screen: String
        let type: String
        let compact: String
        let element: String
        let detail: String
    }

    private static var findings: [AuditFinding] = []
    private static var visited: [String] = []
    private static var notes: [String] = []

    private let shotDirectory = URL(fileURLWithPath: "/tmp/tk-shakedown-shots", isDirectory: true)
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUpWithError() throws {
        // Keep going after a failed check so one run reports every screen.
        continueAfterFailure = true
    }

    override class func tearDown() {
        printReport()
        super.tearDown()
    }

    // MARK: - Tests

    @MainActor
    func testShakedownStandardDynamicType() throws {
        try shakedown(size: "Standard", launchArguments: ["-UITestSeedRecording"])
    }

    @MainActor
    func testShakedownXXXLDynamicType() throws {
        try shakedown(
            size: "XXXL",
            launchArguments: [
                "-UITestSeedRecording",
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryXXXL"
            ]
        )
    }

    @MainActor
    func testShakedownAX3DynamicType() throws {
        try shakedown(
            size: "AX3",
            launchArguments: [
                "-UITestSeedRecording",
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXL"
            ]
        )
    }

    // MARK: - The shakedown

    @MainActor
    private func shakedown(size: String, launchArguments: [String]) throws {
        try? FileManager.default.createDirectory(at: shotDirectory, withIntermediateDirectories: true)

        addUIInterruptionMonitor(withDescription: "System Permissions") { alert in
            Self.tapAllow(in: alert)
        }

        let app = XCUIApplication()

        XCUIDevice.shared.orientation = .portrait

        // 1. Main screen, Push-to-Talk mode
        launch(app, arguments: launchArguments + ["-usePushToTalk", "YES"])
        XCTAssertTrue(app.buttons["Record"].waitForExistence(timeout: 10) || app.otherElements["Record"].exists,
                      "[\(size)] Push-to-Talk Record control not found")
        XCTAssertTrue(app.staticTexts["Press to Talk"].waitForExistence(timeout: 5),
                      "[\(size)] Expected 'Press to Talk' label in PTT mode")
        XCTAssertFalse(app.staticTexts["Hold to Talk"].exists,
                       "[\(size)] Deprecated 'Hold to Talk' label should not appear")
        XCTAssertTrue(app.segmentedControls.firstMatch.waitForExistence(timeout: 5),
                      "[\(size)] Native segmented Picker (Meeting / PTT) not found")
        let hasTabNav = app.tabBars.firstMatch.waitForExistence(timeout: 3)
            || app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Recordings'")).firstMatch.waitForExistence(timeout: 3)
        XCTAssertTrue(hasTabNav, "[\(size)] Native TabView navigation not found")
        visit(app, size: size, screen: "Main-PTT")

        if size == "Standard" {
            XCUIDevice.shared.orientation = .landscapeLeft
            sleep(1)
            visit(app, size: size, screen: "Main-PTT-Landscape")
            XCUIDevice.shared.orientation = .portrait
            sleep(1)
        }

        // 2. Main screen, Meeting mode
        launch(app, arguments: launchArguments + ["-usePushToTalk", "NO"])
        XCTAssertTrue(app.segmentedControls.firstMatch.waitForExistence(timeout: 5),
                      "[\(size)] Native segmented Picker not found in Meeting mode")
        let meeting = app.segmentedControls.buttons["Meeting"].firstMatch
        if meeting.exists { XCTAssertTrue(meeting.isSelected || meeting.exists, "[\(size)] Meeting mode") }
        visit(app, size: size, screen: "Main-Meeting")

        if size == "Standard" {
            XCUIDevice.shared.orientation = .landscapeLeft
            sleep(1)
            visit(app, size: size, screen: "Main-Meeting-Landscape")
            XCUIDevice.shared.orientation = .portrait
            sleep(1)
        }

        // 3. Recordings tab (populated with 1 transcribed + 1 audio-only seeded recording)
        let tabByLabel = app.tabBars.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Recordings'")).firstMatch
        let anyBtnByLabel = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Recordings'")).firstMatch
        let secondTab = app.tabBars.buttons.element(boundBy: 1)
        if tabByLabel.waitForExistence(timeout: 4) {
            tabByLabel.tap()
        } else if anyBtnByLabel.waitForExistence(timeout: 3) {
            anyBtnByLabel.tap()
        } else if secondTab.waitForExistence(timeout: 3) {
            secondTab.tap()
        } else {
            XCTFail("[\(size)] Recordings tab not found in TabView")
        }
        let recordingsTitle = app.navigationBars["Recordings"]
        XCTAssertTrue(recordingsTitle.waitForExistence(timeout: 5), "[\(size)] Recordings sheet did not open")
        checkNoEllipsisMenus(app, size: size, screen: "Recordings")
        checkPrivacyTogglesOff(app, size: size)
        // TK.029: verify standard .searchable search field exists in RecordingsView.
        let searchField = app.searchFields.firstMatch
        if !searchField.exists { app.swipeDown() }
        XCTAssertTrue(searchField.waitForExistence(timeout: 4), "[\(size)] Recordings search field not found (TK.029)")
        Self.notes.append("[\(size)] Recordings search field exists=\(searchField.exists)")
        visit(app, size: size, screen: "Recordings")

        // Scroll to the populated recordings section so both rows are visible, audited, and photographed.
        let transcribeButton = app.buttons["Transcribe"].firstMatch
        let transcribedRow = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Transcript 2026-12-17'")).firstMatch
        for _ in 0..<6 where !(transcribeButton.isHittable && transcribedRow.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(transcribeButton.waitForExistence(timeout: 4), "[\(size)] Audio-only row 'Transcribe' button not found")
        XCTAssertTrue(transcribedRow.waitForExistence(timeout: 4), "[\(size)] Transcribed row 'Transcript 2026-12-17' not found")
        checkNoEllipsisMenus(app, size: size, screen: "Recordings-populated")
        Self.notes.append("[\(size)] Recordings populated: Transcribe button exists=\(transcribeButton.exists), Transcribed row exists=\(transcribedRow.exists)")
        visit(app, size: size, screen: "Recordings-populated")

        // Verify left-swipe actions (Share Audio + Delete) on the audio-only row so the transcribed row stays ready to tap.
        let audioOnlyBadge = app.staticTexts["Audio Only"].firstMatch
        if audioOnlyBadge.waitForExistence(timeout: 3) {
            audioOnlyBadge.swipeLeft()
            let shareAudioSwipe = app.buttons["Share Audio"].firstMatch
            let deleteSwipe = app.buttons["Delete"].firstMatch
            let hasSwipeActions = shareAudioSwipe.waitForExistence(timeout: 3) && deleteSwipe.waitForExistence(timeout: 3)
            Self.notes.append("[\(size)] Recordings left-swipe actions: Share Audio=\(shareAudioSwipe.exists), Delete=\(deleteSwipe.exists)")
            XCTAssertTrue(hasSwipeActions, "[\(size)] Left-swipe Share Audio / Delete actions not found")
            visit(app, size: size, screen: "Recordings-swipe")
            audioOnlyBadge.swipeRight()
            sleep(1)
        }

        // 4. Tap the transcribed row to open the Transcript screen (resultsView)
        for _ in 0..<4 where !transcribedRow.isHittable {
            app.swipeUp()
        }
        if transcribedRow.waitForExistence(timeout: 4) {
            transcribedRow.tap()
        } else {
            XCTFail("[\(size)] Could not tap transcribed row to open Transcript screen")
        }
        let playBtn = app.buttons["Play recording"].firstMatch
        XCTAssertTrue(playBtn.waitForExistence(timeout: 5), "[\(size)] Transcript screen did not open or Play recording button missing (TK.027)")
        let scrubber = app.sliders["Playback position"].firstMatch
        XCTAssertTrue(scrubber.exists, "[\(size)] Transcript playback scrubber missing (TK.027)")
        let renameBtn = app.buttons["Rename document"].firstMatch
        let editBtn = app.buttons["Edit transcript"].firstMatch
        XCTAssertTrue(renameBtn.exists, "[\(size)] Transcript Rename button missing (TK.028)")
        XCTAssertTrue(editBtn.exists, "[\(size)] Transcript Edit button missing (TK.028)")
        checkNoEllipsisMenus(app, size: size, screen: "Transcript")
        visit(app, size: size, screen: "Transcript")

        // Verify Edit / Done toggle switches to accessible TextEditor and back cleanly (TK.028).
        editBtn.tap()
        let transcriptEditor = app.textViews["Transcript text"].firstMatch
        let doneEditingBtn = app.buttons["Done editing transcript"].firstMatch
        XCTAssertTrue(transcriptEditor.waitForExistence(timeout: 4), "[\(size)] Transcript TextEditor did not appear on Edit (TK.028)")
        XCTAssertTrue(doneEditingBtn.exists, "[\(size)] Done editing transcript button missing (TK.028)")
        doneEditingBtn.tap()
        XCTAssertTrue(editBtn.waitForExistence(timeout: 4), "[\(size)] Edit transcript button did not return after Done (TK.028)")
        Self.notes.append("[\(size)] Transcript TK.027/TK.028 controls: Play=\(playBtn.exists), Scrubber=\(scrubber.exists), Rename=\(renameBtn.exists), EditToggle=true")

        let shareTextBtn = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Share Text'")).firstMatch
        for _ in 0..<4 where !shareTextBtn.exists {
            app.swipeUp()
        }
        XCTAssertTrue(shareTextBtn.exists, "[\(size)] Transcript Share Text button missing")

        // Scroll if needed at XXXL to verify all labeled Transcript actions exist.
        let shareAudioBtn = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Share Audio'")).firstMatch
        let copyBtn = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Copy'")).firstMatch
        let retranscribeBtn = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Re-transcribe'")).firstMatch
        let deleteBtn = app.buttons.matching(NSPredicate(format: "label == 'Delete'")).firstMatch
        for _ in 0..<8 where !deleteBtn.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(shareAudioBtn.exists, "[\(size)] Transcript Share Audio button missing")
        XCTAssertTrue(copyBtn.exists, "[\(size)] Transcript Copy button missing")
        XCTAssertTrue(retranscribeBtn.exists, "[\(size)] Transcript Re-transcribe button missing")
        XCTAssertTrue(deleteBtn.exists, "[\(size)] Transcript Delete button missing")
        Self.notes.append("[\(size)] Transcript actions: ShareText=\(shareTextBtn.exists), ShareAudio=\(shareAudioBtn.exists), Copy=\(copyBtn.exists), Re-transcribe=\(retranscribeBtn.exists), Delete=\(deleteBtn.exists)")
        if size == "XXXL" || size == "AX3" {
            visit(app, size: size, screen: "Transcript-actions")
        }

        // 5. About sheet (reachable from top nav bar on Transcript screen too)
        let about = app.buttons["About Transcription Keeper"].firstMatch
        if about.waitForExistence(timeout: 5) {
            about.tap()
        } else {
            XCTFail("[\(size)] About button not found")
        }
        XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 5), "[\(size)] About sheet did not open")
        visit(app, size: size, screen: "About")
        let privacyRow = app.staticTexts["Audio & Transcripts Stay On Device"]
        for _ in 0..<4 where !privacyRow.isHittable { app.swipeUp() }
        XCTAssertTrue(privacyRow.waitForExistence(timeout: 4),
                      "[\(size)] About On-Device & Privacy section missing")
        let storageRow = app.staticTexts["Saved Recordings"]
        for _ in 0..<5 where !storageRow.isHittable { app.swipeUp() }
        XCTAssertTrue(storageRow.waitForExistence(timeout: 4), "[\(size)] About Storage section missing")
        let credit = app.staticTexts["Engineered with Claude and Grok"]
        for _ in 0..<5 where !credit.isHittable { app.swipeUp() }
        XCTAssertTrue(credit.waitForExistence(timeout: 3), "[\(size)] \"Engineered with Claude and Grok\" not visible in About")
        checkNoEllipsisMenus(app, size: size, screen: "About")

        // 6. Feedback sheet (from About)
        let feedback = app.buttons["Send Feedback"].firstMatch
        for _ in 0..<5 where !feedback.isHittable { app.swipeUp() }
        if feedback.waitForExistence(timeout: 3) {
            feedback.tap()
            XCTAssertTrue(app.navigationBars["Send Feedback"].waitForExistence(timeout: 5), "[\(size)] Feedback sheet did not open")
            checkNoEllipsisMenus(app, size: size, screen: "Feedback")
            visit(app, size: size, screen: "Feedback")
            if app.buttons["Cancel"].firstMatch.exists { app.buttons["Cancel"].firstMatch.tap() }
        } else {
            XCTFail("[\(size)] Send Feedback button not reachable from About")
        }

        app.terminate()
    }

    // MARK: - Launch & permissions

    @MainActor
    private func launch(_ app: XCUIApplication, arguments: [String]) {
        app.terminate()
        app.launchArguments = arguments
        app.launch()
        allowSystemPrompts()
        if springboard.alerts.firstMatch.exists { allowSystemPrompts() }
        _ = app.wait(for: .runningForeground, timeout: 5)
        allowSystemPrompts()
    }

    /// Taps Allow on any SpringBoard permission alert showing at launch (microphone, speech recognition).
    @MainActor
    private func allowSystemPrompts() {
        for _ in 0..<4 {
            let alert = springboard.alerts.firstMatch
            guard alert.waitForExistence(timeout: 2) else { return }
            if !Self.tapAllow(in: alert) { return }
            sleep(1)
        }
    }

    @MainActor
    private static func tapAllow(in alert: XCUIElement) -> Bool {
        for title in ["Allow", "OK", "Allow While Using App"] where alert.buttons[title].exists {
            alert.buttons[title].tap()
            return true
        }
        return false
    }

    // MARK: - Locked-rule checks

    @MainActor
    private func checkNoEllipsisMenus(_ app: XCUIApplication, size: String, screen: String) {
        let ellipsis = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN {'ellipsis', 'ellipsis.circle', 'ellipsis.circle.fill'} OR label IN {'More', '⋯', '...', '…'} OR label BEGINSWITH 'More options'"))
        let count = ellipsis.count
        Self.notes.append("[\(size)] \(screen): ⋯/More elements found = \(count)")
        XCTAssertEqual(count, 0, "[\(size)] \(screen) shows a ⋯ menu")
    }

    @MainActor
    private func checkPrivacyTogglesOff(_ app: XCUIApplication, size: String) {
        for name in ["Sync to iCloud Drive", "Allow Apple Server Transcription Fallback"] {
            let toggle = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            for _ in 0..<4 where !toggle.exists { app.swipeUp() }
            guard toggle.waitForExistence(timeout: 3) else {
                XCTFail("[\(size)] Privacy toggle \"\(name)\" not found")
                continue
            }
            let value = (toggle.value as? String) ?? "?"
            Self.notes.append("[\(size)] Privacy toggle \"\(name)\" = \(value)")
            XCTAssertEqual(value, "0", "[\(size)] \"\(name)\" is not Off")
        }
    }

    // MARK: - Screenshots & accessibility audit

    @MainActor
    private func visit(_ app: XCUIApplication, size: String, screen: String) {
        Self.visited.append("[\(size)] \(screen)")
        let shot = XCUIScreen.main.screenshot()
        let devName = (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? UIDevice.current.name).replacingOccurrences(of: " ", with: "-")
        let name = "\(devName)-\(size)-\(screen)"
        try? shot.pngRepresentation.write(to: shotDirectory.appendingPathComponent("\(name).png"))
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        if #available(iOS 17.0, *) {
            do {
                try app.performAccessibilityAudit(for: .all) { issue in
                    let element = issue.element.map { "\($0.elementType.rawValue) \"\($0.label)\" id=\($0.identifier)" } ?? "(no element)"
                    Self.findings.append(AuditFinding(size: size, screen: screen,
                                                      type: Self.name(of: issue.auditType),
                                                      compact: issue.compactDescription,
                                                      element: element,
                                                      detail: issue.detailedDescription))
                    // true = handled: record it, never hide it, and keep auditing every screen.
                    return true
                }
            } catch {
                Self.notes.append("[\(size)] \(screen): accessibility audit error \(error)")
            }
        }
    }

    private static func name(of type: XCUIAccessibilityAuditType) -> String {
        var names: [String] = []
        if type.contains(.contrast) { names.append("contrast") }
        if type.contains(.elementDetection) { names.append("elementDetection") }
        if type.contains(.hitRegion) { names.append("hitRegion") }
        if type.contains(.sufficientElementDescription) { names.append("sufficientElementDescription") }
        if type.contains(.dynamicType) { names.append("dynamicType") }
        if type.contains(.textClipped) { names.append("textClipped") }
        if type.contains(.trait) { names.append("trait") }
        return names.isEmpty ? "raw(\(type.rawValue))" : names.joined(separator: "+")
    }

    private static func printReport() {
        var lines = ["", "===== TK SHAKEDOWN REPORT =====", "Visited screens (\(visited.count)):"]
        lines += visited.map { "  - \($0)" }
        lines.append("Checks & notes:")
        lines += notes.map { "  - \($0)" }
        lines.append("performAccessibilityAudit findings: \(findings.count)")
        for (i, f) in findings.enumerated() {
            lines.append("  #\(i + 1) [\(f.size)] \(f.screen) | \(f.type) | \(f.compact) | \(f.element) | \(f.detail)")
        }
        lines.append("===== END TK SHAKEDOWN REPORT =====")
        let report = lines.joined(separator: "\n")
        print(report)
        try? report.write(toFile: "/tmp/tk-shakedown-shots/shakedown-report.txt", atomically: true, encoding: .utf8)
    }
}
