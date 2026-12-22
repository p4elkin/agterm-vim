import AppKit
import XCTest
@testable import agterm
import agtermCore

/// Hosted coverage for `AppActions`' palette surface: the ⌃⇧P palette's "Move Session to X" destinations,
/// built from live `AppStore` state in the app target so it needs a window library and a real store, and the built-in
/// dispatch `perform(_:)` routes a keybound action through.
@MainActor
final class AppActionsPaletteTests: XCTestCase {
    private var stateDir: URL!
    private var library: WindowLibrary!
    private var actions: AppActions!

    override func setUp() async throws {
        try await super.setUp()
        await MainActor.run {
            stateDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("agterm-palette-tests-\(UUID().uuidString)", isDirectory: true)
            library = WindowLibrary(directory: stateDir)
            actions = AppActions(library: library)
        }
    }

    override func tearDown() async throws {
        await MainActor.run {
            actions = nil
            library = nil
            try? FileManager.default.removeItem(at: stateDir)
            stateDir = nil
        }
        try await super.tearDown()
    }

    // a subtitle match left a destructive row alone and preselected for Return
    func testRefusalQueryLeavesNoRowInACallerSuppliedConfirm() {
        let rows = [PaletteItem(title: "Confirm", subtitle: "cannot be undone", run: {}), PaletteItem(title: "Cancel", run: {})]
        XCTAssertTrue(CommandPalette.ranked(rows, query: "no", keepsSourceOrder: false, callerSupplied: true).isEmpty)
    }

    func testMoveRowsMoveTheSessionSelectedWhenTheyRun() throws {
        let store = try XCTUnwrap(library.activeStore)
        let owner = try XCTUnwrap(store.currentWorkspaceID)
        let first = try XCTUnwrap(store.addSession(toWorkspace: owner, cwd: NSHomeDirectory()))
        let second = try XCTUnwrap(store.addSession(toWorkspace: owner, cwd: NSHomeDirectory()))
        let target = store.addWorkspace(name: "target")
        store.selectSession(first.id)
        let move = try XCTUnwrap(actions.paletteActions().first { $0.id == "move-\(target.id)" })

        store.selectSession(second.id)
        XCTAssertTrue(move.isEnabled())
        move.run()

        XCTAssertEqual(store.workspace(forSession: first.id)?.id, owner)
        XCTAssertEqual(store.workspace(forSession: second.id)?.id, target.id)
    }

    // an action neither a palette row nor `paletteLessHandler(for:)` covers can still be bound in
    // keymap.conf, where it would swallow its key and do nothing.
    func testEveryBuiltinActionReachesADispatchPath() {
        let viaPalette = Set(PaletteCommand.allCases.compactMap(\.builtinAction))
        let paletteLess = Set(BuiltinAction.allCases.filter { actions.paletteLessHandler(for: $0) != nil })

        XCTAssertTrue(viaPalette.isDisjoint(with: paletteLess), "an action must have exactly one dispatch path")
        XCTAssertEqual(viaPalette.union(paletteLess), Set(BuiltinAction.allCases))
        XCTAssertTrue(viaPalette.contains(.rebasedToggle))
        XCTAssertNil(actions.paletteLessHandler(for: .rebasedToggle))
        XCTAssertTrue(actions.paletteActions().contains { $0.title == "Toggle Rebased" })
    }

    // MARK: - the new-session workspace picker

    func testTheWorkspacePickerListsTheTopLevelSessionsThenEveryWorkspaceInSidebarOrder() throws {
        let store = try XCTUnwrap(library.activeStore)
        let root = try XCTUnwrap(store.rootWorkspace)
        let first = try XCTUnwrap(store.currentWorkspaceID)
        let second = store.addWorkspace(name: "second")
        let third = store.addWorkspace(name: "third")

        let rows = actions.paletteNewSessionWorkspaces()

        XCTAssertEqual(rows.map(\.id), [root.id, first, second.id, third.id].map(\.uuidString))
        XCTAssertEqual(rows.map(\.title), [ControlWorkspaceNode.rootLabel, "workspace 1", "second", "third"])
    }

    func testTheWorkspaceRowSubtitleCountsThatWorkspacesSessions() throws {
        let store = try XCTUnwrap(library.activeStore)
        let workspace = store.addWorkspace(name: "counted")
        func subtitle() -> String? {
            actions.paletteNewSessionWorkspaces().first { $0.id == workspace.id.uuidString }?.subtitle
        }
        XCTAssertEqual(subtitle(), "0 sessions")

        store.addSession(toWorkspace: workspace.id, cwd: NSHomeDirectory())
        XCTAssertEqual(subtitle(), "1 session")

        store.addSession(toWorkspace: workspace.id, cwd: NSHomeDirectory())
        XCTAssertEqual(subtitle(), "2 sessions")
    }

