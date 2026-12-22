import ArgumentParser
import Foundation
import Testing

@testable import agtermCore
@testable import agtermctlKit

/// The requests the zmx group builds and the human output it renders. Nothing here talks to a socket:
/// the point is that the CLI cannot send a kill the server would have to refuse, and that a reader can
/// tell a closed window's resting state from a leak.
struct ZmxCommandsTests {
    private let socketDirectory = "/tmp/agterm-zmx-e37fc371e9dbafce"

    @Test func attachBesideTargetsTheRowAndCarriesTheSession() throws {
        let request = try Zmx.Attach.parse(["p4linux", "s1", "--beside", "row"]).makeRequest()
        #expect(request.target == "row")
        #expect(request.args?.attach == "s1")
        #expect(request.args?.host == "p4linux")
        #expect(try JSONDecoder().decode(ControlRequest.self, from: JSONEncoder().encode(request)) == request)
        #expect(throws: (any Error).self) { try Zmx.Attach.parse(["p4linux", "s1", "--beside", "row", "--window", "w"]) }
    }

    @Test func attachWithAParentTargetsTheRemoteSessionAndCarriesTheRow() throws {
        let request = try Zmx.Attach.parse(["p4linux", "s1", "--parent", "row"]).makeRequest()

        #expect(request.cmd == .zmxAttach)
        #expect(request.target == "s1")
        #expect(request.args == ControlArgs(host: "p4linux", parent: "row"))
    }

    @Test(arguments: [["--window", "w"], ["--beside", "b"], ["--companions"]])
    func attachRefusesAPlacementBesideAParent(_ extra: [String]) {
        #expect(throws: (any Error).self) { try Zmx.Attach.parse(["p4linux", "s1", "--parent", "row"] + extra) }
    }

    @Test func aParentlessOkReplyIsATooOldAppThatAttachedTopLevel() {
        let stale = ControlResponse(ok: true, result: ControlResult(id: "NEW"))
        let current = ControlResponse(ok: true, result: ControlResult(id: "NEW", parent: "ROW"))
        let refused = ControlResponse(ok: false, error: "no such session")

        #expect(Zmx.Attach.staleParentRefusal(stale) == "the running app is too old for --parent; attached NEW as a top-level row")
        #expect(Zmx.Attach.staleParentRefusal(current) == nil)
        #expect(Zmx.Attach.staleParentRefusal(refused) == nil)
    }

    @Test func attachHasNoTransportFlag() {
        #expect(throws: (any Error).self) { try Zmx.Attach.parse(["buildbox", "s1", "--transport", "ssh"]) }
    }

