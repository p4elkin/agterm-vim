import AppKit
import XCTest
@testable import agterm
import agtermCore

/// Coverage for `toggle_fullscreen` riding `CustomCommandRunner`'s key monitor.
///
/// It is the one built-in with no SwiftUI menu item to carry its equivalent: AppKit appends the only full
/// screen item there is as the View menu is prepared for display, and an item of agterm's own beside it is
/// a visible duplicate that nothing suppresses. So the chord is matched in the monitor, which means it must
/// also honour the monitor's guards — a text field keeps its keystrokes. The built-in bindings a `map` line
/// puts beyond its menu key equivalent ride the same monitor; `CustomCommandRunnerTests` covers those.
/// Coverage for `toggle_fullscreen` riding `CustomCommandRunner`'s key monitor.
///
/// It is the one built-in with no SwiftUI menu item to carry its equivalent: AppKit appends the only full
/// screen item there is as the View menu is prepared for display, and an item of agterm's own beside it is
/// a visible duplicate that nothing suppresses. So the chord is matched in the monitor, which means it must
/// also honour the monitor's guards — a text field keeps its keystrokes. The built-in bindings a `map` line
/// puts beyond its menu key equivalent ride the same monitor; `CustomCommandRunnerTests` covers those.
@MainActor
final class FullScreenChordTests: XCTestCase {
    /// Records `toggleFullScreen` instead of performing it: the real call opens a Space and animates, which
    /// a unit test must not do to the machine running it.
    private final class RecordingWindow: NSWindow {
        var toggleCount = 0
        override func toggleFullScreen(_ sender: Any?) { toggleCount += 1 }
    }

    private var windowID: WindowInfo.ID!
    private var window: RecordingWindow!
    private var runner: CustomCommandRunner!
    private var library: WindowLibrary!
    private var stateDir: URL!

    override func setUp() async throws {
        try await super.setUp()
        await MainActor.run {
            stateDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("agterm-fullscreen-chord-\(UUID().uuidString)", isDirectory: true)
            library = WindowLibrary(directory: stateDir)
            runner = CustomCommandRunner(library: library,
                                         settings: SettingsModel(library: library,
                                                                 settingsStore: SettingsStore(directory: stateDir)),
                                         actions: AppActions(library: library),
                                         usage: CustomCommandUsageStore(directory: stateDir),
                                         socketProvider: { "" })
            // `NSWindow` defaults isReleasedWhenClosed to true; see the hosted-test rule in ui-tests.md.
            window = RecordingWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                                     styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            // the monitor fires only for an agterm terminal window, which the registry is what decides.
            // `WindowRegistry.shared` is process-global, so the id is retained for tearDown to unregister.
            windowID = UUID()
            WindowRegistry.shared.register(windowID, window: window)
            // `NormalModeController.shared` is a process-global four suites mutate, and a mode leaked in from
            // one of them would swallow the bare-key case below. Assert the starting state rather than trust
            // another suite's tearDown.
            NormalModeController.shared.exit()
            NormalModeController.shared.rebuild(binds: [])
        }
    }

    override func tearDown() async throws {
        await MainActor.run {
            NormalModeController.shared.exit()
            WindowRegistry.shared.unregister(windowID)
            windowID = nil
            window.orderOut(nil)
            window = nil
            runner = nil
            library = nil
            try? FileManager.default.removeItem(at: stateDir)
            stateDir = nil
        }
        try await super.tearDown()
    }

    private func write(keymap: String) throws {
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        try keymap.write(to: ConfigPaths.keymapPath(configDirectory: configDir), atomically: true, encoding: .utf8)
    }

    private var configDir: URL { stateDir.appendingPathComponent("config", isDirectory: true) }

    private func keyDown(_ key: String, keyCode: UInt16, mods: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0,
                         windowNumber: window.windowNumber, context: nil,
                         characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: keyCode)!
    }

    /// A runner over `keymap` written into an isolated config directory — the matcher is built from the
    /// parsed keymap, so a seeded file is the only way to reach it.
    private func runner(keymap: String) throws -> CustomCommandRunner {
        try write(keymap: keymap)
        let settings = SettingsModel(library: library, settingsStore: SettingsStore(directory: stateDir))
        settings.setConfigDirectory(configDir.path)
        let actions = AppActions(library: library)
        actions.settingsModel = settings
        return CustomCommandRunner(library: library, settings: settings, actions: actions,
                                   usage: CustomCommandUsageStore(directory: stateDir), socketProvider: { "" })
    }

    private var controlCommandF: NSEvent { keyDown("f", keyCode: 3, mods: [.control, .command]) }

    // Normal mode returns before the dispatch below it for the keys it owns, and a Command chord it merely
    // passed through would reach `performKeyEquivalent`, where this one built-in has no menu item waiting. So
    // the mode hands Command chords to the matcher instead; without that, ⌘⌃F does nothing while it is on.
    func testShippedChordStillTogglesWhileNormalModeIsOn() throws {
        NormalModeController.shared.enter()
        defer { NormalModeController.shared.exit() }
        XCTAssertTrue(runner.handleKeyDown(controlCommandF, in: window))
        XCTAssertEqual(window.toggleCount, 1)
        XCTAssertTrue(NormalModeController.shared.isActive, "full screen is not a way out of the mode")
    }
}
