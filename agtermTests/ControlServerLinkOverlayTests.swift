import AppKit
import XCTest
@testable import agterm
import agtermCore

@MainActor
final class ControlServerLinkOverlayTests: XCTestCase {
    private var stateDir: URL!
    private var library: WindowLibrary!
    private var server: ControlServer!

    override func setUp() async throws {
        try await super.setUp()
        await MainActor.run {
            stateDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("agterm-link-overlay-tests-\(UUID().uuidString)", isDirectory: true)
            library = WindowLibrary(directory: stateDir)
            server = ControlServer(
                library: library,
                actions: AppActions(library: library),
                settingsModel: SettingsModel(library: library, settingsStore: SettingsStore(directory: stateDir)),
                identity: AppIdentity(version: "9.9.9", commit: "testsha"),
                socketPath: stateDir.appendingPathComponent("control.sock").path
            )
        }
    }

    override func tearDown() async throws {
        await MainActor.run {
            server.stop()
            server = nil
            library = nil
            try? FileManager.default.removeItem(at: stateDir)
            stateDir = nil
        }
        try await super.tearDown()
    }

    func testRebasedKeepsItsSlotAndRefusesTerminalFontCommands() throws {
        let (store, session) = try addSession()
        let overlay = RebasedOverlay(project: "/tmp/repo")
        XCTAssertNil(store.openRebasedOverlay(session.id, overlay: overlay, sizePercent: nil))
        defer { store.closeOverlay(session.id) }

        let response = server.font(session.id.uuidString, window: nil, pane: nil, action: "increase_font_size:1")
        XCTAssertFalse(response.ok)
        XCTAssertEqual(response.error, "Rebased overlay has no terminal font size")
        XCTAssertFalse(server.openLinkOverlay(try XCTUnwrap(URL(string: "http://127.0.0.1:1/")), session: session.id, sizePercent: nil))
        XCTAssertEqual(session.rebasedOverlay, overlay)
    }

    private func addSession() throws -> (AppStore, Session) {
        let store = try XCTUnwrap(library.activeStore)
        let owner = try XCTUnwrap(store.currentWorkspaceID)
        return (store, try XCTUnwrap(store.addSession(toWorkspace: owner, cwd: NSHomeDirectory())))
    }

    func testTreeReadsTheAppGlobalRebasedStatusAndOmitsNotStarted() throws {
        let before = RebasedStatusProvider.status
        defer { RebasedStatusProvider.status = before }
        let (store, session) = try addSession()
        RebasedStatusProvider.status = { .init(jvm: "notStarted") }
        XCTAssertNil(server.buildTree(in: store).rebased)

        let status = ControlRebasedNode(jvm: "failed", error: "missing Rebased app", projects: ["/repo"])
        RebasedStatusProvider.status = { status }
        XCTAssertNil(store.openRebasedOverlay(session.id, overlay: RebasedOverlay(project: "/repo", state: .failed("missing Rebased app")), sizePercent: 60))
        defer { store.closeOverlay(session.id) }
        let tree = server.buildTree(in: store)
        XCTAssertEqual(tree.rebased, status)
        XCTAssertEqual(tree.workspaces.flatMap(\.sessions).first { $0.id == session.id.uuidString }?.rebasedOverlay?.project, "/repo")
    }
}