    @Test func killRefusesLocallyRatherThanSendingSomethingTheServerMustReject() throws {
        // parse runs validate, so a bad invocation never reaches the socket at all
        #expect(throws: (any Error).self) { try Zmx.Kill.parse(["--target", "abc", "--pane", "left"]) }
        #expect(throws: (any Error).self) {
            try Zmx.Kill.parse(["--target", "abc", "--pane", "scratch", "--force"])
        }
        // no --target at all: it must not default to the active session the way every other command does
        #expect(throws: (any Error).self) { try Zmx.Kill.parse(["--pane", "left", "--force"]) }
        #expect(throws: (any Error).self) {
            try Zmx.Kill.parse(["--target", "active", "--pane", "left", "--force"])
        }
        #expect(throws: (any Error).self) {
            try Zmx.Kill.parse(["--target", "abc", "--window", "active", "--pane", "left", "--force"])
        }
    }

    @Test func aClosedWindowsPaneReadsAsClosedRatherThanAsALeak() throws {
        let pane = UUID()
        let claim = ZmxPaneClaim(paneIdentity: pane, pane: .left, pendingClose: false, windowID: UUID(),
                                 windowName: "work", windowState: .closed, workspaceID: UUID(),
                                 workspaceName: "workspace 1", sessionID: UUID(), sessionName: "build")
        let result = ZmxInventory.join(
            observed: [ZmxSessionRecord(name: ZmxSupport.daemonName(for: pane), clients: 0, leaderPID: 1)],
            claims: [claim], inventoryComplete: true)
        let status = ControlRestoreStatus(configured: .live, requestedAtLaunch: .live, active: .live,
                                          unavailableReason: nil)

        let rendered = SocketClient.formatZmx(ControlZmxInventory(restore: status, result: result,
                                                                  socketDirectory: socketDirectory))

        #expect(rendered.contains("claimed"))
        #expect(rendered.contains("0 clients"))
        // the count alone would read as an orphan; the window state is what says otherwise
        #expect(rendered.contains("[closed window]"))
        #expect(rendered.contains("running"), "observation stays its own column beside the count")
        #expect(rendered.contains("work / workspace 1 / build (left)"),
                "one session name can appear in two workspaces, so the path carries all three")
        // kill resolves by id, never by name, and a closed row may not appear in `tree` at all
        #expect(rendered.contains(String(claim.sessionID.uuidString.prefix(8))))
        #expect(rendered.contains("win \(claim.windowID.uuidString.prefix(8))"))
    }

    @Test func theDirectoryIsPrintedBecauseAttachingFromOutsideNeedsIt() throws {
        let status = ControlRestoreStatus(configured: .live, requestedAtLaunch: .live, active: .live,
                                          unavailableReason: nil)
        let result = ZmxInventory.join(observed: [], claims: [], inventoryComplete: true)

        let rendered = SocketClient.formatZmx(ControlZmxInventory(restore: status, result: result,
                                                                  socketDirectory: socketDirectory))
        #expect(rendered.contains("socket directory: \(socketDirectory)"))

        let older = """
        {"restore":{"configured":"live","requestedAtLaunch":"live","active":"live","restartRequired":false},
         "inventoryComplete":true,"entries":[]}
        """
        let withoutDirectory = try JSONDecoder().decode(ControlZmxInventory.self, from: Data(older.utf8))

        let sparse = SocketClient.formatZmx(withoutDirectory)
        #expect(!sparse.contains("socket directory"))
        #expect(!sparse.split(separator: "\n", omittingEmptySubsequences: false).contains(""),
                "an unknown directory prints no line at all, not an empty one")
    }

    @Test func aDaemonCreatedBeforeTheCutoffIsMarkedOutdated() throws {
        let old = UUID(), current = UUID()
        let output = """
        name=\(ZmxSupport.daemonName(for: old))\tpid=10\tclients=1\tcreated=999\tcwd=/tmp
        name=\(ZmxSupport.daemonName(for: current))\tpid=11\tclients=1\tcreated=1000\tcwd=/tmp
        """
        let result = ZmxInventory.join(observed: try ZmxListParser.parse(output), claims: [], inventoryComplete: false)
        let status = ControlRestoreStatus(configured: .live, requestedAtLaunch: .live, active: .live, unavailableReason: nil)
        let inventory = ControlZmxInventory(restore: status, result: result, socketDirectory: socketDirectory,
                                            outdatedBefore: Date(timeIntervalSince1970: 1000))

        let flags = Dictionary(uniqueKeysWithValues: inventory.entries.map { ($0.daemon, $0.outdated) })
        #expect(flags == [ZmxSupport.daemonName(for: old): true, ZmxSupport.daemonName(for: current): Bool?.none])
        let rendered = SocketClient.formatZmx(inventory).split(separator: "\n")
        #expect(rendered.contains { $0.hasPrefix(ZmxSupport.daemonName(for: old)) && $0.contains("running outdated") })
        #expect(rendered.contains { $0.hasPrefix(ZmxSupport.daemonName(for: current)) && !$0.contains("outdated") })
    }

    @Test func anIncompleteInventorySaysSoBeforeItsRows() {
        let status = ControlRestoreStatus(configured: .none, requestedAtLaunch: .none, active: .none,
                                          unavailableReason: nil)
        let result = ZmxInventory.join(observed: [], claims: [], inventoryComplete: false)

        let rendered = SocketClient.formatZmx(ControlZmxInventory(restore: status, result: result,
                                                                  socketDirectory: socketDirectory))
        #expect(rendered.contains("inventory incomplete"))
        #expect(rendered.contains("no daemons"))
    }

    @Test func newBuildsTheHostedCreationRequest() throws {
        let command = try Zmx.New.parse(["p4linux", "--name", "t", "--command", "c", "--cwd", "/x", "--window", "W"])
        let request = try command.makeRequest()

        #expect(request.cmd == .zmxNew)
        #expect(request.target == nil)
        #expect(request.args?.host == "p4linux")
        #expect(request.args?.name == "t")
        #expect(request.args?.command == "c")
        #expect(request.args?.cwd == "/x")
        #expect(request.args?.window == "W")
        #expect(try JSONDecoder().decode(ControlRequest.self, from: JSONEncoder().encode(request)) == request)
    }

    @Test func newWithoutAHostBuildsTheLocalRequestAndAcceptsJson() throws {
        let command = try Zmx.New.parse(["--json"])
        let request = try command.makeRequest()

        #expect(request.cmd == .zmxNew)
        #expect(request.target == nil)
        #expect(request.args?.host == nil)
        #expect(command.options.json)
        #expect(try Agtermctl.parseAsRoot(["zmx", "new", "--json"]) is Zmx.New)
    }
}
