import Foundation
import Observation
import Testing

@testable import agtermCore

@MainActor
struct RemotePresentationStateTests {
    static let remoteLeft = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
    static let remoteRight = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000002")!

    @Test func addingAPaneKeepsTheBindingAndMapsBothWays() {
        let localA = UUID(), localB = UUID()
        let origin = RemoteBinding.Origin(host: "origin",
            endpoint: ControlZmxEndpoint(executable: "/zmx", socketDirectory: "/tmp/z"), sessionName: "work")
        let binding = RemoteBinding(remoteSessionID: "s1",
            daemonsByLocalPane: [localA: ZmxSupport.daemonName(for: Self.remoteLeft)], presentationVersion: 1, origin: origin)
        let grown = binding.adding(localPane: localB, daemon: ZmxSupport.daemonName(for: Self.remoteRight))
        #expect(grown.remoteSessionID == binding.remoteSessionID)
        #expect(grown.presentationVersion == binding.presentationVersion)
        #expect(grown.origin == origin)
        #expect(grown.localPane(forRemote: Self.remoteLeft) == localA)
        #expect(grown.localPane(forRemote: Self.remoteRight) == localB)
        #expect(grown.remotePane(forLocal: localA) == Self.remoteLeft)
        #expect(grown.remotePane(forLocal: localB) == Self.remoteRight)
        #expect(grown.daemon(forLocalPane: localA) == binding.daemon(forLocalPane: localA))
        #expect(grown.daemon(forLocalPane: localB) == ZmxSupport.daemonName(for: Self.remoteRight))
        #expect(binding.localPane(forRemote: Self.remoteRight) == nil)
    }

