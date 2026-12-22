import Foundation
import Testing

@testable import agtermCore

struct ControlProtocolTests {
    @Test func olderRebasedNodesDecodeWithoutTheHiddenOrViewFields() throws {
        let overlay = try JSONDecoder().decode(ControlRebasedOverlayNode.self, from: Data(#"{"project":"/repo","state":"shown"}"#.utf8))
        #expect(overlay.hidden == nil)
        #expect(overlay.pane == nil)
        #expect(overlay.view == nil)
        #expect(overlay.onClose == nil)
        let status = try JSONDecoder().decode(ControlRebasedNode.self, from: Data(#"{"jvm":"running","projects":[]}"#.utf8))
        #expect(status.port == nil)
    }

    @Test func liveReviewFieldsRoundTripAndRemainOptionalForOlderPeers() throws {
        let args = ControlArgs(rebased: true, diff: "A..", workingTree: true, file: "/repo/a:3", project: "/repo",
                               onClose: "/bin/flush", overlay: UUID().uuidString)
        let request = ControlRequest(cmd: .sessionOverlayOpen, args: args)
        #expect(try roundTrip(request) == request)
        let response = ControlResponse(ok: true, result: ControlResult(id: "session", overlay: "overlay", request: "request"))
        #expect(try roundTrip(response) == response)
        let old = try JSONDecoder().decode(ControlRequest.self, from: Data(#"{"cmd":"session.overlay.open","args":{"command":"cat"}}"#.utf8))
        #expect(old.args?.workingTree == nil)
        #expect(old.args?.file == nil)
        #expect(old.args?.project == nil)
        #expect(old.args?.onClose == nil)
        #expect(old.args?.overlay == nil)
        let oldResponse = try JSONDecoder().decode(ControlResponse.self, from: Data(#"{"ok":true,"result":{"id":"session"}}"#.utf8))
        #expect(oldResponse.result?.overlay == nil)
        #expect(oldResponse.result?.request == nil)
    }

    @Test func rebasedRoundTripsAndOlderRequestsDecode() throws {
        let request = ControlRequest(cmd: .sessionOverlayOpen, args: ControlArgs(cwd: "/repo", sizePercent: 60, rebased: true, diff: "main...HEAD"))
        #expect(try roundTrip(request) == request)
        let data = Data(#"{"cmd":"session.overlay.open","args":{"command":"cat"}}"#.utf8)
        #expect(try JSONDecoder().decode(ControlRequest.self, from: data).args?.rebased == nil)
        #expect(try JSONDecoder().decode(ControlRequest.self, from: data).args?.diff == nil)
    }

    // round-trip a request through JSON and back, asserting equality with the original.
    private func roundTrip(_ request: ControlRequest) throws -> ControlRequest {
        let data = try JSONEncoder().encode(request)
        return try JSONDecoder().decode(ControlRequest.self, from: data)
    }

    private func roundTrip(_ response: ControlResponse) throws -> ControlResponse {
        let data = try JSONEncoder().encode(response)
        return try JSONDecoder().decode(ControlResponse.self, from: data)
    }

    @Test func askOpenRoundTripsEveryArgument() throws {
        let request = ControlRequest(
            cmd: .askOpen, target: "session-id",
            args: ControlArgs(
                follow: true, message: "Keep the current changes?",
                buttons: [
                    ControlAskButton(id: "save", label: "Save", hotkey: "s"),
                    ControlAskButton(id: "cancel", label: "Not now"),
                    ControlAskButton(id: "discard", label: "Discard", hotkey: "d"),
                ],
                defaultButton: "save", destructiveButton: "discard", style: "gui", align: "left",
                window: "window-id", pane: "right", paneID: "pane-id", title: "Unsaved changes"
            )
        )
        let json = """
        {"cmd":"ask.open","target":"session-id","args":{
            "title":"Unsaved changes","message":"Keep the current changes?","follow":true,
            "buttons":[
                {"id":"save","label":"Save","hotkey":"s"},
                {"id":"cancel","label":"Not now"},
                {"id":"discard","label":"Discard","hotkey":"d"}
            ],
            "defaultButton":"save","destructiveButton":"discard","style":"gui","align":"left",
            "window":"window-id","pane":"right","paneID":"pane-id"
        }}
        """

        #expect(try JSONDecoder().decode(ControlRequest.self, from: Data(json.utf8)) == request)
        #expect(try roundTrip(request) == request)
    }

    @Test(arguments: [
        (ControlAskResult(result: .pending), #"{"ok":true,"result":{"ask":{"result":"pending"}}}"#),
        (ControlAskResult(result: .answered, id: "save", label: "Save", index: 0),
         #"{"ok":true,"result":{"ask":{"result":"answered","id":"save","label":"Save","index":0}}}"#),
        (ControlAskResult(result: .cancelled), #"{"ok":true,"result":{"ask":{"result":"cancelled"}}}"#),
        (ControlAskResult(result: .escaped), #"{"ok":true,"result":{"ask":{"result":"escaped"}}}"#),
    ])
    func askResultRoundTripsEveryOutcomeShape(ask: ControlAskResult, json: String) throws {
        let response = ControlResponse(ok: true, result: ControlResult(ask: ask))
        let encoded = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(response)) as? NSDictionary)
        let expected = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)

        #expect(encoded == expected)
        #expect(try roundTrip(response) == response)
    }

    @Test func sidebarParkedCommandRoundTrips() throws {
        let cases: [ControlRequest] = [
            ControlRequest(cmd: .sidebarParked),
            ControlRequest(cmd: .sidebarParked, args: ControlArgs(mode: "hide")),
            ControlRequest(cmd: .sidebarParked, args: ControlArgs(workspace: "9f3c", mode: "show")),
            ControlRequest(cmd: .sidebarParked, args: ControlArgs(workspace: "all", mode: "toggle", window: "win")),
        ]
        for request in cases {
            #expect(try roundTrip(request) == request)
        }
    }

    @Test func sidebarParkedRawStringMapsToTheCommand() throws {
        let json = #"{"cmd":"sidebar.parked","args":{"mode":"hide","workspace":"active"}}"#
        let request = try JSONDecoder().decode(ControlRequest.self, from: Data(json.utf8))

        #expect(request.cmd == .sidebarParked)
        #expect(request.args?.mode == "hide")
        #expect(request.args?.workspace == "active")
    }

    @Test func sessionStatusRoundTripsWithNote() throws {
        let request = ControlRequest(cmd: .sessionStatus, target: "9f3c",
                                     args: ControlArgs(status: "active", note: "ci: waiting"))
        let decoded = try roundTrip(request)
        #expect(decoded == request)
        #expect(decoded.args?.note == "ci: waiting")
    }

    @Test func sessionStatusRawStringMapsToCommandAndArgs() throws {
        let json = #"{"cmd":"session.status","args":{"status":"blocked"}}"#
        let decoded = try JSONDecoder().decode(ControlRequest.self, from: Data(json.utf8))
        #expect(decoded.cmd == .sessionStatus)
        #expect(decoded.args?.status == "blocked")
        #expect(decoded.args?.blink == nil)
        #expect(decoded.args?.autoReset == nil)
    }

    @Test func modeBearingCommandsRoundTrip() throws {
        let cases: [ControlRequest] = [
            ControlRequest(cmd: .sessionSplit, target: "active",
                           args: ControlArgs(mode: "toggle", axis: "horizontal")),
            ControlRequest(cmd: .sessionScratch, target: "active", args: ControlArgs(mode: "toggle")),
            ControlRequest(cmd: .sessionScratch, target: "9f3c", args: ControlArgs(mode: "on")),
            ControlRequest(cmd: .sessionScratch, target: "active", args: ControlArgs(mode: "on", command: "htop")),
            ControlRequest(cmd: .quick, args: ControlArgs(mode: "show")),
            ControlRequest(cmd: .sidebar, args: ControlArgs(mode: "hide")),
            ControlRequest(cmd: .sessionFlag, target: "active", args: ControlArgs(mode: "toggle")),
            ControlRequest(cmd: .sessionFlag, target: "9f3c", args: ControlArgs(mode: "on")),
            ControlRequest(cmd: .sessionFlag, args: ControlArgs(mode: "clear")),
            ControlRequest(cmd: .sessionPark, target: "active", args: ControlArgs(mode: "toggle")),
            ControlRequest(cmd: .sessionPark, target: "9f3c", args: ControlArgs(mode: "on")),
            ControlRequest(cmd: .sessionPark, target: "9f3c", args: ControlArgs(mode: "off")),
            ControlRequest(cmd: .sidebarMode, args: ControlArgs(mode: "flagged")),
            ControlRequest(cmd: .sidebarMode, args: ControlArgs(mode: "toggle")),
            ControlRequest(cmd: .workspaceFocus, target: "active", args: ControlArgs(mode: "on")),
            ControlRequest(cmd: .workspaceFocus, target: "9f3c", args: ControlArgs(mode: "off")),
            ControlRequest(cmd: .workspaceFocus, target: "active", args: ControlArgs(mode: "toggle")),
            ControlRequest(cmd: .workspaceFocus, target: "9f3c", args: ControlArgs(mode: "add")),
            ControlRequest(cmd: .workspaceFilter, args: ControlArgs(mode: "on")),
            ControlRequest(cmd: .workspaceFilter, args: ControlArgs(mode: "off")),
            ControlRequest(cmd: .workspaceFilter, args: ControlArgs(mode: "toggle")),
        ]
        for request in cases {
            #expect(try roundTrip(request) == request)
        }
    }

    @Test func sessionParkRawStringMapsToCommandAndMode() throws {
        let raw = #"{"cmd":"session.park","target":"active","args":{"mode":"on"}}"#
        let decoded = try JSONDecoder().decode(ControlRequest.self, from: Data(raw.utf8))
        #expect(decoded.cmd == .sessionPark)
        #expect(decoded.args?.mode == "on")
    }

    @Test func treeSessionNodeRoundTripsWithParked() throws {
        let session = ControlSessionNode(id: "s1", name: "shell", cwd: "/tmp", active: true, split: false,
                                         backedByZmx: nil, parked: true)
        let response = ControlResponse(ok: true, result: ControlResult(tree: ControlTree(
            workspaces: [ControlWorkspaceNode(id: "w1", name: "work", active: true, sessions: [session])])))
        let decoded = try roundTrip(response)
        #expect(decoded == response)
        #expect(decoded.result?.tree?.workspaces.first?.sessions.first?.parked == true)
    }

    @Test func treeSessionNodeOmitsParkedWhenNotParked() throws {
        let session = ControlSessionNode(id: "s1", name: "shell", cwd: "/tmp", active: true, split: false)
        let json = String(data: try JSONEncoder().encode(session), encoding: .utf8) ?? ""
        #expect(!json.contains("parked"), "an unparked row must not grow the field; got \(json)")
        #expect(try JSONDecoder().decode(ControlSessionNode.self, from: Data(json.utf8)).parked == nil)
    }

    @MainActor @Test func controlTreeReportsParkedTrueOnly() throws {
        let store = makeStore()
        let ws = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: ws.id, cwd: "/a"))
        func node() throws -> ControlSessionNode { try #require(store.controlTree().workspaces[0].sessions.first) }
        #expect(try node().parked == nil)
        store.setParked(true, forSession: session.id)
        #expect(try node().parked == true)
        store.setParked(false, forSession: session.id)
        #expect(try node().parked == nil)
    }

    @MainActor @Test func controlTreeCountsParkedRowsDrawnOrHidden() throws {
        let store = makeStore()
        let ws = store.addWorkspace(name: "work")
        let one = try #require(store.addSession(toWorkspace: ws.id, cwd: "/a"))
        let two = try #require(store.addSession(toWorkspace: ws.id, cwd: "/b"))
        func node() throws -> ControlWorkspaceNode { try #require(store.controlTree().workspaces.first) }
        #expect(try node().parkedCount == nil)
        store.setParked(true, forSession: one.id)
        #expect(try node().parkedCount == 1)
        store.setParked(true, forSession: two.id)
        // hiding must not change the count: it reports the fact, not the drawing.
        store.applyParkedVisibility(.hide)
        #expect(try node().parkedCount == 2)
        store.setParked(false, forSession: one.id)
        store.setParked(false, forSession: two.id)
        #expect(try node().parkedCount == nil)
    }

    @MainActor @Test func controlTreeReportsRevealsParkedTrueOnly() throws {
        let store = makeStore()
        let ws = store.addWorkspace(name: "work")
        _ = try #require(store.addSession(toWorkspace: ws.id, cwd: "/a"))
        func node() throws -> ControlWorkspaceNode { try #require(store.controlTree().workspaces.first) }
        #expect(try node().revealsParked == nil)
        store.applyParkedVisibility(.show, toWorkspace: ws.id)
        #expect(try node().revealsParked == true)
        store.applyParkedVisibility(.hide, toWorkspace: ws.id)
        #expect(try node().revealsParked == nil)
    }

    @Test func treeSessionNodeEncodesRealizedFalseRatherThanOmittingIt() throws {
        let session = ControlSessionNode(id: "s1", name: "shell", cwd: "/tmp", active: true, split: false,
                                         realized: false)
        let json = String(data: try JSONEncoder().encode(session), encoding: .utf8) ?? ""
        // false is the answer a caller needs most - a session with no terminal - so it must not be dropped
        // the way a nil optional is. Omission means "server predates the field", which is a different thing.
        #expect(json.contains("\"realized\":false"), "realized:false must survive encoding; got \(json)")
    }

    @Test func treeSessionNodeEncodesNamedFalseAndOmitsItOnlyWhenNil() throws {
        let unnamed = ControlSessionNode(id: "s1", name: "shell", cwd: "/tmp", active: true, split: false,
                                         backedByZmx: nil, named: false)
        let json = String(data: try JSONEncoder().encode(unnamed), encoding: .utf8) ?? ""
        #expect(json.contains("\"named\":false"), "named:false must survive encoding; got \(json)")
        let older = ControlSessionNode(id: "s1", name: "shell", cwd: "/tmp", active: true, split: false)
        #expect(!(String(data: try JSONEncoder().encode(older), encoding: .utf8) ?? "").contains("named"))
        let decoded = try JSONDecoder().decode(ControlSessionNode.self, from: Data(
            #"{"id":"s1","name":"shell","cwd":"/tmp","active":true,"split":false,"overlay":false,"scratch":false,"flagged":false}"#.utf8))
        #expect(decoded.named == nil)
    }

    @Test func treeSessionNodeRoundTripsWithStatusNote() throws {
        let session = ControlSessionNode(id: "s1", name: "shell", cwd: "/tmp", active: true, split: false,
                                         backedByZmx: nil, status: "blocked", statusNote: "perm: Bash")
        let json = String(decoding: try JSONEncoder().encode(session), as: UTF8.self)
        #expect(json.contains(#""statusNote":"perm: Bash""#))
        #expect(try JSONDecoder().decode(ControlSessionNode.self, from: Data(json.utf8)) == session)
    }

    @Test func treeSessionNodeOmitsStatusNoteWhenNil() throws {
        let session = ControlSessionNode(id: "s1", name: "shell", cwd: "/tmp", active: true, split: false, status: "blocked")
        let json = String(decoding: try JSONEncoder().encode(session), as: UTF8.self)
        #expect(!json.contains("statusNote"), "a nil statusNote must be omitted; got \(json)")
        #expect(try JSONDecoder().decode(ControlSessionNode.self, from: Data(json.utf8)).statusNote == nil)
    }

    // an app deployed but not restarted still serves a tree without the markdown key to a newer CLI.
    @Test func controlHudNodeFromAnOlderServerDecodesAsPlain() throws {
        let raw = #"{"message":"working","spinner":"none","position":"center","hideAfter":0}"#

        let hud = try JSONDecoder().decode(ControlHudNode.self, from: Data(raw.utf8))

        #expect(hud.markdown == false)
        #expect(hud.fontSize == nil)
    }

    // an app deployed but not restarted still serves page nodes without the chromeless key to a newer CLI.
    @Test func controlHtmlOverlayNodeFromAnOlderServerDecodesWithItsStrip() throws {
        let raw = #"{"file":"/tmp/r.html","state":"loaded","javascript":false}"#

        let node = try JSONDecoder().decode(ControlHtmlOverlayNode.self, from: Data(raw.utf8))

        #expect(node.chromeless == false)
        #expect(node.persistent == false)
        #expect(node.file == "/tmp/r.html")
    }

    @Test func treeSessionNodeToleratesMissingSurfaces() throws {
        // a pre-`surface.zoom` server omits the key entirely, so it must decode as nil.
        let raw = #"{"id":"s1","name":"shell","cwd":"/tmp","active":true,"split":false,"# +
            #""overlay":false,"scratch":false,"flagged":false}"#
        let decoded = try JSONDecoder().decode(ControlSessionNode.self, from: Data(raw.utf8))
        #expect(decoded.surfaces == nil)

        let json = String(data: try JSONEncoder().encode(decoded), encoding: .utf8) ?? ""
        #expect(!json.contains("surfaces"), "nil surfaces must be omitted from the JSON; got \(json)")
    }

    @Test func treeRoundTripsWithLiveWindowFields() throws {
        let session = ControlSessionNode(id: "s1", name: "shell", cwd: "/tmp", active: true, split: false)
        let tree = ControlTree(workspaces: [ControlWorkspaceNode(id: "w1", name: "work", active: true,
                                                                 sessions: [session])],
                               idleMs: 4200, autoFollowMs: 30_000, recencyDwellMs: 20_000,
                               sidebarVisible: false)
        let response = ControlResponse(ok: true, result: ControlResult(tree: tree))
        let decoded = try roundTrip(response)
        #expect(decoded == response)
        #expect(decoded.result?.tree?.idleMs == 4200)
        #expect(decoded.result?.tree?.autoFollowMs == 30_000)
        #expect(decoded.result?.tree?.recencyDwellMs == 20_000)
        #expect(decoded.result?.tree?.sidebarVisible == false)
    }

    @Test func treeOmitsLiveWindowFieldsWhenNil() throws {
        let tree = ControlTree(workspaces: [])
        let json = String(data: try JSONEncoder().encode(tree), encoding: .utf8) ?? ""
        #expect(!json.contains("idleMs"), "a nil idleMs must be omitted from the JSON; got \(json)")
        #expect(!json.contains("autoFollowMs"), "a nil autoFollowMs must be omitted from the JSON; got \(json)")
        #expect(!json.contains("recencyDwellMs"),
                "a nil recencyDwellMs must be omitted from the JSON; got \(json)")
        #expect(!json.contains("sidebarVisible"), "a nil sidebarVisible must be omitted from the JSON; got \(json)")
        let decoded = try JSONDecoder().decode(ControlTree.self, from: Data(json.utf8))
        #expect(decoded.idleMs == nil)
        #expect(decoded.autoFollowMs == nil)
        #expect(decoded.recencyDwellMs == nil)
        #expect(decoded.sidebarVisible == nil)
    }

    @Test func workspaceNodeRoundTripsWithParkedCountAndRevealsParked() throws {
        let ws = ControlWorkspaceNode(id: "w1", name: "work", active: true, parkedCount: 3,
                                      revealsParked: true, sessions: [])
        let response = ControlResponse(ok: true, result: ControlResult(tree: ControlTree(workspaces: [ws])))
        let decoded = try roundTrip(response)
        #expect(decoded == response)
        #expect(decoded.result?.tree?.workspaces.first?.parkedCount == 3)
        #expect(decoded.result?.tree?.workspaces.first?.revealsParked == true)
    }

    @Test func workspaceNodeOmitsParkedCountAndRevealsParkedWhenNil() throws {
        let ws = ControlWorkspaceNode(id: "w1", name: "work", active: true, sessions: [])
        let json = String(data: try JSONEncoder().encode(ws), encoding: .utf8) ?? ""
        #expect(!json.contains("parkedCount"), "a nil parkedCount must be omitted from the JSON; got \(json)")
        #expect(!json.contains("revealsParked"), "a nil revealsParked must be omitted from the JSON; got \(json)")
        let decoded = try JSONDecoder().decode(ControlWorkspaceNode.self, from: Data(json.utf8))
        #expect(decoded.parkedCount == nil)
        #expect(decoded.revealsParked == nil)
    }

    @Test func treeRoundTripsWithSessionRecency() throws {
        let recency = ["9F3C0000-0000-0000-0000-000000000001", "9F3C0000-0000-0000-0000-000000000002"]
        let response = ControlResponse(ok: true, result: ControlResult(tree: ControlTree(
            workspaces: [], sessionRecency: recency)))
        let decoded = try roundTrip(response)
        #expect(decoded == response)
        #expect(decoded.result?.tree?.sessionRecency == recency)
    }

    @Test func treeOmitsSessionRecencyWhenNil() throws {
        let tree = ControlTree(workspaces: [])
        let json = String(data: try JSONEncoder().encode(tree), encoding: .utf8) ?? ""
        #expect(!json.contains("sessionRecency"), "a nil sessionRecency must be omitted; got \(json)")
        let decoded = try JSONDecoder().decode(ControlTree.self, from: Data(json.utf8))
        #expect(decoded.sessionRecency == nil)
    }

    @Test func requestUsesExpectedWireFieldNames() throws {
        let request = ControlRequest(cmd: .sessionType, target: "9f3c", args: ControlArgs(text: "ls\n", select: true))
        let json = try #require(String(data: JSONEncoder().encode(request), encoding: .utf8))
        #expect(json.contains("\"cmd\":\"session.type\""))
        #expect(json.contains("\"target\":\"9f3c\""))
        #expect(json.contains("\"args\":"))
        #expect(json.contains("\"text\":\"ls\\n\""))
        #expect(json.contains("\"select\":true"))
    }

    private static let liveResetOutcome = LiveReset.Outcome(
        panes: LiveReset.PaneCounts(confirmed: 3, killed: 2, gone: 0, skipped: 0), unconfirmed: [UUID()],
        sessions: LiveReset.SessionCounts(affected: 2, reset: 1, partial: 1, unconfirmed: 1), inventoryFailed: false)

    @Test func liveResetReadbackRoundTrips() throws {
        let readback = ControlLiveResetReadback(pending: 3, last: Self.liveResetOutcome)
        let tree = ControlTree(workspaces: [], liveReset: readback)
        let inventory = ControlZmxInventory(
            restore: ControlRestoreStatus(configured: .live, requestedAtLaunch: .live, active: .live, unavailableReason: nil),
            result: ZmxInventoryResult(rows: [], inventoryComplete: true), socketDirectory: "/tmp/zmx",
            liveReset: readback)
        let response = ControlResponse(ok: true, result: ControlResult(tree: tree, zmx: inventory))

        let decoded = try roundTrip(response)

        #expect(decoded == response)
        #expect(decoded.result?.tree?.liveReset == readback)
        #expect(decoded.result?.zmx?.liveReset == readback)
    }

    @Test func liveResetIsOmittedWhenNil() throws {
        let tree = try JSONEncoder().encode(ControlTree(workspaces: []))
        let inventory = try JSONEncoder().encode(ControlZmxInventory(
            restore: ControlRestoreStatus(configured: .live, requestedAtLaunch: .live, active: .live, unavailableReason: nil),
            result: ZmxInventoryResult(rows: [], inventoryComplete: true), socketDirectory: "/tmp/zmx"))
        let result = try JSONEncoder().encode(ControlResult(text: "x"))
        for encoded in [tree, inventory, result] {
            #expect(!String(decoding: encoded, as: UTF8.self).contains("liveReset"))
        }
    }
}