    // the destination is the picked workspace, not `currentWorkspaceID` — which is what ⌘N reads and the whole
    // reason this action exists.
    func testRunningAWorkspaceRowCreatesTheSessionThereAndSelectsIt() throws {
        let store = try XCTUnwrap(library.activeStore)
        let current = try XCTUnwrap(store.currentWorkspaceID)
        let other = store.addWorkspace(name: "other")
        let anchor = try XCTUnwrap(store.addSession(toWorkspace: current, cwd: NSHomeDirectory()))
        store.selectSession(anchor.id)
        XCTAssertEqual(store.currentWorkspaceID, current)
        let untouched = try XCTUnwrap(store.workspaces.first { $0.id == current }?.sessions.map(\.id))

        let row = try XCTUnwrap(actions.paletteNewSessionWorkspaces().first { $0.id == other.id.uuidString })
        row.run()

        let created = try XCTUnwrap(store.workspaces.first { $0.id == other.id }?.sessions.last)
        XCTAssertEqual(store.selectedSessionID, created.id)
        XCTAssertEqual(store.currentWorkspaceID, other.id, "the current workspace follows the selection")
        XCTAssertEqual(store.workspaces.first { $0.id == current }?.sessions.map(\.id), untouched,
                       "the workspace ⌘N would have used is left alone")
    }

    func testCreatingAWorkspaceByNameMakesItAndPutsTheSessionInIt() throws {
        let store = try XCTUnwrap(library.activeStore)
        XCTAssertNil(store.workspaces.first { $0.name == "release" })

        actions.newSessionInNewWorkspace(named: "release")

        let created = try XCTUnwrap(store.workspaces.first { $0.name == "release" })
        XCTAssertEqual(created.sessions.count, 1)
        XCTAssertEqual(store.selectedSessionID, created.sessions.first?.id)
    }

    // the same `ensureWorkspace` behind `session.new --workspace-name --create-workspace`: an existing name
    // is reused rather than appended a second time.
    func testAnExistingNameReusesThatWorkspaceInsteadOfAddingATwin() throws {
        let store = try XCTUnwrap(library.activeStore)
        let existing = store.addWorkspace(name: "release")

        actions.newSessionInNewWorkspace(named: "release")

        XCTAssertEqual(store.workspaces.filter { $0.name == "release" }.count, 1)
        XCTAssertEqual(store.workspaces.first { $0.id == existing.id }?.sessions.count, 1)
    }

    func testABlankNameCreatesNothing() throws {
        let store = try XCTUnwrap(library.activeStore)
        let before = store.workspaces.count

        actions.newSessionInNewWorkspace(named: "   ")

        XCTAssertEqual(store.workspaces.count, before)
    }

    func testTheLauncherTogglesTheWorkspacePaletteMode() throws {
        let palette = PaletteController()
        actions.palette = palette

        actions.toggleNewSessionWorkspacePalette()
        XCTAssertEqual(palette.mode, .newSessionWorkspace)

        actions.toggleNewSessionWorkspacePalette()
        XCTAssertNil(palette.mode)
    }

    // a keyless action reaches the launcher only through `paletteLessHandler(for:)`, the path
    // `CustomCommandRunner` dispatches a bound chord down.
    func testTheKeylessActionDispatchesToTheLauncher() throws {
        let palette = PaletteController()
        actions.palette = palette

        let handler = try XCTUnwrap(actions.paletteLessHandler(for: .newSessionInWorkspace))
        handler()

        XCTAssertEqual(palette.mode, .newSessionWorkspace)
    }

    // MARK: - the overlay-redirect chord

    /// ⚠️ `settingsModel` is wired in a scene `.task`, so a chord pressed before that lands has none. It must
    /// still flip the live toggle rather than parsing, resolving and silently doing nothing — the same
    /// failure mode the keyless-action merge exists to prevent, one layer down.
    func testTheOverlayRedirectChordFlipsTheToggleEvenBeforeTheSettingsModelIsWired() {
        OverlayRedirectController.shared.setEnabled(false)
        defer { OverlayRedirectController.shared.setEnabled(false) }
        XCTAssertNil(actions.settingsModel)

        actions.toggleOverlayRedirect()
        XCTAssertTrue(OverlayRedirectController.shared.isEnabled)

        actions.toggleOverlayRedirect()
        XCTAssertFalse(OverlayRedirectController.shared.isEnabled)
    }

    /// Once the model IS wired, the same chord persists the flip, so it survives a relaunch.
    func testTheOverlayRedirectChordPersistsThroughSettingsOnceItIsWired() {
        OverlayRedirectController.shared.setEnabled(false)
        defer { OverlayRedirectController.shared.setEnabled(false) }
        let settingsStore = SettingsStore(directory: stateDir)
        actions.settingsModel = SettingsModel(library: library, settingsStore: settingsStore)

        actions.toggleOverlayRedirect()

        XCTAssertTrue(OverlayRedirectController.shared.isEnabled)
        XCTAssertEqual(settingsStore.load().overlayRedirectEnabled, true)
    }
}
