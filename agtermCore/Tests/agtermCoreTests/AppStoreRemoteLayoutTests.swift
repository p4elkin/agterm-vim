import Foundation
import Testing

@testable import agtermCore

@MainActor
struct AppStoreRemoteLayoutTests {
    let originA = UUID()
    let originB = UUID()
    let lines = RecordingAttachLines()

    let origin = RemoteBinding.Origin(host: "origin", endpoint: ControlZmxEndpoint(executable: "/a/zmx", socketDirectory: "/tmp/z"),
                                      sessionName: "work")

    private func attached() throws -> (AppStore, Session) {
        let store = makeStore()
        let workspace = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp", remoteHost: "origin"))
        store.toggleSplit(session.id)
        session.surface = SpySurface()
        session.splitSurface = SpySurface()
        store.bindRemote(RemoteBinding(remoteSessionID: "origin", daemonsByLocalPane: [
            session.paneIdentity: ZmxSupport.daemonName(for: originA),
            try #require(session.splitPaneIdentity): ZmxSupport.daemonName(for: originB),
        ], presentationVersion: 1, origin: origin), forSession: session.id)
        return (store, session)
    }

    private func attachedAlone(headless: Bool = false, wakes: Bool = false) throws -> (AppStore, Session) {
        let store = wakes ? AppStore(persistence: PersistenceStore(directory: FileManager.default.temporaryDirectory
                                         .appendingPathComponent("agterm-tests-\(UUID().uuidString)")),
                                     paneFinalizer: nil, onRowWake: { { _ in } })
            : makeStore()
        let workspace = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp", remoteHost: "origin"))
        session.surface = SpySurface()
        store.bindRemote(RemoteBinding(remoteSessionID: "origin", daemonsByLocalPane: [
            session.paneIdentity: ZmxSupport.daemonName(for: originA),
        ], presentationVersion: 1, origin: origin, originHeadless: headless), forSession: session.id)
        return (store, session)
    }

