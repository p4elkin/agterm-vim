import AppKit
import XCTest
@testable import agterm
import agtermCore
import AgtermResponsibility
import os

/// Hosted coverage for the zmx group's app arms: the join against the live claim walk, and the refusals
/// that must not read as an empty inventory.
@MainActor
final class ControlServerZmxTests: XCTestCase {
    func testPublishedHostTakesAPidStartedBeforeThePidfileWasWritten() throws {
        try FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        let pidfile = stateDir.appendingPathComponent("pid").path
        try "\(getpid())\n".write(toFile: pidfile, atomically: false, encoding: .utf8)
        XCTAssertEqual(LiveAttributionProbe.publishedHost(pidfile: pidfile), getpid())
        var written = [timeval(tv_sec: 1000, tv_usec: 0), timeval(tv_sec: 1000, tv_usec: 0)]
        XCTAssertEqual(utimes(pidfile, &written), 0)
        XCTAssertNil(LiveAttributionProbe.publishedHost(pidfile: pidfile))
        for content in ["", "garbage", "0", "-5", "2147483647"] {
            try content.write(toFile: pidfile, atomically: false, encoding: .utf8)
            XCTAssertNil(LiveAttributionProbe.publishedHost(pidfile: pidfile), content)
        }
        XCTAssertNil(LiveAttributionProbe.publishedHost(pidfile: stateDir.appendingPathComponent("absent").path))
    }

    private var stateDir: URL!
    private var library: WindowLibrary!
    private var settingsModel: SettingsModel!

    override func setUp() async throws {
        try await super.setUp()
        await MainActor.run {
            stateDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("agterm-zmx-tests-\(UUID().uuidString)", isDirectory: true)
            library = WindowLibrary(directory: stateDir)
            settingsModel = SettingsModel(library: library, settingsStore: SettingsStore(directory: stateDir))
        }
    }

    override func tearDown() async throws {
        await MainActor.run {
            settingsModel = nil
            library = nil
            try? FileManager.default.removeItem(at: stateDir)
        }
        try await super.tearDown()
    }

    func testRemoteTreeRejectsAHostileHostWithoutRunningAnything() async {
        let runner = FakeRemoteRunner(result: RemoteCommandResult(status: 0, stdout: "", stderr: ""))
        let server = makeServer(list: "", remoteRunner: runner)

        let response = await server.remoteTree(host: "-oProxyCommand=touch /tmp/pwned")

        XCTAssertFalse(response.ok)
        XCTAssertTrue(runner.invocations.isEmpty, "a refused host must never reach a process")
    }