    private func attached(version: Int? = 1, split: Bool = true, store: AppStore? = nil) throws -> (AppStore, Session) {
        let store = store ?? makeStore()
        let ws = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: ws.id, cwd: "/tmp", remoteHost: "buildbox"))
        if split { store.toggleSplit(session.id) }
        var daemons = [session.paneIdentity: ZmxSupport.daemonName(for: Self.remoteLeft)]
        if let local = session.splitPaneIdentity { daemons[local] = ZmxSupport.daemonName(for: Self.remoteRight) }
        store.bindRemote(RemoteBinding(remoteSessionID: "s1", daemonsByLocalPane: daemons,
                                       presentationVersion: version), forSession: session.id)
        return (store, session)
    }

    private func status(_ status: AgentStatus, pane: PresentationPane?) -> PresentationStatus {
        PresentationStatus(status: status, blink: true, color: "#ff8800", shape: .star, pane: pane, changedAt: nil)
    }

    @Test func aMirroredNoteLandsOnTheFarRow() throws {
        let (store, session) = try attached()
        var mirrored = status(.blocked, pane: .identity(Self.remoteRight))
        mirrored.note = "perm: Bash"

        store.applyRemoteStatus(mirrored, forSession: session.id)

        #expect(session.agentIndicator.note == "perm: Bash")
    }

    @Test(arguments: ["two\nlines", String(repeating: "x", count: 257), "  "])
    func anInvalidMirroredNoteIsDroppedAndTheStatusKept(_ note: String) throws {
        let (store, session) = try attached()
        var mirrored = status(.blocked, pane: nil)
        mirrored.note = note

        store.applyRemoteStatus(mirrored, forSession: session.id)

        #expect(session.agentIndicator.status == .blocked)
        #expect(session.agentIndicator.note == nil)
    }

    @Test func theOriginPublishesItsNote() throws {
        let store = makeStore()
        let ws = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: ws.id, cwd: "/repo"))
        store.setAgentIndicator(AgentIndicator(status: .active, note: "tool: Bash"), forSession: session.id)

        #expect(store.presentationStatus(of: session)?.note == "tool: Bash")
    }

    #if canImport(Darwin) // the markdown parser is Foundation's on Darwin only

    #endif

    #if canImport(Darwin) // the markdown parser is Foundation's on Darwin only

    #endif

    @Test func losingTheStreamClearsTheMirroredStatus() throws {
        let (store, session) = try attached()
        store.setRemoteConnection(.connected, forSession: session.id)
        store.applyRemoteStatus(status(.blocked, pane: nil), forSession: session.id)

        store.setRemoteConnection(.failed("connection reset"), forSession: session.id)

        #expect(session.agentIndicator.status == .idle)
        #expect(session.remotePresentation?.connection == .failed("connection reset"))
    }

    nonisolated static let refusal = "sign_and_send_pubkey: signing failed for ED25519 \"secretive\" from agent: agent refused operation"
    nonisolated static let denied = "me@buildbox: Permission denied (publickey)."

    @Test(arguments: [(255, [refusal, denied], true), (255, [refusal], false), (255, [denied], false), (1, [refusal, denied], false)])
    func onlyALoginFailedByAnAgentRefusalPausesTheStream(status: Int32, stderr: [String], refused: Bool) {
        #expect(RemotePresentationConnection.refusedByAgent(exitStatus: status, stderr: stderr) == refused)
    }

    @Test func aPageChannelWriteKeepsTheStreamPauseAndItsNotice() throws {
        let (store, session) = try attached()
        store.setRemoteStreamPaused(true, forSession: session.id)

        store.setRemoteConnection(.connected, forSession: session.id)

        #expect(session.remoteStreamPaused)
        #expect(session.remoteRowNotice != nil)
        #expect(store.presentationNode(of: session)?.paused == true)
    }

    private func handedOver(pane: PresentationPane? = nil) -> PresentationAsk {
        PresentationAsk(PendingAsk(id: UUID().uuidString, title: "deploy?",
                                   buttons: [ControlAskButton(id: "yes", label: "Yes"), ControlAskButton(id: "no", label: "No")]),
                        pane: pane, owner: 4)
    }

    @Test func aHandedOverAskIsShownOverTheMappedPaneAsAReplica() throws {
        let (store, session) = try attached()
        let ask = handedOver(pane: .identity(Self.remoteRight))

        #expect(store.presentReplicaAsk(ask, forSession: session.id) { _ in })

        #expect(session.askPending?.id == ask.id)
        #expect(session.askPaneIdentity == session.splitPaneIdentity)
        #expect(session.askReplica)
        #expect(store.controlTree().workspaces[0].sessions[0].ask == ControlSessionAsk(id: ask.id, pane: "right", replica: true))
    }

    @Test func aChoiceReplicaSendsTheSelectionAndItsCancelButtonSendsNoButton() throws {
        let (store, session) = try attached()
        let buttons = [ControlAskButton(id: "ok", label: "OK"), ControlAskButton(id: "cancel", label: "Cancel")]
        let form = AskForm.choices(AskChoiceForm(choices: [ControlAskChoice(id: "a", label: "A"), ControlAskChoice(id: "b", label: "B")],
                                                 multiple: true))
        for (button, expected) in [(0, PresentationAskAnswer(id: "", owner: 4, button: "ok", selected: ["b"])),
                                   (1, PresentationAskAnswer(id: "", owner: 4, button: nil))] {
            let ask = PresentationAsk(PendingAsk(id: UUID().uuidString, title: "pick", buttons: buttons, form: form, cancelID: "cancel"),
                                      pane: nil, owner: 4)
            var sent: [PresentationFrame.Body] = []
            #expect(store.presentReplicaAsk(ask, forSession: session.id) { sent.append($0) })
            session.updateAskDraft(id: ask.id) { $0.toggle(at: 1) }
            session.answerAsk(id: ask.id, buttonAt: button)
            var answer = expected
            answer.id = ask.id
            #expect(sent == [.askResolve(answer)])
        }
    }

    @Test func losingTheStreamTakesTheReplicaDownWithoutAnswering() throws {
        let (store, session) = try attached()
        store.setRemoteConnection(.connected, forSession: session.id)
        let ask = handedOver()
        var sent: [PresentationFrame.Body] = []
        #expect(store.presentReplicaAsk(ask, forSession: session.id) { sent.append($0) })

        store.setRemoteConnection(.failed("exit 255"), forSession: session.id)

        #expect(session.askPending == nil)
        #expect(sent.isEmpty)
    }

    static let runJob = "ssh -tt buildbox run-job j1"

    private func overlay(job: String = "j1", pane: PresentationPane? = nil, size: Int? = nil, points: OverlayPointSize = OverlayPointSize(),
                         wait: Bool = false, follow: Bool = false) -> PresentationOverlay {
        PresentationOverlay(job: job, pane: pane, sizePercent: size, points: points, backgroundColor: "#102030", follow: follow,
                            wait: wait)
    }

    private final class Closed { var jobs: [String] = [] }

    @discardableResult
    private func show(_ overlay: PresentationOverlay, in store: AppStore, _ session: Session, closed: Closed = Closed()) -> Bool {
        store.presentReplicaOverlay(overlay, command: Self.runJob, forSession: session.id) { closed.jobs.append($0) }
    }

    @Test func aPaneOverlayCoversTheMappedPaneOnly() throws {
        let (store, session) = try attached()

        #expect(show(overlay(pane: .identity(Self.remoteRight)), in: store, session))

        #expect(session.paneOverlay(.right)?.command == Self.runJob)
        #expect(session.paneOverlay(.right)?.replica?.job == "j1")
        #expect(!session.overlayActive)
        let node = store.controlTree().workspaces[0].sessions[0]
        #expect(!node.overlay)
        #expect(node.paneOverlays == ["right"])
    }

    @Test func aPaneOverlayClosedHereOrWithItsPaneTellsTheOrigin() throws {
        let (store, session) = try attached()
        let closed = Closed()
        show(overlay(pane: .identity(Self.remoteRight)), in: store, session, closed: closed)
        store.closePaneOverlay(session.id, pane: .right)
        show(overlay(pane: .identity(Self.remoteRight)), in: store, session, closed: closed)

        store.closeSplit(session.id)

        #expect(closed.jobs == ["j1", "j1"])
    }

    @Test(arguments: [false, true])
    func aRunningOverlayOutlivesTheStreamAndClosesWhenItsJobEnds(_ reconnected: Bool) throws {
        let (store, session) = try attached()
        store.setRemoteConnection(.connected, forSession: session.id)
        show(overlay(pane: .identity(Self.remoteRight), wait: true), in: store, session)

        store.setRemoteConnection(.failed("exit 255"), forSession: session.id)
        #expect(session.paneOverlay(.right) != nil)
        if reconnected { store.setRemoteConnection(.connected, forSession: session.id) }
        store.replicaOverlayHeld(forSession: session.id, pane: .right)

        #expect(session.paneOverlay(.right) == nil)
    }

    @Test(arguments: [false, true])
    func anOverlayCutOffFromItsStreamGivesItsSlotToTheOriginsNextJob(_ paneReplica: Bool) throws {
        let (store, session) = try attached()
        store.setRemoteConnection(.connected, forSession: session.id)
        let closed = Closed()
        let pane: PresentationPane? = paneReplica ? .identity(Self.remoteRight) : nil
        show(overlay(pane: pane), in: store, session, closed: closed)
        store.setRemoteConnection(.failed("exit 255"), forSession: session.id)
        store.setRemoteConnection(.connected, forSession: session.id)

        #expect(show(overlay(job: "j2", pane: pane), in: store, session, closed: closed))

        #expect(closed.jobs == ["j1"])
        #expect(session.overlayReplicas.map(\.replica.job) == ["j2"])
        #expect(session.overlayReplicas.first?.replica.orphaned == false)
    }

    /// agterm-server re-offers a withdrawn job under its old id: the orphan's close is no news to the origin.
    @Test(arguments: [false, true])
    func anOrphanReplacedByItsOwnJobReportsNoClose(_ paneReplica: Bool) throws {
        let (store, session) = try attached()
        store.setRemoteConnection(.connected, forSession: session.id)
        let closed = Closed()
        let pane: PresentationPane? = paneReplica ? .identity(Self.remoteRight) : nil
        show(overlay(pane: pane), in: store, session, closed: closed)
        store.setRemoteConnection(.failed("exit 255"), forSession: session.id)
        store.setRemoteConnection(.connected, forSession: session.id)

        #expect(show(overlay(pane: pane), in: store, session, closed: closed))

        #expect(closed.jobs.isEmpty)
        #expect(session.overlayReplicas.map(\.replica.job) == ["j1"])
        #expect(session.overlayReplicas.first?.replica.orphaned == false)
    }

    @Test func aLiveOverlayStillRefusesTheOriginsNextJob() throws {
        let (store, session) = try attached()
        store.setRemoteConnection(.connected, forSession: session.id)
        show(overlay(), in: store, session)

        #expect(!show(overlay(job: "j2"), in: store, session))
        #expect(session.overlayReplica?.job == "j1")
    }

    @Test func aBindingKeepsItsOriginWhenItGrows() {
        let endpoint = ControlZmxEndpoint(executable: "/zmx", socketDirectory: "/tmp/z")
        let origin = RemoteBinding.Origin(host: "origin", endpoint: endpoint, sessionName: "work")
        let binding = RemoteBinding(remoteSessionID: "s1", daemonsByLocalPane: [:], presentationVersion: 1, origin: origin)
        let grown = binding.adding(localPane: UUID(), daemon: ZmxSupport.daemonName(for: Self.remoteLeft))
        #expect(grown.origin == origin)
    }

    @Test func rowStateKeepsOtherPresentationStateAndOverridesTheStreamNotice() throws {
        let (store, session) = try attached()
        store.setRemoteMode(.presenter, forSession: session.id)
        store.setRemoteConnection(.connected, forSession: session.id)
        var expected = try #require(session.remotePresentation)
        #expect(expected.rowState == .attached)
        for state in [RemoteRowState.disconnected, .endedOnHost, .attached] {
            expected.rowState = state
            store.setRemoteRowState(state, forSession: session.id)
            #expect(session.remotePresentation == expected)
            #expect(session.remotePresentation?.rowNotice(host: "p4linux") == state.rowNotice(host: "p4linux"))
        }
        store.setRemoteConnection(.connecting, forSession: session.id)
        #expect(session.remotePresentation?.rowNotice(host: "p4linux") == RemotePresentationConnection.connecting.rowNotice(host: "p4linux"))
        store.setRemoteRowState(.endedOnHost, forSession: session.id)
        #expect(session.remotePresentation?.rowNotice(host: "p4linux") == "Ended on p4linux. Close the row to remove it")
        store.setRemoteRowState(.disconnected, forSession: UUID())
    }

    @Test func aStreamTheOriginServesAgainEndsAnEndedOnHostStateOnly() throws {
        let (store, session) = try attached()
        store.setRemoteRowState(.endedOnHost, forSession: session.id)
        store.setRemoteConnection(.connected, forSession: session.id)
        #expect(session.remotePresentation?.rowState == .attached)

        store.setRemoteRowState(.disconnected, forSession: session.id)
        store.setRemoteConnection(.failed("exit 255"), forSession: session.id)
        store.setRemoteConnection(.connected, forSession: session.id)
        #expect(session.remotePresentation?.rowState == .disconnected)
    }

    private final class OriginFrames {
        var bodies: [PresentationFrame.Body] = []
        var accepts = true
    }

    private func presenting(_ store: AppStore, _ session: Session, accepts: Bool = true) -> OriginFrames {
        let frames = OriginFrames()
        frames.accepts = accepts
        session.remotePresentation?.mode = .presenter
        store.onOriginFrame = { _, body in
            guard frames.accepts else { return false }
            frames.bodies.append(body)
            return true
        }
        return frames
    }

    @Test func typingOnABridgedStatusCarriesThisMacsReset() throws {
        let (store, session) = try attached()
        let frames = presenting(store, session)
        store.applyRemoteStatus(status(.completed, pane: .identity(Self.remoteLeft)), forSession: session.id)

        #expect(store.forwardStatusKeystroke(.other, pane: .left, reset: .never, forSession: session.id))
        #expect(store.forwardStatusKeystroke(.interrupt, pane: .left, reset: .never, forSession: session.id))

        #expect(session.agentIndicator.status == .completed)
        #expect(frames.bodies == [
            .statusClear(PresentationStatusClear(reason: .key, pane: .identity(Self.remoteLeft), reset: .never)),
            .statusClear(PresentationStatusClear(reason: .interrupt, pane: .identity(Self.remoteLeft), reset: .never)),
        ])
    }

    // a key in the other pane spent the once-per-status allowance and the owner's first key never reached the origin
    @Test func typingInTheOtherPaneLeavesTheOwnersFirstKeyToTheOrigin() throws {
        let (viewer, session) = try attached()
        let origin = makeStore()
        let ws = origin.addWorkspace(name: "work")
        let originSession = try #require(origin.addSession(toWorkspace: ws.id, cwd: "/repo"))
        origin.toggleSplit(originSession.id)
        origin.setAgentIndicator(AgentIndicator(status: .blocked, statusPane: .left), forSession: originSession.id)
        session.remotePresentation?.mode = .presenter
        viewer.onOriginFrame = { _, body in
            guard case .statusClear(var clear) = body else { return false }
            if clear.pane == .identity(Self.remoteLeft) { clear.pane = .identity(originSession.paneIdentity) }
            if clear.pane == .identity(Self.remoteRight) { clear.pane = originSession.splitPaneIdentity.map { .identity($0) } }
            origin.applyPresenterClear(clear, forSession: originSession.id, reset: .firstKey)
            return true
        }
        viewer.applyRemoteStatus(status(.blocked, pane: .identity(Self.remoteLeft)), forSession: session.id)

        #expect(!viewer.forwardStatusKeystroke(.other, pane: .right, forSession: session.id))
        #expect(originSession.agentIndicator.status == .blocked)
        #expect(viewer.forwardStatusKeystroke(.other, pane: .left, forSession: session.id))
        #expect(originSession.agentIndicator.status == .idle)
    }
}
