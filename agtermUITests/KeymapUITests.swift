import XCTest

/// End-to-end tests for the user-editable keymap (`<stateDir>/config/keymap.conf`). Seeded via the
/// isolated `AGTERM_STATE_DIR` before launch so `SettingsModel` parses it at init. A custom command's
/// effect is observed as a side effect: it `touch`es a tempfile the test polls for.
@MainActor
final class KeymapUITests: XCTestCase {
    private var app: XCUIApplication!
    private var stateDir: URL!
    private var markerDir: URL!

    override func setUp() async throws {
        continueAfterFailure = false
        stateDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agterm-uitest-\(UUID().uuidString)", isDirectory: true)
        markerDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agterm-keymap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: markerDir, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["AGTERM_STATE_DIR"] = stateDir.path
    }

    override func tearDown() async throws {
        app?.terminate()
        if let stateDir { try? FileManager.default.removeItem(at: stateDir) }
        if let markerDir { try? FileManager.default.removeItem(at: markerDir) }
    }

    // a built-in bound to a leader has no menu key equivalent left, so `CustomCommandRunner`'s monitor is
    // its only dispatch path — the seam this whole feature turns on.
    func testBuiltinSequenceFiresAction() throws {
        seedKeymap("map ctrl+a>s new_session\n")
        app.launchForUITest()
        focusTerminal()
        XCTAssertTrue(poll { self.sessionRowCount() == 1 }, "should start with the one seeded session")

        XCTAssertTrue(pressUntil({ self.sessionRowCount() >= 2 }, press: {
            app.typeKey("a", modifierFlags: .control)
            app.typeKey("s", modifierFlags: [])
        }), "the leader sequence ⌃A S should fire new_session")
    }

    // the other half of the sequence contract: `equivalent(for:)` returns nil for a sequence-bound action,
    // so its menu item must lose the shipped chord rather than keep firing beside the sequence.
    func testBuiltinSequenceClearsMenuKeyEquivalent() throws {
        seedKeymap("map ctrl+a>s new_session\n")
        app.launchForUITest()
        focusTerminal()
        XCTAssertTrue(poll { self.sessionRowCount() == 1 }, "should start with the one seeded session")

        app.typeKey("n", modifierFlags: .command)
        XCTAssertFalse(poll { self.sessionRowCount() == 2 }, "the shipped default ⌘N must no longer create a session")
        XCTAssertEqual(sessionRowCount(), 1, "no session should have been created by the cleared key equivalent")

        // positive control: the sequence is live, so the negative above cannot pass on a dead keymap.
        XCTAssertTrue(pressUntil({ self.sessionRowCount() >= 2 }, press: {
            app.typeKey("a", modifierFlags: .control)
            app.typeKey("s", modifierFlags: [])
        }), "the sequence that took the action over should still fire it")
    }

    // the whole normal-mode contract end to end: `normal_mode` owns no menu item, so the entry chord fires
    // only through the monitor; inside the mode a BARE key runs an action; Esc puts the keyboard back.
    func testNormalModeEntersFiresAndExits() throws {
        seedKeymap("map ctrl+space normal_mode\nnmap s new_session\n")
        app.launchForUITest()
        focusTerminal()
        XCTAssertTrue(poll { self.sessionRowCount() == 1 }, "should start with the one seeded session")

        XCTAssertTrue(pressUntil({ self.sessionRowCount() >= 2 }, press: {
            app.typeKey(.space, modifierFlags: .control)
            app.typeKey("s", modifierFlags: [])
        }), "⌃␣ should enter normal mode, where the bare key `s` fires new_session")

        // `new_session` hands over a new pane, so it took the mode off as it fired. Without re-entering here
        // Esc would have nothing to leave, and the negative below would hold with the whole Esc path deleted.
        let afterFire = sessionRowCount()
        app.typeKey(.space, modifierFlags: .control)
        app.typeKey(.escape, modifierFlags: [])
        for _ in 0..<3 { app.typeKey("s", modifierFlags: []) }
        XCTAssertFalse(poll({ self.sessionRowCount() > afterFire }, timeout: 3),
                       "after Esc leaves the mode a bare `s` must go to the terminal, not fire the action")

        // positive control: the entry chord still works here, so the negative above is Esc having left the
        // mode rather than ⌃␣ having failed to enter it.
        XCTAssertTrue(pressUntil({ self.sessionRowCount() > afterFire }, press: {
            app.typeKey(.space, modifierFlags: .control)
            app.typeKey("s", modifierFlags: [])
        }), "⌃␣ then `s` should still enter the mode and fire the bind")
    }

