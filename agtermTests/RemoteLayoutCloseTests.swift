import XCTest
@testable import agterm
import agtermCore

@MainActor
final class RemoteLayoutCloseTests: XCTestCase {
    private final class LiveSurface: PaneRoleMutableSurface {
        let isRealized = true
        let paneToken = "survivor"
        var teardownCount = 0
        func teardown() { teardownCount += 1 }
        func promoteToPrimaryPane() {}
        func setPaneRole(_ role: SwappablePaneRole) {}
    }

    private final class NoAttachLines: RemoteAttachLines {
        func paneAttach(_ origin: RemoteBinding.Origin, daemon: String, local: UUID) -> String { "attach \(daemon)" }
        func scratchAttach(_ origin: RemoteBinding.Origin, daemon: String, local: UUID) -> String { "" }
    }

    private let lines = NoAttachLines()
    private var directory: URL!
    private var library: WindowLibrary!
    private var store: AppStore!
    private let origin = UUID()

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("agterm-layout-\(UUID().uuidString)")
        library = WindowLibrary(directory: directory)
        store = try XCTUnwrap(library.activeStore)
    }

    override func tearDown() async throws {
        store = nil
        library = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func replica(withPaneToken: Bool = false, reachable: Bool = false, realized: Bool = false) throws
        -> (Session, GhosttySurfaceView) {
        let workspace = try XCTUnwrap(store.currentWorkspaceID)
        let session = try XCTUnwrap(store.addSession(toWorkspace: workspace, cwd: "/tmp",
                                                     command: realized ? "/bin/cat" : "ssh origin", wait: true,
                                                     remoteHost: "origin"))
        let endpoint = ControlZmxEndpoint(executable: "/a/zmx", socketDirectory: "/tmp/z")
        store.bindRemote(RemoteBinding(remoteSessionID: "origin", daemonsByLocalPane: [
            session.paneIdentity: ZmxSupport.daemonName(for: origin),
        ], presentationVersion: 1, origin: reachable ? RemoteBinding.Origin(host: "origin", endpoint: endpoint, sessionName: "c") : nil),
                         forSession: session.id)
        let services = agtermApp.SurfaceServices(library: library, actions: AppActions(library: library),
                                                 zmxForegroundResolver: nil, spawnRegistry: nil,
                                                 launchContext: agtermApp.LaunchSpawnContext())
        let env = withPaneToken ? ["AGTERM_PANE_ID": session.paneIdentity.uuidString] : [:]
        let view = agtermApp.makeSurface(for: session, store: store, env: env, services: services)
        session.surface = view
        if realized {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 480, height: 320), styleMask: [],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            addTeardownBlock { window.orderOut(nil) }
            XCTAssertTrue(view.isRealized)
        }
        return (session, view)
    }

    private func removeOriginPane(from session: Session) {
        let replacement = UUID()
        agtermApp.applyRemoteLayout(PresentationLayout(panes: [replacement], primary: replacement, shown: false),
                                   store: store, sessionID: session.id, library: library, attach: lines)
    }

    private func attachableReplica() throws -> Session {
        let workspace = try XCTUnwrap(store.currentWorkspaceID)
        let session = try XCTUnwrap(store.addSession(toWorkspace: workspace, cwd: "/tmp",
                                                     command: "ssh origin", wait: true, remoteHost: "origin"))
        let endpoint = ControlZmxEndpoint(executable: "/opt/zmx", socketDirectory: "/tmp/zmx-origin")
        store.bindRemote(RemoteBinding(remoteSessionID: "origin", daemonsByLocalPane: [
            session.paneIdentity: ZmxSupport.daemonName(for: origin),
        ], presentationVersion: 1, origin: .init(host: "origin", endpoint: endpoint, sessionName: "build")),
                         forSession: session.id)
        return session
    }

    func testASplitOpenedOnTheOriginGrowsAPaneAttachedToItsDaemon() throws {
        let session = try attachableReplica()
        let added = UUID()
        let layout = PresentationLayout(panes: [origin, added], primary: origin, axis: SplitAxis.topBottom.rawValue, shown: true)

        agtermApp.applyRemoteLayout(layout, store: store, sessionID: session.id, library: library, attach: lines)

        let split = try XCTUnwrap(session.splitPaneIdentity)
        defer { ZmxLeadBook.shared.forget(pane: split) }
        XCTAssertTrue(session.isSplit)
        XCTAssertEqual(session.splitAxis, .topBottom)
        XCTAssertTrue(session.splitCommandWait)
        XCTAssertTrue(try XCTUnwrap(session.splitInitialCommand).contains(ZmxSupport.daemonName(for: added)))
        XCTAssertEqual(session.remotePresentation?.binding.daemon(forLocalPane: split), ZmxSupport.daemonName(for: added))
        agtermApp.applyRemoteLayout(layout, store: store, sessionID: session.id, library: library, attach: lines)
        XCTAssertEqual(session.splitPaneIdentity, split, "a repeated frame grows nothing")
    }

    func testAnAsleepRowWhoseOriginReplacedItsOnlyPaneTakesTheNewPaneAtOnce() throws {
        let session = try attachableReplica()
        XCTAssertTrue(store.sleepRemoteRow(session.id, reason: .timer))
        let added = UUID()

        agtermApp.applyRemoteLayout(PresentationLayout(panes: [added], primary: added, shown: false),
                                   store: store, sessionID: session.id, library: library, attach: lines)

        XCTAssertTrue(store.session(withID: session.id) === session)
        XCTAssertFalse(session.hasSplit)
        XCTAssertEqual(session.remotePresentation?.binding.localPane(forRemote: added), session.paneIdentity)
        XCTAssertNil(ZmxLeadBook.shared.states[session.paneIdentity])
        XCTAssertTrue(session.asleep)
    }

    func testAnAsleepRowWhoseOnlyPaneTheOriginRemovedCloses() throws {
        let (session, _) = try replica()
        XCTAssertTrue(store.sleepRemoteRow(session.id, reason: .timer))

        removeOriginPane(from: session)

        XCTAssertNil(store.session(withID: session.id))
    }

    func testASplitTheOriginKeepsHiddenDoesNotGrow() throws {
        let session = try attachableReplica()
        let added = UUID()
        agtermApp.applyRemoteLayout(PresentationLayout(panes: [origin, added], primary: origin,
                                                       axis: SplitAxis.leftRight.rawValue, shown: false),
                                   store: store, sessionID: session.id, library: library, attach: lines)
        XCTAssertFalse(session.hasSplit)
    }

    func testOrdinaryDisconnectAndPresentationLossKeepTheReplica() throws {
        let (session, view) = try replica()
        store.setRemoteConnection(.connected, forSession: session.id)
        store.setRemoteConnection(.failed("lost"), forSession: session.id)
        XCTAssertFalse(view.isDestroyed)
        try XCTUnwrap(view.onExitHeld)()
        XCTAssertNotNil(store.session(withID: session.id))
        XCTAssertFalse(view.isDestroyed)
        XCTAssertTrue(session.commandWait)
    }

    func testAQueuedHeldCallbackCannotCloseALocalReplacement() throws {
        let (session, view) = try replica()
        let callback = try XCTUnwrap(view.onExitHeld)
        store.toggleSplit(session.id)
        let local = try XCTUnwrap(session.splitPaneIdentity)
        let survivor = LiveSurface()
        session.splitSurface = survivor
        removeOriginPane(from: session)

        callback()
        view.handleProcessExit()

        XCTAssertTrue(session.surface === survivor)
        XCTAssertEqual(session.paneIdentity, local)
        XCTAssertEqual(survivor.teardownCount, 0)
        XCTAssertNotNil(store.session(withID: session.id))
    }
}
