import Foundation
import Testing

@testable import agtermCore

// `AppStore.controlTree()` projection coverage: the session/workspace node shape and every field the tree
// reports. Split out of `AppStoreTests.swift` for the file size limit.
@MainActor
struct AppStoreTreeProjectionTests {
    @Test(arguments: ["session", "left", "right"])
    func testRebasedNodeProjectsPaneHiddenViewAndOnClose(slot: String) throws {
        let store = makeStore()
        let workspace = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/repo"))
        store.toggleSplit(session.id)
        let pane = OverlayPane(rawValue: slot)
        var view = RebasedViewRequest(view: .file(path: "/repo/a.kt", line: 3))
        view.sent()
        _ = view.apply(event: .opened("/repo/a.kt"), request: view.id)
        let overlay = RebasedOverlay(project: "/repo", view: view, onClose: RebasedOnClose(command: "/bin/flush", cwd: "/repo", environment: [:]))
        #expect(store.openRebasedOverlay(session.id, overlay: overlay, sizePercent: nil, pane: pane) == nil)
        let shown = try #require(store.controlTree().workspaces.first?.sessions.first)
        #expect(shown.rebasedOverlay?.pane == pane?.rawValue)
        #expect(shown.rebasedOverlay?.hidden == false)
        #expect(shown.paneOverlays == pane.map { [$0.rawValue] })
        #expect(shown.rebasedOverlay?.view == ControlRebasedViewNode(request: view.id, kind: "file", target: "/repo/a.kt", state: "opened", detail: "/repo/a.kt"))
        #expect(shown.rebasedOverlay?.onClose == true)
        #expect(store.setRebasedHidden(session.id, id: overlay.id, true) == nil)
        let hidden = try #require(store.controlTree().workspaces.first?.sessions.first)
        #expect(hidden.rebasedOverlay?.hidden == true)
        #expect(hidden.rebasedOverlay?.pane == pane?.rawValue)
        #expect(hidden.rebasedOverlay?.view == shown.rebasedOverlay?.view)
        #expect(hidden.rebasedOverlay?.onClose == true)
        #expect(hidden.overlay == false)
        #expect(hidden.hiddenOverlays == [slot])
    }

    @Test func namedReportsWhetherTheRowHasACustomName() throws {
        let store = makeStore()
        let workspace = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/repo"))
        #expect(store.controlTree().workspaces.first?.sessions.first?.named == false)
        #expect(store.renameSession(session.id, to: "repo"))
        #expect(store.controlTree().workspaces.first?.sessions.first?.named == true)
        session.customName = "  "
        #expect(store.controlTree().workspaces.first?.sessions.first?.named == false)
    }