    func testAForwardedAttachBesidePlacesTheSessionAfterTheRowFromItsOwnHostUnselected() async throws {
        let store = try XCTUnwrap(library.activeStore)
        let workspace = try XCTUnwrap(store.currentWorkspaceID)
        let spawner = try XCTUnwrap(store.addSession(toWorkspace: workspace, cwd: NSHomeDirectory(), remoteHost: "buildbox"))
        let after = try XCTUnwrap(store.addSession(toWorkspace: workspace, cwd: NSHomeDirectory()))
        let spawnerRemote = UUID().uuidString
        let origin = RemoteBinding.Origin(host: "buildbox", endpoint: ControlZmxEndpoint(executable: "/opt/zmx", socketDirectory: "/tmp/z"),
                                          sessionName: "spawner")
        store.bindRemote(RemoteBinding(remoteSessionID: spawnerRemote, daemonsByLocalPane: [:], presentationVersion: 1, origin: origin),
                         forSession: spawner.id)
        let selected = store.selectedSessionID
        let attached = UUID().uuidString
        let projection = Self.projection.replacingOccurrences(of: #""id":"s1""#, with: #""id":"\#(attached)""#)
        let runner = FakeRemoteRunner(result: RemoteCommandResult(status: 0, stdout: projection, stderr: ""))
        let server = makeServer(list: "", remoteRunner: runner)
        let request = ControlRequest(cmd: .zmxAttach, target: spawnerRemote, args: ControlArgs(host: "elsewhere", attach: attached))

        let response = await server.runForwarded(request, forSession: spawner.id)

        XCTAssertTrue(response.ok, response.error ?? "")
        XCTAssertEqual(response.result?.id, attached)
        XCTAssertEqual(runner.invocations, [try RemoteSession.treeCommand(host: "buildbox")])
        let sessions = try XCTUnwrap(store.workspaces.first { $0.id == workspace }).sessions
        let index = try XCTUnwrap(sessions.firstIndex { $0.id == spawner.id })
        XCTAssertEqual(sessions[index + 1].remotePresentation?.binding.remoteSessionID, attached)
        XCTAssertEqual(sessions[index + 1].remoteHost, "buildbox")
        XCTAssertEqual(sessions[index + 2].id, after.id)
        XCTAssertEqual(store.selectedSessionID, selected)

        let again = await server.runForwarded(request, forSession: spawner.id)
        XCTAssertEqual(again.error, "session \(attached) already has a row here")
    }

    func testNewOnAHostCreatesThereThenAttachesThatSession() async throws {
        let store = try XCTUnwrap(library.activeStore)
        let before = store.workspaces.flatMap(\.sessions).count
        let created = RemoteCommandResult(status: 0, stdout: #"{"ok":true,"result":{"id":"s1"}}"#, stderr: "")
        let runner = FakeRemoteRunner(results: [created, RemoteCommandResult(status: 0, stdout: Self.projection, stderr: "")])
        let server = makeServer(list: "", remoteRunner: runner)

        let dispatched = await ControlDispatcher(actions: server).dispatch(ControlRequest(cmd: .zmxNew,
            args: ControlArgs(name: "build", cwd: "/repo", host: "buildbox", command: "make")))

        let response = try XCTUnwrap(dispatched)
        XCTAssertTrue(response.ok, "\(String(describing: response.error))")
        XCTAssertEqual(runner.invocations.count, 2)
        XCTAssertEqual(runner.invocations, [
            try RemoteSession.newCommand(host: "buildbox", options: ControlZmxNewOptions(name: "build", command: "make", cwd: "/repo")),
            try RemoteSession.treeCommand(host: "buildbox"),
        ])
        let sessions = store.workspaces.flatMap(\.sessions)
        XCTAssertEqual(sessions.count, before + 1)
        let row = try XCTUnwrap(sessions.first { $0.id.uuidString == response.result?.id })
        XCTAssertEqual(row.remoteHost, "buildbox")
        XCTAssertEqual(row.customName, "build")
    }

    func testAFarRefusalOfNewIsReturnedAsItCameAndCreatesNoRow() async throws {
        let store = try XCTUnwrap(library.activeStore)
        let before = store.workspaces.flatMap(\.sessions).count
        let refusal = #"{"ok":false,"error":"zmx.new is not available here"}"#
        let runner = FakeRemoteRunner(result: RemoteCommandResult(status: 1, stdout: refusal, stderr: ""))
        let server = makeServer(list: "", remoteRunner: runner)

        let response = await server.createRemoteSession(host: "buildbox", options: ControlZmxNewOptions(name: "t"), window: nil)

        XCTAssertFalse(response.ok)
        XCTAssertEqual(response.error, "zmx.new is not available here")
        XCTAssertEqual(runner.invocations.count, 1, "no attach after a refusal")
        XCTAssertEqual(store.workspaces.flatMap(\.sessions).count, before)
    }

    func testAnAttachIntoABackgroundWindowIsTheBooksToSaveWhenItReturns() async throws {
        let front = try XCTUnwrap(library.activeWindowID)
        let destination = library.newWindow(name: "other").id
        _ = try XCTUnwrap(library.loadStore(for: destination))
        library.frontmostWindowID = front
        let runner = FakeRemoteRunner(result: RemoteCommandResult(status: 0, stdout: Self.splitProjection, stderr: ""))
        let server = makeServer(list: "", remoteRunner: runner)

        let dispatched = await ControlDispatcher(actions: server).dispatch(ControlRequest(cmd: .zmxAttach, target: "s1",
            args: ControlArgs(host: "buildbox", window: destination.uuidString)))

        let id = try XCTUnwrap(dispatched?.result?.id)
        // a terminal row is RemoteRowBook's, so the window snapshot leaves it out and the book records it
        let saved = PersistenceStore(directory: stateDir.appendingPathComponent("windows"), fileName: "\(destination.uuidString).json").load()
        XCTAssertTrue(saved.workspaces.flatMap { $0.attached ?? [] }.isEmpty)
        let record = try XCTUnwrap(RemoteRowBook.records(from: library, previous: []).first { $0.windowID == destination })
        XCTAssertEqual(record.host, "buildbox")
        XCTAssertEqual(record.daemonsByPane.count, 2)
        XCTAssertNotNil(library.store(for: destination)?.session(withID: try XCTUnwrap(UUID(uuidString: id))))
    }

    func testAttachResolvesTheRemoteAgainRatherThanTrustingTheCaller() async {
        // the daemon has gone since the picker listed it, so the far side's own eligibility walk no longer
        // offers the session at all; attaching would CREATE the daemon and hand back a fresh shell
        // wearing the session's name
        let vanished = """
        {"ok":true,"result":{"remote":{\
        "endpoint":{"executable":"/Applications/agterm.app/zmx","socketDirectory":"/tmp/agterm-zmx-abc"},\
        "sessions":[]}}}
        """
        let runner = FakeRemoteRunner(result: RemoteCommandResult(status: 0, stdout: vanished, stderr: ""))
        let server = makeServer(list: "", remoteRunner: runner)
        let store = library.activeStore

        let response = await server.attachRemoteSession(host: "buildbox", session: "s1")

        XCTAssertFalse(response.ok)
        XCTAssertEqual(response.error, "no attachable session s1 on buildbox")
        XCTAssertEqual(runner.invocations.count, 1, "it re-reads before touching the model")
        XCTAssertNil(store?.workspaces.flatMap(\.sessions).first { $0.remoteHost != nil },
                     "a refused attach must leave no half-built row")
    }

    func testAnAttachUnderAParentJoinsThatRowInItsWorkspace() async throws {
        let server = makeServer(list: "", remoteRunner: FakeRemoteRunner(result: Self.headlessProjection))
        let store = try XCTUnwrap(library.activeStore)
        let parent = try await attachedRow(server, "s1")
        let home = try XCTUnwrap(store.workspace(forSession: parent)?.id)
        _ = store.addWorkspace(name: "other")

        let reply = await server.attachRemoteSession(host: "buildbox", session: "c1", parent: parent.uuidString)

        XCTAssertTrue(reply.ok, reply.error ?? "")
        XCTAssertEqual(reply.result?.parent, parent.uuidString)
        let companion = try XCTUnwrap(reply.result?.id.flatMap(UUID.init(uuidString:)))
        XCTAssertEqual(store.session(withID: companion)?.parentID, parent)
        XCTAssertEqual(store.workspace(forSession: companion)?.id, home)
    }

    func testAnAttachUnderAParentLeavesTheSessionsTopLevelRowInPlace() async throws {
        let server = makeServer(list: "", remoteRunner: FakeRemoteRunner(result: Self.headlessProjection))
        let store = try XCTUnwrap(library.activeStore)
        let old = try await attachedRow(server, "c1")
        let parent = try await attachedRow(server, "s1")

        let reply = await server.attachRemoteSession(host: "buildbox", session: "c1", parent: parent.uuidString)

        XCTAssertTrue(reply.ok, reply.error ?? "")
        let rows = store.workspaces.flatMap(\.sessions).filter { $0.remotePresentation?.binding.remoteSessionID == "c1" }
        XCTAssertEqual(rows.count, 2)
        XCTAssertNil(store.session(withID: old)?.parentID)
        XCTAssertEqual(rows.first { $0.id != old }?.parentID, parent)
    }

    func testAnAttachUnderACompanionLandsUnderItsParent() async throws {
        let server = makeServer(list: "", remoteRunner: FakeRemoteRunner(result: Self.groupProjection))
        let parent = try await attachedRow(server, "s1")
        let companion = try await attachedRow(server, "c1")

        let reply = await server.attachRemoteSession(host: "buildbox", session: "c1", parent: companion.uuidString)

        XCTAssertTrue(reply.ok, reply.error ?? "")
        XCTAssertEqual(reply.result?.parent, parent.uuidString)
    }

    func testAnAttachUnderAParentInABackgroundWindowLandsThere() async throws {
        let front = try XCTUnwrap(library.activeWindowID)
        let server = makeServer(list: "", remoteRunner: FakeRemoteRunner(result: Self.headlessProjection))
        let other = library.newWindow(name: "other").id
        let otherStore = try XCTUnwrap(library.loadStore(for: other))
        let workspace = try XCTUnwrap(otherStore.currentWorkspaceID)
        let parent = try XCTUnwrap(otherStore.addSession(toWorkspace: workspace, cwd: NSHomeDirectory(), remoteHost: "buildbox"))
        otherStore.bindRemote(RemoteBinding(remoteSessionID: "s1", daemonsByLocalPane: [:], presentationVersion: nil,
                                            origin: RemoteBinding.Origin(host: "buildbox", endpoint: Self.endpoint, sessionName: "build")),
                              forSession: parent.id)
        library.frontmostWindowID = front

        let reply = await server.attachRemoteSession(host: "buildbox", session: "c1", parent: parent.id.uuidString)

        XCTAssertTrue(reply.ok, reply.error ?? "")
        let companion = try XCTUnwrap(reply.result?.id.flatMap(UUID.init(uuidString:)))
        XCTAssertEqual(otherStore.session(withID: companion)?.parentID, parent.id)
    }

    func testAnAttachUnderAParentFollowsAParentMovedToAnotherWindowDuringDiscovery() async throws {
        let front = try XCTUnwrap(library.activeWindowID)
        let parent = try await attachedRow(makeServer(list: "", remoteRunner: FakeRemoteRunner(result: Self.headlessProjection)), "s1")
        let library = self.library!
        let runner = FakeRemoteRunner(result: Self.headlessProjection, beforeReturn: {
            _ = library.transferSessions([parent], from: front, to: .new, workspace: .none)
        })
        let server = makeServer(list: "", remoteRunner: runner)

        let reply = await server.attachRemoteSession(host: "buildbox", session: "c1", parent: parent.uuidString)

        XCTAssertTrue(reply.ok, reply.error ?? "")
        let companion = try XCTUnwrap(reply.result?.id.flatMap(UUID.init(uuidString:)))
        let moved = try XCTUnwrap(library.store(forSession: parent))
        XCTAssertFalse(moved === library.loadStore(for: front))
        XCTAssertEqual(moved.session(withID: companion)?.parentID, parent)
        XCTAssertEqual(moved.workspace(forSession: companion)?.id, moved.workspace(forSession: parent)?.id)
    }

    func testAnAttachUnderAParentRefusesARowItCannotJoin() async throws {
        let server = makeServer(list: "", remoteRunner: FakeRemoteRunner(result: Self.headlessProjection))
        let store = try XCTUnwrap(library.activeStore)
        let workspace = try XCTUnwrap(store.currentWorkspaceID)
        let local = try XCTUnwrap(store.addSession(toWorkspace: workspace, cwd: NSHomeDirectory()))
        let elsewhere = ControlZmxEndpoint(executable: "/Applications/agterm.app/zmx", socketDirectory: "/tmp/agterm-zmx-other")
        var foreign: [String: UUID] = [:]
        for (host, endpoint) in [("otherbox", Self.endpoint), ("buildbox", elsewhere)] {
            let row = try XCTUnwrap(store.addSession(toWorkspace: workspace, cwd: NSHomeDirectory(), remoteHost: host))
            store.bindRemote(RemoteBinding(remoteSessionID: "s1", daemonsByLocalPane: [:], presentationVersion: nil,
                                           origin: RemoteBinding.Origin(host: host, endpoint: endpoint, sessionName: "build")),
                             forSession: row.id)
            foreign[host] = row.id
        }
        let parent = try await attachedRow(server, "s1")
        let page = try XCTUnwrap(store.addSession(toWorkspace: workspace, cwd: NSHomeDirectory(), remoteHost: "buildbox",
                                                  parentID: parent, content: .page))
        let cases: [(UUID, String)] = [
            (local.id, "is not a remote row of buildbox"),
            (try XCTUnwrap(foreign["otherbox"]), "is not a remote row of buildbox"),
            (try XCTUnwrap(foreign["buildbox"]), "shows another zmx endpoint on buildbox"),
            (page.id, "is a page companion, not a terminal row"),
        ]
        for (row, refusal) in cases {
            let reply = await server.attachRemoteSession(host: "buildbox", session: "c1", parent: row.uuidString)

            XCTAssertFalse(reply.ok)
            XCTAssertEqual(reply.error, "\(row.uuidString) \(refusal)")
        }
    }

    func testAnAttachUnderAParentRefusesAPageOrAnotherParentsCompanion() async throws {
        let page = Self.headlessProjection.stdout.replacingOccurrences(of: #""id":"c1","#, with: #""id":"c1","content":"page","#)
        let runner = FakeRemoteRunner(results: [Self.groupProjection, RemoteCommandResult(status: 0, stdout: page, stderr: ""),
                                                Self.groupProjection])
        let server = makeServer(list: "", remoteRunner: runner)
        let store = try XCTUnwrap(library.activeStore)
        _ = try await attachedRow(server, "s1")
        let workspace = try XCTUnwrap(store.currentWorkspaceID)
        let stranger = try XCTUnwrap(store.addSession(toWorkspace: workspace, cwd: NSHomeDirectory(), remoteHost: "buildbox"))
        store.bindRemote(RemoteBinding(remoteSessionID: "s9", daemonsByLocalPane: [:], presentationVersion: nil,
                                       origin: RemoteBinding.Origin(host: "buildbox", endpoint: Self.endpoint, sessionName: "other")),
                         forSession: stranger.id)

        let pageReply = await server.attachRemoteSession(host: "buildbox", session: "c1", parent: stranger.id.uuidString)
        let companionReply = await server.attachRemoteSession(host: "buildbox", session: "c1", parent: stranger.id.uuidString)

        XCTAssertEqual(pageReply.error, "c1 is a page; --parent attaches a terminal session")
        XCTAssertEqual(companionReply.error, "c1 is a companion of another session on buildbox")
    }

    func testAForwardedAttachBesideRefusesAParent() async throws {
        let store = try XCTUnwrap(library.activeStore)
        let workspace = try XCTUnwrap(store.currentWorkspaceID)
        let spawner = try XCTUnwrap(store.addSession(toWorkspace: workspace, cwd: NSHomeDirectory(), remoteHost: "buildbox"))
        store.bindRemote(RemoteBinding(remoteSessionID: "sp", daemonsByLocalPane: [:], presentationVersion: 1,
                                       origin: RemoteBinding.Origin(host: "buildbox", endpoint: Self.endpoint, sessionName: "spawner")),
                         forSession: spawner.id)
        let runner = FakeRemoteRunner(result: RemoteCommandResult(status: 0, stdout: Self.projection, stderr: ""))
        let server = makeServer(list: "", remoteRunner: runner)
        let request = ControlRequest(cmd: .zmxAttach, target: "sp", args: ControlArgs(host: "elsewhere", attach: "s1", parent: "row"))

        let response = await server.runForwarded(request, forSession: spawner.id)

        XCTAssertFalse(response.ok)
        XCTAssertTrue(response.error?.contains("--beside takes no --parent") == true, response.error ?? "")
        XCTAssertTrue(runner.invocations.isEmpty)
    }

    func testAttachRecordsWhichLocalPaneStandsForEachOfTheOriginsPanes() async throws {
        let advertising = Self.splitProjection.replacingOccurrences(of: #"{"remote":{"#,
                                                                    with: #"{"remote":{"presentation":1,"#)
        let runner = FakeRemoteRunner(result: RemoteCommandResult(status: 0, stdout: advertising, stderr: ""))
        let server = makeServer(list: "", remoteRunner: runner)
        let transport = RecordingTransport()
        server.remoteTransport = transport
        let store = try XCTUnwrap(library.activeStore)

        let response = await server.attachRemoteSession(host: "buildbox", session: "s1")

        XCTAssertTrue(response.ok)
        let created = try XCTUnwrap(store.workspaces.flatMap(\.sessions).first { $0.remoteHost != nil })
        XCTAssertEqual(transport.launches.count, 1, "the attach opens the presentation stream itself")
        XCTAssertEqual(transport.launches.first?.prefix(2), ["ssh", "-T"])
        let state = try XCTUnwrap(created.remotePresentation)
        let remoteLeft = try XCTUnwrap(UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1"))
        let remoteRight = try XCTUnwrap(UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa2"))
        XCTAssertEqual(state.binding.remoteSessionID, "s1")
        XCTAssertEqual(state.binding.localPane(forRemote: remoteLeft), created.paneIdentity)
        XCTAssertEqual(state.binding.localPane(forRemote: remoteRight), created.splitPaneIdentity)
        XCTAssertNotNil(created.splitPaneIdentity)
        XCTAssertEqual(state.connection, .connecting)
        XCTAssertFalse(state.binding.originHeadless)
    }

    // MARK: - zmx.new --workspace and the "+" button

    private static let createdS1 = RemoteCommandResult(status: 0, stdout: #"{"ok":true,"result":{"id":"s1"}}"#, stderr: "")

    private func newThenTree(beforeReturn: (@MainActor @Sendable () -> Void)? = nil) -> FakeRemoteRunner {
        FakeRemoteRunner(results: [Self.createdS1, RemoteCommandResult(status: 0, stdout: Self.projection, stderr: "")],
                         beforeReturn: beforeReturn)
    }

    private func zmxNew(_ server: ControlServer, workspace: String, window: String? = nil) async throws -> ControlResponse {
        var args = ControlArgs(host: "buildbox", window: window)
        args.workspace = workspace
        let response = await ControlDispatcher(actions: server).dispatch(ControlRequest(cmd: .zmxNew, args: args))
        return try XCTUnwrap(response)
    }

    func testNewWithAWorkspaceAppendsTheRowThere() async throws {
        let store = try XCTUnwrap(library.activeStore)
        let target = store.addWorkspace(name: "target")
        let existing = try XCTUnwrap(store.addSession(toWorkspace: target.id, cwd: "/tmp", select: false))
        _ = store.addWorkspace(name: "current")
        XCTAssertNotEqual(store.currentWorkspaceID, target.id)
        let server = makeServer(list: "", remoteRunner: newThenTree())

        let response = try await zmxNew(server, workspace: String(target.id.uuidString.prefix(8)))

        XCTAssertTrue(response.ok, "\(String(describing: response.error))")
        let sessions = try XCTUnwrap(store.workspaces.first { $0.id == target.id }?.sessions)
        XCTAssertEqual(sessions.map(\.id), [existing.id, try XCTUnwrap(UUID(uuidString: response.result?.id ?? ""))])
        XCTAssertEqual(sessions.last?.remoteHost, "buildbox")
    }

    func testNewWithAnUnknownWorkspaceRunsNoSsh() async throws {
        let runner = newThenTree()
        let server = makeServer(list: "", remoteRunner: runner)

        let response = try await zmxNew(server, workspace: "nope")

        XCTAssertFalse(response.ok)
        XCTAssertEqual(response.error, "no such workspace: nope")
        XCTAssertEqual(runner.invocations.count, 0)
    }

    func testNewWithAWorkspaceKeepsItsWindowWhenAnotherComesForward() async throws {
        let front = try XCTUnwrap(library.activeWindowID)
        let frontStore = try XCTUnwrap(library.activeStore)
        let workspace = try XCTUnwrap(frontStore.currentWorkspaceID)
        let other = library.newWindow(name: "other").id
        let otherStore = try XCTUnwrap(library.loadStore(for: other))
        library.frontmostWindowID = front
        let server = makeServer(list: "", remoteRunner: newThenTree(beforeReturn: { self.library.frontmostWindowID = other }))

        let response = try await zmxNew(server, workspace: "active")

        XCTAssertTrue(response.ok, "\(String(describing: response.error))")
        XCTAssertEqual(frontStore.workspaces.first { $0.id == workspace }?.sessions.last?.remoteHost, "buildbox")
        XCTAssertNil(otherStore.workspaces.flatMap(\.sessions).first { $0.remoteHost != nil })
    }

    func testButtonCreateNamesTheFarSessionWhenItsWorkspaceWentDuringTheRoundTrip() async throws {
        let store = try XCTUnwrap(library.activeStore)
        let target = store.addWorkspace(name: "going")
        let server = makeServer(list: "", remoteRunner: newThenTree(beforeReturn: { store.removeWorkspace(target.id) }))

        let outcome = await server.createRemoteSessionForButton(host: "buildbox", workspace: target.id, in: store,
                                                                  selectionAtClick: store.selectedSessionID)

        guard case .createdNotAttached(let remoteID, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(remoteID, "s1")
        XCTAssertNil(store.workspaces.flatMap(\.sessions).first { $0.remoteHost != nil })
    }

    func testButtonCreateNamesTheFarSessionWhenDiscoveryLosesIt() async throws {
        let store = try XCTUnwrap(library.activeStore)
        let workspace = try XCTUnwrap(store.currentWorkspaceID)
        let elsewhere = Self.projection.replacingOccurrences(of: #""id":"s1""#, with: #""id":"s9""#)
        let runner = FakeRemoteRunner(results: [Self.createdS1, RemoteCommandResult(status: 0, stdout: elsewhere, stderr: "")])
        let server = makeServer(list: "", remoteRunner: runner)

        let outcome = await server.createRemoteSessionForButton(host: "buildbox", workspace: workspace, in: store,
                                                                  selectionAtClick: store.selectedSessionID)

        guard case .createdNotAttached(let remoteID, let error) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(remoteID, "s1")
        XCTAssertEqual(error, "no attachable session s1 on buildbox")
        XCTAssertNil(store.workspaces.flatMap(\.sessions).first { $0.remoteHost != nil })
    }

    func testButtonCreatePlacesAfterTheSelectionAndSelectsWhenNothingMoved() async throws {
        settingsModel.setNewSessionPlacement(AppSettings.NewSessionPlacement.afterCurrent.rawValue)
        let store = try XCTUnwrap(library.activeStore)
        let workspace = try XCTUnwrap(store.currentWorkspaceID)
        let first = try XCTUnwrap(store.workspaces.first { $0.id == workspace }?.sessions.first)
        _ = store.addSession(toWorkspace: workspace, cwd: "/tmp", select: false)
        store.selectSession(first.id)
        let server = makeServer(list: "", remoteRunner: newThenTree())

        let outcome = await server.createRemoteSessionForButton(host: "buildbox", workspace: workspace, in: store,
                                                                  selectionAtClick: store.selectedSessionID)

        guard case .attached(let row) = outcome else { return XCTFail("\(outcome)") }
        let sessions = try XCTUnwrap(store.workspaces.first { $0.id == workspace }?.sessions)
        XCTAssertEqual(sessions.firstIndex { $0.id == row.id }, 1)
        XCTAssertEqual(store.selectedSessionID, row.id)
    }

    func testButtonCreateAfterTheSelectionMovedInsertsUnselectedAndLeavesFocus() async throws {
        settingsModel.setNewSessionPlacement(AppSettings.NewSessionPlacement.afterCurrent.rawValue)
        let store = try XCTUnwrap(library.activeStore)
        let workspace = try XCTUnwrap(store.currentWorkspaceID)
        let first = try XCTUnwrap(store.workspaces.first { $0.id == workspace }?.sessions.first)
        let second = try XCTUnwrap(store.addSession(toWorkspace: workspace, cwd: "/tmp", select: false))
        store.selectSession(first.id)
        // `NSWindow` defaults isReleasedWhenClosed to true; see the hosted-test rule in ui-tests.md.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }
        let kept = GhosttySurfaceView(workingDirectory: NSTemporaryDirectory())
        let stray = GhosttySurfaceView(workingDirectory: NSTemporaryDirectory())
        window.contentView?.addSubview(kept)
        window.contentView?.addSubview(stray)
        second.surface = kept
        let server = makeServer(list: "", remoteRunner: newThenTree(beforeReturn: {
            store.selectSession(second.id)
            window.makeFirstResponder(kept)
        }))

        let outcome = await server.createRemoteSessionForButton(host: "buildbox", workspace: workspace, in: store,
                                                                  selectionAtClick: store.selectedSessionID)

        guard case .attached(let row) = outcome else { return XCTFail("\(outcome)") }
        let sessions = try XCTUnwrap(store.workspaces.first { $0.id == workspace }?.sessions)
        XCTAssertEqual(sessions.firstIndex { $0.id == row.id }, 2, "after the selection read at insert time")
        XCTAssertEqual(store.selectedSessionID, second.id)
        row.surface = stray
        for _ in 0..<20 { try? await Task.sleep(nanoseconds: 30_000_000) }
        XCTAssertTrue(window.firstResponder === kept)
    }

    func testButtonCreateComparesAgainstTheSelectionAtTheClick() async throws {
        let store = try XCTUnwrap(library.activeStore)
        let workspace = try XCTUnwrap(store.currentWorkspaceID)
        let first = try XCTUnwrap(store.selectedSessionID)
        let second = try XCTUnwrap(store.addSession(toWorkspace: workspace, cwd: "/tmp", select: false))
        store.selectSession(second.id)
        let server = makeServer(list: "", remoteRunner: newThenTree())

        let outcome = await server.createRemoteSessionForButton(host: "buildbox", workspace: workspace, in: store,
                                                                selectionAtClick: first)

        guard case .attached = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(store.selectedSessionID, second.id)
    }

    func testButtonCreateWhileAPaletteHoldsTheSelectionInsertsUnselected() async throws {
        let store = try XCTUnwrap(library.activeStore)
        let workspace = try XCTUnwrap(store.currentWorkspaceID)
        let selected = try XCTUnwrap(store.selectedSessionID)
        store.suppressAutoFollow()
        defer { store.resumeAutoFollow() }
        let server = makeServer(list: "", remoteRunner: newThenTree())

        let outcome = await server.createRemoteSessionForButton(host: "buildbox", workspace: workspace, in: store,
                                                                selectionAtClick: selected)

        guard case .attached = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(store.selectedSessionID, selected)
    }

    func testButtonCreateForAWorkspaceAlreadyGoneRunsNoSsh() async throws {
        let store = try XCTUnwrap(library.activeStore)
        let gone = store.addWorkspace(name: "gone")
        store.removeWorkspace(gone.id)
        let runner = newThenTree()
        let server = makeServer(list: "", remoteRunner: runner)

        let outcome = await server.createRemoteSessionForButton(host: "buildbox", workspace: gone.id, in: store,
                                                                selectionAtClick: store.selectedSessionID)

        guard case .refused(let error) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(error, "the workspace is gone")
        XCTAssertEqual(runner.invocations.count, 0)
    }

    func testListReportsTheSocketDirectoryTheClientIsUsing() throws {
        let response = makeServer(list: "").listZmxDaemons()

        let inventory = try XCTUnwrap(response.result?.zmx)
        XCTAssertEqual(inventory.socketDirectory, "/tmp/zmx-dir")
    }

    func testACandidateThatGainsAClientBeforeTheKillIsDropped() throws {
        let orphan = "agterm-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        var listings = 0
        let server = makeServer(runner: { invocation in
            guard invocation.arguments.first == "list" else {
                XCTFail("a revalidated-away candidate must never be killed")
                return ""
            }
            listings += 1
            // someone attached between the two listings, which is the window zmx cannot close for us
            return "name=\(orphan)\tpid=2\tclients=\(listings == 1 ? 0 : 1)\tcreated=1"
        })

        let response = server.pruneZmxDaemons()

        XCTAssertTrue(response.ok)
        XCTAssertEqual(response.result?.affected, 0)
        XCTAssertEqual(response.result?.text, "no orphan daemons left to prune")
    }

    func testPruneSpareASoftClosedPaneAndAnUnreadableRowWhileTakingTheOrphan() throws {
        let store = try XCTUnwrap(library.store(for: library.windows[0].id))
        let pending = try XCTUnwrap(store.workspaces.first?.sessions.first)
        XCTAssertTrue(store.softCloseSession(pending.id), "precondition: a live undo window")

        let orphan = "agterm-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let unreadable = "agterm-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        var killed: [String] = []
        let server = makeServer(runner: { invocation in
            guard invocation.arguments.first == "list" else {
                killed.append(invocation.arguments[1])
                return "killed session \(invocation.arguments[1])\n"
            }
            return """
            name=\(ZmxSupport.daemonName(for: pending.paneIdentity))\tpid=1\tclients=0\tcreated=1
            name=\(orphan)\tpid=2\tclients=0\tcreated=1
            name=\(unreadable)\terr=Timeout\tstatus=unreachable
            """
        })

        let response = server.pruneZmxDaemons()

        XCTAssertTrue(response.ok)
        XCTAssertEqual(killed, [orphan],
                       "a soft-closed pane still owns its daemon, and an unreadable row is not an orphan")
        XCTAssertEqual(response.result?.affected, 1)
    }

    func testKillingAnAttachedPrimaryPromotesItsSplitAndSuppressesTheQueuedCallback() throws {
        let store = try XCTUnwrap(library.store(for: library.windows[0].id))
        let session = try XCTUnwrap(store.workspaces.first?.sessions.first)
        store.setSplitVisibility(session.id, shown: true)
        let splitIdentity = try XCTUnwrap(session.splitPaneIdentity)
        // reconcile cannot tell a promotion from a split's own exit, so only this path rewrites the cell
        let dashboard = DashboardController()
        dashboard.open(members: [DashboardMember(session: session.id, surface: .split)])
        DashboardControllerRegistry.shared.register(library.windows[0].id, controller: dashboard)
        defer { DashboardControllerRegistry.shared.unregister(library.windows[0].id) }
        let primary = attachSurface(to: session, pane: .left)
        session.splitSurface = GhosttySurfaceView(workingDirectory: "/tmp", backedByZmx: true)

        var killed: [[String]] = []
        let server = makeServer(runner: { invocation in
            guard invocation.arguments.first == "list" else {
                killed.append(invocation.arguments)
                return "killed session \(invocation.arguments[1])\n"
            }
            return "name=\(ZmxSupport.daemonName(for: session.paneIdentity))\tpid=1\tclients=1\tcreated=1"
        })

        let response = server.killZmxDaemon(target: session.id.uuidString, window: nil, pane: .left)

        XCTAssertTrue(response.ok, response.error ?? "")
        XCTAssertEqual(response.result?.pane, "left")
        XCTAssertFalse(session.hasSplit, "the survivor is promoted into the primary slot")
        XCTAssertEqual(session.paneIdentity, splitIdentity, "the survivor's identity moves up with it")
        XCTAssertEqual(killed.count, 1, "the promoted survivor's daemon must not be finalized too")
        // the follow-ups a store-only transition would have skipped
        let promoted = try XCTUnwrap(session.surface as? GhosttySurfaceView)
        XCTAssertNotNil(promoted.onFontSizeChange,
                        "the survivor is the sole pane now and must persist its own font size")
        XCTAssertFalse(promoted.isSplitPane, "promoteToPrimaryPane clears its split role")
        XCTAssertEqual(dashboard.members, [DashboardMember(session: session.id, surface: .primary)],
                       "the dashboard cell watching :right follows the survivor into the primary slot")

        primary.handleProcessExit()
        XCTAssertEqual(store.workspaces.first?.sessions.count, 1,
                       "the queued callback must be a no-op after the kill already ran the transition")
    }

    func testAFallbackPaneIsNeverClosedByKillingThePreservedDaemon() throws {
        let store = try XCTUnwrap(library.store(for: library.windows[0].id))
        let session = try XCTUnwrap(store.workspaces.first?.sessions.first)
        // requested-live that fell back: the launch reap PRESERVES the claimed daemon while the pane comes
        // up as a plain shell, so this surface never attached to the daemon the command destroys
        let fresh = GhosttySurfaceView(workingDirectory: "/tmp", backedByZmx: false)
        session.surface = fresh

        let server = makeServer(runner: { invocation in
            invocation.arguments.first == "list"
                ? "name=\(ZmxSupport.daemonName(for: session.paneIdentity))\tpid=1\tclients=0\tcreated=1"
                : "killed session \(invocation.arguments[1])\n"
        })

        XCTAssertTrue(server.killZmxDaemon(target: session.id.uuidString, window: nil, pane: .left).ok)

        XCTAssertEqual(store.workspaces.first?.sessions.count, 1, "a pane that never attached must survive")
        XCTAssertTrue(session.surface === fresh, "and keep the shell it actually has")
    }

    func testAnExplicitWindowScopesTheTargetToThatWindow() throws {
        let first = try XCTUnwrap(library.store(for: library.windows[0].id))
        let firstSession = try XCTUnwrap(first.workspaces.first?.sessions.first)
        let other = library.newWindow(name: "second")
        let second = try XCTUnwrap(library.store(for: other.id))
        let secondSession = try XCTUnwrap(second.workspaces.first?.sessions.first)

        let server = makeServer(runner: { invocation in
            invocation.arguments.first == "list"
                ? """
                  name=\(ZmxSupport.daemonName(for: firstSession.paneIdentity))\tpid=1\tclients=0\tcreated=1
                  name=\(ZmxSupport.daemonName(for: secondSession.paneIdentity))\tpid=2\tclients=0\tcreated=1
                  """
                : "killed session \(invocation.arguments[1])\n"
        })

        let wrongWindow = server.killZmxDaemon(target: secondSession.id.uuidString,
                                               window: library.windows[0].id.uuidString, pane: .left)
        XCTAssertFalse(wrongWindow.ok, "an explicit window must not be ignored for an exact id elsewhere")

        let unknown = server.killZmxDaemon(target: firstSession.id.uuidString, window: "nope", pane: .left)
        XCTAssertFalse(unknown.ok)
        XCTAssertEqual(unknown.error, "no such window: nope")

        XCTAssertTrue(server.killZmxDaemon(target: secondSession.id.uuidString,
                                           window: other.id.uuidString, pane: .left).ok)
    }

    func testKillRefusesToCloseAPaneZmxDidNotConfirmKilling() throws {
        let store = try XCTUnwrap(library.store(for: library.windows[0].id))
        let session = try XCTUnwrap(store.workspaces.first?.sessions.first)
        let daemon = ZmxSupport.daemonName(for: session.paneIdentity)
        let view = attachSurface(to: session, pane: .left)

        // zmx exits ZERO here: it could not reach the daemon and only unlinked the socket, so the process
        // may still be running. Closing the pane on that would strand it unreachable by name.
        let server = makeServer(runner: { invocation in
            invocation.arguments.first == "list"
                ? "name=\(daemon)\tpid=1\tclients=1\tcreated=1"
                : "cleaned up stale session \(daemon)\n"
        })

        let response = server.killZmxDaemon(target: session.id.uuidString, window: nil, pane: .left)

        XCTAssertFalse(response.ok, "an unconfirmed kill must not report success")
        XCTAssertEqual(response.error, "\(daemon) did not confirm the kill; zmx cleaned up a stale socket "
            + "and the daemon may still be running")
        XCTAssertEqual(store.workspaces.first?.sessions.count, 1, "the pane stays until the kill is confirmed")

        view.handleProcessExit()
        XCTAssertTrue(store.workspaces.first?.sessions.isEmpty ?? false,
                      "and its own exit path is still armed")
    }

    /// A zmx-backed surface for a pane, so the kill path sees a client of the daemon it destroys.
    @discardableResult
    private func attachSurface(to session: Session, pane: ZmxPaneRole) -> GhosttySurfaceView {
        let view = GhosttySurfaceView(workingDirectory: "/tmp", backedByZmx: true)
        view.session = session
        let sessionID = session.id
        let store = library.store(forSession: sessionID)
        view.onExit = { [weak view] in
            guard let view, let store else { return }
            agtermApp.handlePaneExit(view, store: store, sessionID: sessionID, library: self.library)
        }
        if pane == .left { session.surface = view } else { session.splitSurface = view }
        return view
    }

    /// A client whose runner returns `list` output, or throws when it is nil.
    private func makeServer(list output: String?,
                            remoteRunner: (any RemoteCommandRunner)? = nil) -> ControlServer {
        makeServer(runner: { _ in
            guard let output else { throw ZmxClient.CommandError.timedOut }
            return output
        }, remoteRunner: remoteRunner)
    }

    private func makeServer(runner: @escaping ZmxClient.Runner,
                            remoteRunner: (any RemoteCommandRunner)? = nil) -> ControlServer {
        ControlServer(
            library: library, actions: AppActions(library: library), settingsModel: settingsModel,
            identity: AppIdentity(version: "9.9.9", commit: "testsha"),
            zmxClient: ZmxClient(executablePath: "/tmp/zmx", socketDirectory: "/tmp/zmx-dir", runner: runner),
            remoteRunner: remoteRunner,
            socketPath: stateDir.appendingPathComponent("control-\(UUID().uuidString).sock").path)
    }

    /// What the far side's own `zmx tree` prints: one document, one attachable session, and no `host` —
    /// it cannot know which name reached it, so the requesting app stamps that on afterwards.
    private static let projection = """
    {"ok":true,"result":{"remote":{\
    "endpoint":{"executable":"/Applications/agterm.app/zmx","socketDirectory":"/tmp/agterm-zmx-abc"},\
    "sessions":[{"id":"s1","name":"build","windowID":"w1","windowName":"main","workspaceID":"ws1",\
    "workspaceName":"work","cwd":"/repo",\
    "panes":[{"pane":"left","daemon":"agterm-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1"}]}]}}}
    """
    private static let endpoint = ControlZmxEndpoint(executable: "/Applications/agterm.app/zmx", socketDirectory: "/tmp/agterm-zmx-abc")

    /// The group projection as a headless origin reports it: no session names a parent.
    private static let headlessProjection = RemoteCommandResult(
        status: 0, stdout: groupProjection.stdout.replacingOccurrences(of: #""parent":"s1","#, with: ""), stderr: "")

    private func attachedRow(_ server: ControlServer, _ session: String) async throws -> UUID {
        let reply = await server.attachRemoteSession(host: "buildbox", session: session)
        XCTAssertTrue(reply.ok, reply.error ?? "")
        return try XCTUnwrap(reply.result?.id.flatMap(UUID.init(uuidString:)))
    }

    private static let groupProjection = RemoteCommandResult(status: 0, stdout: """
    {"ok":true,"result":{"remote":{\
    "endpoint":{"executable":"/Applications/agterm.app/zmx","socketDirectory":"/tmp/agterm-zmx-abc"},\
    "sessions":[{"id":"s1","name":"build","windowID":"w1","windowName":"main","workspaceID":"ws1",\
    "workspaceName":"work","cwd":"/repo","companions":[{"id":"c1","name":"logs"}],\
    "panes":[{"pane":"left","daemon":"agterm-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1"}]},\
    {"id":"c1","name":"logs","windowID":"w1","windowName":"main","workspaceID":"ws1",\
    "workspaceName":"work","cwd":"/repo","parent":"s1",\
    "panes":[{"pane":"left","daemon":"agterm-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2"}]}]}}}
    """, stderr: "")

    /// The same remote, whose session has a top/bottom split with both daemons live.
    private static let splitProjection = """
    {"ok":true,"result":{"remote":{\
    "endpoint":{"executable":"/Applications/agterm.app/zmx","socketDirectory":"/tmp/agterm-zmx-abc"},\
    "sessions":[{"id":"s1","name":"build","windowID":"w1","windowName":"main","workspaceID":"ws1",\
    "workspaceName":"work","cwd":"/repo","splitAxis":"horizontal",\
    "panes":[{"pane":"left","daemon":"agterm-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1"},\
    {"pane":"right","daemon":"agterm-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2"}]}]}}}
    """
}

/// Records what it was asked to run and answers with a canned result, so the remote commands are covered
/// without a second Mac.
private final class FakeRemoteRunner: RemoteCommandRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[String]] = []

    /// Answered in order; the last one repeats.
    private var results: [RemoteCommandResult]
    private let beforeReturn: (@MainActor @Sendable () -> Void)?
    var invocations: [[String]] { lock.withLock { recorded } }

    convenience init(result: RemoteCommandResult, beforeReturn: (@MainActor @Sendable () -> Void)? = nil) {
        self.init(results: [result], beforeReturn: beforeReturn)
    }

    init(results: [RemoteCommandResult], beforeReturn: (@MainActor @Sendable () -> Void)? = nil) {
        self.beforeReturn = beforeReturn
        self.results = results
    }

    func run(_ argv: [String], deadline _: TimeInterval) async -> RemoteCommandResult {
        let result = lock.withLock {
            recorded.append(argv)
            return results.count > 1 ? results.removeFirst() : results[0]
        }
        await beforeReturn?()
        return result
    }
}

@MainActor
private final class RecordingTransport: RemotePresentationTransport {
    final class Link: RemotePresentationLink {
        func send(_ line: Data) {}
        func stop() {}
    }

    var launches: [[String]] = []

    func open(_ argv: [String], onLine: @escaping @MainActor (Data) -> Void,
              onClose: @escaping @MainActor (String) -> Void) -> RemotePresentationLink {
        launches.append(argv)
        return Link()
    }
}

extension LiveAttributionProbe.Hosts {
    static func current(_ pid: pid_t) -> Self { .init(pids: ["current": pid], current: "current") }
}