    private func singlePane() throws -> (AppStore, Session) {
        let store = makeStore()
        let ws = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: ws.id, cwd: "/tmp", remoteHost: "origin"))
        store.bindRemote(RemoteBinding(remoteSessionID: "origin",
            daemonsByLocalPane: [session.paneIdentity: ZmxSupport.daemonName(for: originA)], presentationVersion: 1),
            forSession: session.id)
        return (store, session)
    }

    @Test func aReleasedHoldIsForgotten() throws {
        let (store, session) = try singlePane()
        store.remotePaneHeld(session.paneIdentity, forSession: session.id)
        #expect(store.remotePaneIsHeld(session.paneIdentity, forSession: session.id))
        store.releaseRemotePaneHold(session.paneIdentity, forSession: session.id)
        #expect(!store.remotePaneIsHeld(session.paneIdentity, forSession: session.id))
    }

    @Test func growingTheBindingKeepsModeAndHeldPanes() throws {
        let (store, session) = try attachedAlone()
        store.setRemoteMode(.presenter, forSession: session.id)
        store.setRemoteConnection(.connected, forSession: session.id)
        store.remotePaneHeld(session.paneIdentity, forSession: session.id)
        let layout = PresentationLayout(panes: [originA, originB], primary: originA, axis: "vertical", shown: true)

        _ = store.applyRemoteLayout(layout, forSession: session.id, attach: lines)

        let local = try #require(session.splitPaneIdentity)
        #expect(session.remotePresentation?.binding.localPane(forRemote: originB) == local)
        #expect(session.remotePresentation?.mode == .presenter)
        #expect(session.remotePresentation?.connection == .connected)
        #expect(store.remotePaneIsHeld(session.paneIdentity, forSession: session.id))
    }

    private func scratchLayout(_ scratch: UUID?, shown: Bool?) -> PresentationLayout {
        PresentationLayout(panes: [originA], primary: originA, shown: false, scratch: scratch, scratchShown: shown)
    }

    @Test func layoutReordersOnlyExistingReplicasAndKeepsFocusOnItsPane() throws {
        let (store, session) = try attached()
        let primary = session.paneIdentity
        let split = try #require(session.splitPaneIdentity)
        session.splitFocused = false
        session.splitRatio = 0.35
        let layout = PresentationLayout(panes: [originB, originA], primary: originB, axis: "horizontal", shown: false)

        #expect(store.applyRemoteLayout(layout, forSession: session.id, attach: lines).isEmpty)

        #expect(session.paneIdentity == split)
        #expect(session.splitPaneIdentity == primary)
        #expect(session.splitFocused)
        #expect(session.splitRatio == 0.35)
        #expect(session.splitAxis == .topBottom)
        #expect(!session.isSplit)
        #expect(session.hasSplit)
        let removal = PresentationLayout(panes: [originB], primary: originB, shown: false)
        #expect(store.applyRemoteLayout(removal, forSession: session.id, attach: lines) == [primary])
    }

    @Test func aClosedReplicaIsNeverRecreated() throws {
        let (store, session) = try attached()
        store.closeSplit(session.id)
        let layout = PresentationLayout(panes: [originA, originB], primary: originA, axis: "horizontal", shown: true)

        #expect(store.applyRemoteLayout(layout, forSession: session.id, attach: lines).isEmpty)

        #expect(!session.hasSplit)
        #expect(session.splitPaneIdentity == nil)
        #expect(session.splitSurface == nil)
    }

    @Test(arguments: [false, true])
    func aLocalSplitIsNeitherReorderedNorHidden(pending: Bool) throws {
        let (store, session) = try attached()
        store.closeSplit(session.id)
        store.toggleSplit(session.id)
        if !pending { session.splitSurface = SpySurface() }
        let local = session.splitPaneIdentity
        let primary = session.paneIdentity
        let layout = PresentationLayout(panes: [originB, originA], primary: originB, axis: "horizontal", shown: false)

        #expect(store.applyRemoteLayout(layout, forSession: session.id, attach: lines).isEmpty)

        #expect(session.splitPaneIdentity == local)
        #expect(session.paneIdentity == primary)
        #expect(session.isSplit)
        #expect(session.splitAxis == .leftRight)
        let removed = PresentationLayout(panes: [originB], primary: originB, shown: false)
        _ = store.applyRemoteLayout(removed, forSession: session.id, attach: lines)
        #expect(store.canCloseRemovedRemotePane(primary, forSession: session.id) == !pending)
        #expect(!store.canCloseRemovedRemotePane(try #require(local), forSession: session.id))
    }

    @Test func aHiddenOriginSplitAttachesOnceShown() throws {
        let (store, session) = try attachedAlone()

        _ = store.applyRemoteLayout(PresentationLayout(panes: [originA, originB], primary: originA, axis: "vertical", shown: false),
                                    forSession: session.id, attach: lines)
        #expect(!session.hasSplit)
        #expect(lines.panes.isEmpty)

        _ = store.applyRemoteLayout(PresentationLayout(panes: [originA, originB], primary: originA, axis: "vertical", shown: true),
                                    forSession: session.id, attach: lines)
        #expect(session.hasSplit)
        #expect(session.isSplit)
        #expect(session.splitAxis == .leftRight)
    }

    @Test func anAsleepPairTakesTheOriginsSwapAxisAndVisibilityOnItsModel() throws {
        let (store, session) = try attached()
        let primary = session.paneIdentity
        let split = try #require(session.splitPaneIdentity)
        #expect(store.sleepRemoteRow(session.id, reason: .timer))

        _ = store.applyRemoteLayout(PresentationLayout(panes: [originB, originA], primary: originB, axis: "horizontal", shown: false),
                                    forSession: session.id, attach: lines)

        #expect(session.paneIdentity == split)
        #expect(session.splitPaneIdentity == primary)
        #expect(session.splitAxis == .topBottom)
        #expect(!session.isSplit)
        #expect(session.hasSplit)
        #expect(session.asleep)
    }

    @Test func anAsleepRowMapsASplitTheOriginAddsAndLeavesItsLineToTheWake() throws {
        let (store, session) = try attachedAlone()
        #expect(store.sleepRemoteRow(session.id, reason: .timer))

        _ = store.applyRemoteLayout(PresentationLayout(panes: [originA, originB], primary: originA, axis: "horizontal", shown: true),
                                    forSession: session.id, attach: lines)

        let split = try #require(session.splitPaneIdentity)
        #expect(session.hasSplit)
        #expect(session.isSplit)
        #expect(session.splitCommandWait)
        #expect(session.remotePresentation?.binding.localPane(forRemote: originB) == split)
        #expect(lines.panes.isEmpty)
        #expect(session.splitInitialCommand == nil)
        #expect(ZmxLeadBook.shared.states[split] == nil)
    }

    // regression: two rows of one origin session shared the origin's scratch UUID as their lead and reconnect key
    @Test func twoRowsOfOneOriginSessionKeyTheirScratchesApart() throws {
        let store = makeStore()
        let workspace = store.addWorkspace(name: "work")
        let rows = try (0..<2).map { _ in
            let row = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp", remoteHost: "origin"))
            row.surface = SpySurface()
            store.bindRemote(RemoteBinding(remoteSessionID: "origin", daemonsByLocalPane: [
                row.paneIdentity: ZmxSupport.daemonName(for: originA),
            ], presentationVersion: 1, origin: origin), forSession: row.id)
            return row
        }
        let scratch = UUID()

        for row in rows { _ = store.applyRemoteLayout(scratchLayout(scratch, shown: true), forSession: row.id, attach: lines) }

        let clients = rows.compactMap(\.scratchClientIdentity)
        #expect(clients.count == 2)
        #expect(Set(clients).count == 2)
        #expect(!clients.contains(scratch))
        #expect(rows.map(\.originScratch) == [scratch, scratch])
        #expect(rows.map { $0.paneIdentity(for: StatusPane.scratch) } == clients)
        #expect(rows.map { $0.paneToken(for: .scratch) } == clients.map(\.uuidString))
        #expect(zip(rows, clients).allSatisfy { $0.paneRole(forToken: $1.uuidString) == .scratch })
        #expect(lines.scratchLocals == clients)
        #expect(lines.scratches == [ZmxSupport.daemonName(for: scratch), ZmxSupport.daemonName(for: scratch)])
    }

    @Test func anAsleepRowKeepsTheScratchTheOriginShowsForItsWake() throws {
        let (store, session) = try attachedAlone(wakes: true)
        let scratch = UUID()
        #expect(store.sleepRemoteRow(session.id, reason: .timer))

        _ = store.applyRemoteLayout(scratchLayout(scratch, shown: true), forSession: session.id, attach: lines)
        store.attachOriginScratch(forSession: session.id, attach: lines)

        #expect(lines.scratches.isEmpty)
        #expect(session.scratchCommand == nil)
        #expect(!session.scratchActive)
        #expect(session.originScratch == scratch)
        #expect(session.scratchDaemon?.shown == true)
        #expect(store.wakeRemoteRow(session.id, reason: .shown, onScreen: true))

        store.attachOriginScratch(forSession: session.id, attach: lines)

        #expect(session.scratchActive)
        #expect(session.scratchCommand == "attach-scratch \(ZmxSupport.daemonName(for: scratch))")
        #expect(lines.scratchLocals == [try #require(session.scratchClientIdentity)])
    }

    @Test func aScratchTheOriginHidesAgainWhileTheRowSleepsStaysDownAtTheWake() throws {
        let (store, session) = try attachedAlone(wakes: true)
        let scratch = UUID()
        #expect(store.sleepRemoteRow(session.id, reason: .timer))
        _ = store.applyRemoteLayout(scratchLayout(scratch, shown: true), forSession: session.id, attach: lines)
        _ = store.applyRemoteLayout(scratchLayout(scratch, shown: false), forSession: session.id, attach: lines)
        #expect(store.wakeRemoteRow(session.id, reason: .shown, onScreen: true))

        store.attachOriginScratch(forSession: session.id, attach: lines)

        #expect(!session.scratchActive)
        #expect(session.scratchCommand == nil)
        #expect(lines.scratches.isEmpty)
        #expect(session.originScratch == scratch)
    }

    @Test func aWakeAttachesNoScratchOfAnOriginThatEndedTheSession() throws {
        let (store, session) = try attachedAlone(wakes: true)
        #expect(store.sleepRemoteRow(session.id, reason: .timer))
        _ = store.applyRemoteLayout(scratchLayout(UUID(), shown: true), forSession: session.id, attach: lines)
        _ = store.remoteSessionEnded(forSession: session.id)
        #expect(store.wakeRemoteRow(session.id, reason: .shown, onScreen: true))

        store.attachOriginScratch(forSession: session.id, attach: lines)

        #expect(!session.scratchActive)
        #expect(lines.scratches.isEmpty)
    }

    @Test func anOlderOriginLeavesTheScratchOfThisMac() throws {
        let (store, session) = try attachedAlone()
        session.scratchSurface = SpySurface()
        store.toggleScratch(session.id)

        _ = store.applyRemoteLayout(scratchLayout(nil, shown: nil), forSession: session.id, attach: lines)

        #expect(session.scratchSurface != nil)
        #expect(session.scratchActive)
        #expect(!session.scratchFollowsOrigin)
        #expect(session.originScratch == nil)
        #expect(session.remoteHost(for: .scratch) == nil)
    }
}