    @Test func unsetRebasedReadbackFieldsAreOmitted() throws {
        let overlay = RebasedOverlay(project: "/repo")
        let node = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(overlay.controlNode)) as? [String: Any])
        #expect(node["hidden"] as? Bool == false)
        for field in ["pane", "view", "onClose", "error", "diff", "source"] { #expect(node[field] == nil) }
        let unknownPort = ControlRebasedNode(jvm: "running")
        let status = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(unknownPort)) as? [String: Any])
        #expect(status["port"] == nil)
        let knownPort = ControlRebasedNode(jvm: "running", port: 63342)
        #expect(try JSONDecoder().decode(ControlRebasedNode.self, from: JSONEncoder().encode(knownPort)).port == 63342)
        #expect(makeStore().controlTree(paneForeground: { _ in nil }, rebased: knownPort).rebased?.port == 63342)
    }

    @Test(arguments: [RebasedOverlay.State.fetching, .starting, .shown, .failed("missing Rebased app")])
    func rebasedOverlayProjectsItsStateAndError(_ state: RebasedOverlay.State) throws {
        let store = makeStore()
        let workspace = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/repo"))
        #expect(store.openRebasedOverlay(session.id, overlay: RebasedOverlay(project: "/repo", state: state), sizePercent: 60) == nil)
        let tree = store.controlTree()
        let node = try #require(tree.workspaces.first?.sessions.first)
        let rebasedOverlay = try #require(node.rebasedOverlay)
        #expect(rebasedOverlay.project == "/repo")
        #expect(node.overlaySizePercent == 60)
        switch state {
        case .fetching: #expect(rebasedOverlay.state == "fetching" && rebasedOverlay.error == nil)
        case .starting: #expect(rebasedOverlay.state == "starting" && rebasedOverlay.error == nil)
        case .shown: #expect(rebasedOverlay.state == "shown" && rebasedOverlay.error == nil)
        case .failed(let error): #expect(rebasedOverlay.state == "failed" && rebasedOverlay.error == error)
        }
        #expect(tree.rebased == nil)
        #expect(try JSONDecoder().decode(ControlTree.self, from: JSONEncoder().encode(tree)) == tree)
    }

    @Test func rebasedFieldsAreAbsentWhenNotSuppliedAndOlderPeersDecode() throws {
        let store = makeStore()
        let workspace = store.addWorkspace(name: "work")
        _ = store.addSession(toWorkspace: workspace.id, cwd: "/repo")
        let tree = store.controlTree()
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(tree)) as? [String: Any])
        #expect(object["rebased"] == nil)
        let node = try #require(tree.workspaces.first?.sessions.first)
        let sessionObject = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(node)) as? [String: Any])
        #expect(sessionObject["rebasedOverlay"] == nil)
        let old = Data(#"{"id":"x","name":"n","cwd":"/","active":false,"split":false,"overlay":false,"scratch":false,"flagged":false}"#.utf8)
        #expect(try JSONDecoder().decode(ControlSessionNode.self, from: old).rebasedOverlay == nil)
        #expect(try JSONDecoder().decode(ControlTree.self, from: Data(#"{"workspaces":[]}"#.utf8)).rebased == nil)
    }

    @Test func rebasedJVMStatusProjectsAtTheTreeTopLevel() throws {
        let store = makeStore()
        let status = ControlRebasedNode(jvm: "failed", error: "missing Rebased app", projects: ["/repo", "/other"])
        let tree = store.controlTree(paneForeground: { _ in nil }, rebased: status)
        #expect(tree.rebased == status)
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(tree)) as? [String: Any])
        let rebased = try #require(object["rebased"] as? [String: Any])
        #expect(rebased["jvm"] as? String == "failed")
        #expect(rebased["error"] as? String == "missing Rebased app")
        #expect(rebased["projects"] as? [String] == ["/repo", "/other"])
        #expect(try JSONDecoder().decode(ControlTree.self, from: JSONEncoder().encode(tree)) == tree)
    }

    @Test(arguments: [RemoteRowState.attached, .disconnected, .endedOnHost])
    func remoteRowStateIsReadBackAndRoundTrips(state: RemoteRowState) throws {
        let store = makeStore()
        let workspace = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp", remoteHost: "p4linux"))
        store.bindRemote(RemoteBinding(remoteSessionID: "remote", daemonsByLocalPane: [:], presentationVersion: 1), forSession: session.id)
        store.setRemoteRowState(state, forSession: session.id)
        let node = try #require(store.controlTree().workspaces.first?.sessions.first)
        #expect(node.remoteState == state.rawValue)
        let data = try JSONEncoder().encode(node)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["remoteState"] as? String == state.rawValue)
        #expect(try JSONDecoder().decode(ControlSessionNode.self, from: data) == node)
    }

    @Test func aBoundRemoteRowReadsBackItsOriginSession() throws {
        let store = makeStore()
        let workspace = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp", remoteHost: "p4linux"))
        store.bindRemote(RemoteBinding(remoteSessionID: "origin-1", daemonsByLocalPane: [:], presentationVersion: 1), forSession: session.id)
        let node = try #require(store.controlTree().workspaces.first?.sessions.first)
        #expect(node.remoteSession == "origin-1")
        let data = try JSONEncoder().encode(node)
        #expect(try JSONDecoder().decode(ControlSessionNode.self, from: data) == node)
    }

    @Test func remoteSessionIsOmittedForLocalAndUnboundRows() throws {
        let store = makeStore()
        let workspace = store.addWorkspace(name: "work")
        _ = store.addSession(toWorkspace: workspace.id, cwd: "/tmp")
        _ = store.addSession(toWorkspace: workspace.id, cwd: "/tmp", remoteHost: "old-host")
        for node in store.controlTree().workspaces.flatMap(\.sessions) {
            #expect(node.remoteSession == nil)
            let object = try #require(JSONSerialization.jsonObject(with: try JSONEncoder().encode(node)) as? [String: Any])
            #expect(object["remoteSession"] == nil)
        }
        let old = Data(#"{"id":"x","name":"n","cwd":"/","active":false,"split":false,"overlay":false,"scratch":false,"flagged":false}"#.utf8)
        #expect(try JSONDecoder().decode(ControlSessionNode.self, from: old).remoteSession == nil)
    }

    @Test func remoteStateIsOmittedForLocalAndUnboundRows() throws {
        let store = makeStore()
        let workspace = store.addWorkspace(name: "work")
        let local = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp"))
        _ = store.addSession(toWorkspace: workspace.id, cwd: "/tmp", remoteHost: "old-host")
        store.setRemoteRowState(.disconnected, forSession: local.id)
        let nodes = store.controlTree().workspaces.flatMap(\.sessions)
        for node in nodes {
            #expect(node.remoteState == nil)
            let data = try JSONEncoder().encode(node)
            let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(object["remoteState"] == nil)
            #expect(try JSONDecoder().decode(ControlSessionNode.self, from: data).remoteState == nil)
        }
        #expect(local.remotePresentation == nil)
    }

    @Test func controlTreeReportsEachSurfacesPaneIDAndFollowsASwap() {
        let store = makeStore()
        let ws = store.addWorkspace(name: "work")
        let session = store.addSession(toWorkspace: ws.id, cwd: "/a")!
        session.surface = SpySurface(paneToken: "one")
        session.hasSplit = true
        session.isSplit = true
        session.splitPaneIdentity = UUID()
        session.splitSurface = SpySurface()
        func paneIDs() -> [String: String?] {
            let surfaces = store.controlTree().workspaces[0].sessions[0].surfaces ?? []
            return Dictionary(uniqueKeysWithValues: surfaces.map { ($0.kind, $0.paneID) })
        }
        #expect(paneIDs() == ["left": "one", "right": nil])

        #expect(store.swapPanes(session.id) == nil)

        #expect(paneIDs() == ["left": nil, "right": "one"])
    }

    @Test(arguments: [true, false])
    func hiddenUnrealizedSplitTakesThePrimarysBacking(_ backed: Bool) throws {
        let store = makeStore()
        let workspace = store.addWorkspace(name: "live")
        let session = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp"))
        session.surface = SpySurface(backedByZmx: backed)
        session.hasSplit = true
        session.isSplit = false
        session.splitPaneIdentity = UUID()
        let node = try #require(store.controlTree().workspaces.first?.sessions.first)
        #expect(node.backedByZmx == backed)
        #expect(node.surfaces?.first { $0.kind == "right" }?.backedByZmx == backed)
    }

    @Test func controlTreeProjectsWorkspaceAndSessionShape() throws {
        let store = makeStore()
        let work = store.addWorkspace(name: "work")
        let personal = store.addWorkspace(name: "personal")
        let a = try #require(store.addSession(toWorkspace: work.id, cwd: "/repo/a", name: "alpha"))
        let b = try #require(store.addSession(toWorkspace: personal.id, cwd: "/repo/b"))
        b.currentCwd = "/live/b"
        b.oscTitle = "remote:~/b"
        b.isSplit = true
        b.hasSplit = true
        b.splitSurface = SpySurface() // a live split pane, so the `.right` status below stays valid
        b.overlayActive = true
        b.scratchActive = true
        b.flagged = true
        b.backgroundWatermark = BackgroundWatermark(kind: .text, text: "PROD")
        store.setAgentIndicator(AgentIndicator(status: .blocked, statusPane: .right), forSession: b.id)
        b.statusChangedAt = Date(timeIntervalSince1970: 1_700_000_000) // wall-clock stamp, pinned to compare
        b.statusSince = Date(timeIntervalSince1970: 1_699_999_000)
        store.selectSession(b.id)
        a.lastSelectedAt = Date(timeIntervalSince1970: 1_600_000_000)
        b.lastSelectedAt = Date(timeIntervalSince1970: 1_700_000_100)

        let tree = store.controlTree()

        #expect(tree.workspaces.map(\.id) == [work.id.uuidString, personal.id.uuidString])
        #expect(tree.workspaces.map(\.name) == ["work", "personal"])
        #expect(tree.workspaces.map(\.active) == [false, true])
        #expect(tree.workspaces[0].sessions == [
            ControlSessionNode(id: a.id.uuidString, name: "alpha", cwd: "/repo/a",
                               active: false, split: false,
                               backedByZmx: false,
                               activePanes: [],
                               surfaces: [
                                ControlSurfaceNode(id: TerminalSurfaceID(sessionID: a.id, surface: .primary).rawValue,
                                                   kind: "left", active: true, visible: true,
                                                   backedByZmx: false),
                               ],
                               // store-only session: a surface slot with nothing in it has no terminal
                               realized: false, named: true, lastSelectedAt: 1_600_000_000)
        ])
        #expect(tree.workspaces[1].sessions == [
            ControlSessionNode(id: b.id.uuidString, name: "remote:~/b", cwd: "/live/b",
                               title: "remote:~/b", active: true, split: true,
                               hasSplit: true, backedByZmx: false,
                               splitAxis: "vertical", splitFocused: false,
                               overlay: true, scratch: true, flagged: true,
                               status: "blocked", statusPane: "right", statusChangedAt: 1_700_000_000,
                               statusSince: 1_699_999_000, activePanes: [],
                               background: BackgroundWatermark(kind: .text, text: "PROD"),
                               surfaces: [
                                ControlSurfaceNode(id: TerminalSurfaceID(sessionID: b.id, surface: .primary).rawValue,
                                                   kind: "left", active: false, visible: false,
                                                   backedByZmx: false),
                                ControlSurfaceNode(id: TerminalSurfaceID(sessionID: b.id, surface: .split).rawValue,
                                                   kind: "right", active: false, visible: false,
                                                   backedByZmx: false),
                                ControlSurfaceNode(id: TerminalSurfaceID(sessionID: b.id, surface: .scratch).rawValue,
                                                   kind: "scratch", active: false, visible: false),
                                ControlSurfaceNode(id: TerminalSurfaceID(sessionID: b.id, surface: .overlay).rawValue,
                                                   kind: "overlay", active: true, visible: true),
                               ],
                               realized: false, named: false, splitCwd: "/live/b", lastSelectedAt: 1_700_000_100)
        ])
    }

    @Test func controlTreeReportsStatusNoteUntilAWriteWithoutOne() throws {
        let store = makeStore()
        let ws = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: ws.id, cwd: "/repo"))
        store.setAgentIndicator(AgentIndicator(status: .blocked, note: "perm: Bash"), forSession: session.id)
        #expect(store.controlTree().workspaces[0].sessions[0].statusNote == "perm: Bash")

        store.setAgentIndicator(AgentIndicator(status: .blocked), forSession: session.id)
        #expect(store.controlTree().workspaces[0].sessions[0].statusNote == nil)

        store.setAgentIndicator(AgentIndicator(status: .active, note: "tool: Read"), forSession: session.id)
        store.setAgentIndicator(AgentIndicator(status: .idle, note: "tool: Read"), forSession: session.id)
        #expect(store.controlTree().workspaces[0].sessions[0].statusNote == nil)
    }

    @Test func controlTreeUsesForegroundLookups() throws {
        let store = makeStore()
        let ws = store.addWorkspace(name: "work")
        let active = try #require(store.addSession(toWorkspace: ws.id, cwd: "/active"))
        let other = try #require(store.addSession(toWorkspace: ws.id, cwd: "/other"))
        store.selectSession(active.id)

        // explicit closure types: the projection has enough optional fields that inference times out here
        let foreground: (Session) -> CommandRestore.PaneForeground? = {
            $0.id == active.id ? .program(["ssh", "host"]) : nil
        }
        let splitForeground: (Session) -> CommandRestore.PaneForeground? = {
            $0.id == other.id ? .program(["tail", "-f", "app.log"]) : nil
        }
        let tree = store.controlTree(paneForeground: foreground, splitPaneForeground: splitForeground)

        #expect(tree.workspaces[0].sessions[0].foreground == ["ssh", "host"])
        #expect(tree.workspaces[0].sessions[0].splitForeground == nil)
        #expect(tree.workspaces[0].sessions[1].foreground == nil)
        #expect(tree.workspaces[0].sessions[1].splitForeground == ["tail", "-f", "app.log"])
    }

    /// ⚠️ The session node's `cwd` is `effectiveCwd`, always the PRIMARY pane's. Only the surface node can
    /// say where the RIGHT pane is sitting, and `agterm-zmx-mirror` needs it: a mirrored `-right` row was
    /// otherwise given the left pane's directory, so its redirected overlays opened in the wrong repository
    /// whenever the two panes were not in the same one.
    @Test func controlTreeGivesTheSplitPaneItsOwnCwd() throws {
        let store = makeStore()
        let ws = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: ws.id, cwd: "/repo/left"))
        session.isSplit = true
        session.hasSplit = true
        session.splitSurface = SpySurface()
        session.splitCwd = "/repo/right"

        let surfaces = try #require(store.controlTree().workspaces[0].sessions.first?.surfaces)
        #expect(store.controlTree().workspaces[0].sessions.first?.cwd == "/repo/left")
        #expect(surfaces.first { $0.kind == "right" }?.cwd == "/repo/right")
        // nil everywhere else means "the session's own", so nothing changed for a reader that only knew that.
        #expect(surfaces.first { $0.kind == "left" }?.cwd == nil)
    }

    @Test func aPageNodeFromAnOlderServerDecodesAsNotBrowsing() throws {
        let node = try JSONDecoder().decode(ControlHtmlOverlayNode.self, from: Data(
            #"{"url":"http://localhost:5173/","state":"loaded","javascript":false}"#.utf8))
        #expect(!node.browse)
        #expect(!node.acceptFiles)
        #expect(node.hidden == nil)
        #expect(node.clicked == nil)
    }

    @Test func aSessionNodeFromAnOlderServerDecodesWithNoHiddenOverlays() throws {
        let node = try JSONDecoder().decode(ControlSessionNode.self, from: Data(
            #"{"id":"x","name":"n","cwd":"/","active":true,"split":false,"overlay":true,"scratch":false,"flagged":false}"#.utf8))
        #expect(node.hiddenOverlays == nil)
        #expect(node.overlay)
    }
}