    // the palette's search field is a text field hosted IN the agterm terminal window, so this proves the
    // runner's `responder is NSText` guard wins over its `WindowRegistry.contains` fire-anyway path.
    func testCustomCommandDoesNotFireWhileTextFieldFocused() throws {
        let marker = markerDir.appendingPathComponent("textfield-guard")
        seedKeymap("command \"Touch F\" cmd+shift+e touch '\(marker.path)'\n")
        app.launchForUITest()
        XCTAssertTrue(app.staticTexts["session-row"].firstMatch.waitForExistence(timeout: 20), "seeded session should exist")

        openPalette("Command Palette")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "palette search field should appear")
        field.click()
        for _ in 0..<3 { app.typeKey("e", modifierFlags: [.command, .shift]) }
        XCTAssertFalse(poll({ FileManager.default.fileExists(atPath: marker.path) }, timeout: 3),
                       "a bound chord must not fire while a text field has focus")

        // positive control: the same chord must fire once the field yields focus, so the negative above
        // cannot pass on a dead binding.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(chordFiresMarker(marker) { app.typeKey("e", modifierFlags: [.command, .shift]) },
                      "after the palette closes, the same chord should fire (binding was live)")
    }

    // MARK: - Helpers

    private func seedKeymap(_ contents: String) {
        let configDir = stateDir.appendingPathComponent("config", isDirectory: true)
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let url = configDir.appendingPathComponent("keymap.conf")
        try? contents.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Click the (single) seeded session row to put the terminal surface (a `GhosttySurfaceView`) at
    /// first responder, then drain the run loop so the responder bounce (mouseDown → focusActiveTerminal)
    /// settles. The runner fires from a focused terminal surface OR an empty/unfocused agterm terminal
    /// window; this helper focuses the terminal so a chord resolves context from THAT surface (the
    /// runFromKeybind path) rather than the frontmost active-session fallback.
    private func focusTerminal() {
        let row = app.staticTexts["session-row"].firstMatch
        XCTAssertTrue(row.waitForHittable(timeout: 20), "seeded session should be hittable")
        row.click()
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, row.isSelected == false {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// The number of session rows currently in the sidebar.
    private func sessionRowCount() -> Int {
        app.staticTexts.matching(identifier: "session-row").count
    }

    /// Run `press` (a chord/leader keystroke burst) and poll for `marker` to appear, retrying the press
    /// a few times. Focus return / shell readiness is async, so the first burst after focusTerminal can
    /// land before the surface is genuinely first responder and be dropped — re-pressing is idempotent
    /// for a `touch <file>` command.
    private func chordFiresMarker(_ marker: URL, attempts: Int = 6, perAttempt: TimeInterval = 2.5,
                                  press: () -> Void) -> Bool {
        for _ in 0..<attempts {
            press()
            if poll({ FileManager.default.fileExists(atPath: marker.path) }, timeout: perAttempt) { return true }
        }
        return false
    }

    /// `chordFiresMarker` for an effect observed in the UI rather than through a marker file: run `press`,
    /// poll `condition`, retry a few times. The condition must tolerate a retried press landing twice.
    private func pressUntil(_ condition: () -> Bool, attempts: Int = 6, perAttempt: TimeInterval = 2.5,
                            press: () -> Void) -> Bool {
        for _ in 0..<attempts {
            press()
            if poll(condition, timeout: perAttempt) { return true }
        }
        return false
    }

    private func openPalette(_ menuTitle: String) {
        app.menuBars.menuBarItems["Navigate"].click()
        let item = app.menuItems[menuTitle]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Navigate menu should offer \(menuTitle)")
        item.click()
    }

    private func poll(_ condition: () -> Bool, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            usleep(150_000)
        }
        return false
    }
}
