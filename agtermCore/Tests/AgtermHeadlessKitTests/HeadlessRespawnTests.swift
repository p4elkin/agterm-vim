import Foundation
import Testing
import agtermCore
@testable import AgtermHeadlessKit

/// A viewer whose frames a test reads back.
@MainActor
private protocol Recorded: AnyObject {
    var bodies: [PresentationFrame.Body] { get }
}

extension HeadlessForwarderTests.Presenter: Recorded {}

@MainActor
@Suite(.serialized)
struct HeadlessRespawnTests {
    typealias Presenter = HeadlessForwarderTests.Presenter

    private func requests(_ presenter: some Recorded) -> [PresentationOverlay] {
        presenter.bodies.compactMap { if case .overlayRequest(let overlay) = $0 { overlay } else { nil } }
    }

    private func closes(_ presenter: Presenter) -> [String] {
        presenter.bodies.compactMap { if case .overlayClose(let change) = $0 { change.job } else { nil } }
    }

    private func command(_ fixture: HeadlessActionFixture, _ overlay: PresentationOverlay?) -> String? {
        overlay.flatMap { fixture.headless.overlayJobs.job($0.job)?.context.command }
    }

    /// A reader opened with `--respawn` over `pane`, claimed and running under `presenter`.
    private func running(_ fixture: HeadlessActionFixture, _ presenter: some Recorded, respawn: Bool = true, pane: String? = "right",
                         command: String = "agterm-chat-reader") async throws -> (job: String, helper: ActionTestStreams.Job) {
        if pane == "right", fixture.session.splitSurface == nil { _ = try fixture.split() }
        let opened = try await fixture.dispatch(.sessionOverlayOpen) {
            $0.command = command
            $0.pane = pane
            $0.respawn = respawn ? true : nil
        }
        #expect(opened.ok)
        let job = try #require(requests(presenter).last?.job)
        _ = await fixture.actions.serve(ControlRequest(cmd: .sessionOverlayJobRun, target: job), connection: -1)
        let helper = try #require(fixture.streams.jobs.last)
        try helper.report(.started)
        return (job, helper)
    }

    private func closeRequest(_ fixture: HeadlessActionFixture) -> ControlRequest {
        HeadlessRequests.request(.sessionOverlayClose, target: fixture.session.id.uuidString) { $0.pane = "right" }
    }

    @Test func aJobWhoseLinkDroppedOpensAgainForTheNextPresenter() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let asleep = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (job, helper) = try await running(fixture, asleep)

        asleep.disconnect()
        try helper.report(.canceled)
        #expect(fixture.session.remoteOverlays.slot(.right) == nil)

        let awake = try Presenter(fixture.headless.hub, session: fixture.session.id)

        let again = try #require(requests(awake).last)
        #expect(again.job != job)
        #expect(command(fixture, again) == "agterm-chat-reader")
        #expect(fixture.session.remoteOverlays.slot(.right)?.job == again.job)
    }

    @Test func aJobWaitingForAPresenterIsStillRunningUntilItReopensAndEnds() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let asleep = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, helper) = try await running(fixture, asleep)
        let result = HeadlessRequests.request(.sessionOverlayResult, target: fixture.session.id.uuidString) { $0.pane = "right" }

        asleep.disconnect()
        try helper.report(.canceled)
        #expect(await fixture.actions.respond(to: result).error == OverlayResultError.stillRunning)

        let awake = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let again = try #require(requests(awake).last)
        _ = await fixture.actions.serve(ControlRequest(cmd: .sessionOverlayJobRun, target: again.job), connection: -1)
        let reopened = try #require(fixture.streams.jobs.last)
        try reopened.report(.started)
        #expect(await fixture.actions.respond(to: result).error == OverlayResultError.stillRunning)
        try reopened.report(.exited(0))
        #expect(await fixture.actions.respond(to: result) == ControlResponse(ok: true, result: ControlResult(
            id: fixture.session.id.uuidString, exitCode: 0)))
    }

    @Test func aJobCanceledAfterTheNextPresenterArrivedOpensAgainAtOnce() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let asleep = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, helper) = try await running(fixture, asleep)
        asleep.disconnect()
        let awake = try Presenter(fixture.headless.hub, session: fixture.session.id)
        #expect(requests(awake).isEmpty)

        helper.onClose()

        #expect(requests(awake).count == 1)
    }

    @Test(arguments: [true, false])
    func aCloseOnTheMacEndsItForGoodInEitherOrder(_ closeFirst: Bool) async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let mac = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (job, helper) = try await running(fixture, mac)

        if closeFirst { mac.send(.overlayClosed(PresentationOverlayChange(job: job))) }
        try helper.report(.canceled)
        if !closeFirst { mac.send(.overlayClosed(PresentationOverlayChange(job: job))) }
        mac.disconnect()
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)

        #expect(requests(next).isEmpty)
        #expect(fixture.session.remoteOverlays.slot(.right) == nil)
    }

    @Test func aCloseOnTheOriginEndsItForGood() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let mac = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, helper) = try await running(fixture, mac)
        #expect(await fixture.actions.respond(to: closeRequest(fixture)).ok)
        try helper.report(.canceled)

        mac.disconnect()
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)

        #expect(requests(next).isEmpty)
    }

    @Test func theProgramsOwnExitEndsItForGood() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let mac = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, helper) = try await running(fixture, mac)
        try helper.report(.exited(0))

        mac.disconnect()
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)

        #expect(requests(next).isEmpty)
    }

    @Test func withoutRespawnALostLinkLeavesTheSlotEmpty() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let asleep = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, helper) = try await running(fixture, asleep, respawn: false)

        asleep.disconnect()
        try helper.report(.canceled)
        let awake = try Presenter(fixture.headless.hub, session: fixture.session.id)

        #expect(requests(awake).isEmpty)
    }

    @Test(arguments: [false, true])
    func aClosedSessionKeepsNoJobWaitingOrArmed(lostFirst: Bool) async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let asleep = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, helper) = try await running(fixture, asleep)
        if lostFirst {
            asleep.disconnect()
            try helper.report(.canceled)
        }

        #expect(try await fixture.dispatch(.sessionClose).ok)
        if !lostFirst {
            asleep.disconnect()
            try helper.report(.canceled)
        }

        #expect(!fixture.headless.respawns.isWaiting(session: fixture.session.id, pane: .right))
        #expect(fixture.headless.respawns.isEmpty)
    }

    @Test func aCloseWhileTheJobWaitsForAPresenterDropsIt() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let asleep = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, helper) = try await running(fixture, asleep)
        asleep.disconnect()
        try helper.report(.canceled)

        #expect(await fixture.actions.respond(to: closeRequest(fixture)).ok)
        let awake = try Presenter(fixture.headless.hub, session: fixture.session.id)

        #expect(requests(awake).isEmpty)
    }

    @Test(arguments: [true, false])
    func aPresenterTakeHandsTheReaderToTheNewPresenterInEitherOrder(_ closeFirst: Bool) async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let old = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (job, helper) = try await running(fixture, old)
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)

        next.send(.presenterTake)
        #expect(closes(old) == [job])
        if closeFirst { old.send(.overlayClosed(PresentationOverlayChange(job: job))) }
        try helper.report(.canceled)
        if !closeFirst { old.send(.overlayClosed(PresentationOverlayChange(job: job))) }

        let again = try #require(requests(next).last)
        #expect(requests(next).count == 1)
        #expect(fixture.session.remoteOverlays.slot(.right)?.job == again.job)
    }

    /// The Mac's stream drops and reconnects under a new generation while the job's ssh survives: the slot still names
    /// the old generation, and a take must still close the job on that Mac and hand it to the taker.
    @Test(arguments: [true, false])
    func aTakeAfterTheMacReconnectedHandsItsReaderOnInEitherOrder(_ closeFirst: Bool) async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let before = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (job, helper) = try await running(fixture, before)
        before.disconnect()
        let reconnected = try Presenter(fixture.headless.hub, session: fixture.session.id)
        #expect(fixture.session.remoteOverlays.slot(.right)?.job == job)
        let taker = try Presenter(fixture.headless.hub, session: fixture.session.id)

        taker.send(.presenterTake)
        #expect(closes(reconnected) == [job])
        #expect(closes(taker).isEmpty)
        if closeFirst { reconnected.send(.overlayClosed(PresentationOverlayChange(job: job))) }
        try helper.report(.canceled)
        if !closeFirst { reconnected.send(.overlayClosed(PresentationOverlayChange(job: job))) }

        let again = try #require(requests(taker).last)
        #expect(requests(taker).count == 1)
        #expect(command(fixture, again) == "agterm-chat-reader")
        #expect(fixture.session.remoteOverlays.slot(.right)?.job == again.job)
    }

    @Test func aLateCancelOpensAgainOnlyItsOwnJob() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let asleep = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, late) = try await running(fixture, asleep)
        asleep.disconnect()
        let mac = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (closed, helper) = try await running(fixture, mac, pane: "left")
        try helper.report(.canceled)

        try late.report(.canceled)
        mac.send(.overlayClosed(PresentationOverlayChange(job: closed)))

        #expect(requests(mac).count == 2)
        #expect(fixture.session.remoteOverlays.slot(.left) == nil)
    }

    @Test func aClosedSplitKeepsNoJob() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let mac = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, helper) = try await running(fixture, mac)

        #expect(try await fixture.dispatch(.sessionSplitClose).ok)
        try helper.report(.canceled)
        #expect(fixture.headless.respawns.isEmpty)
        _ = try fixture.split()
        mac.disconnect()
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)

        #expect(requests(next).isEmpty)
    }

    @Test func aPromotedSplitKeepsItsReaderAndTheClosedPrimaryDropsItsOwn() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let mac = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, right) = try await running(fixture, mac, command: "right-reader")
        let (_, left) = try await running(fixture, mac, pane: "left", command: "left-reader")

        fixture.headless.paneExited(.left, of: fixture.session, in: fixture.store)
        try left.report(.canceled)
        mac.disconnect()
        try right.report(.canceled)
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)

        #expect(requests(next).count == 1)
        #expect(command(fixture, requests(next).last) == "right-reader")
        #expect(fixture.session.remoteOverlays.slot(.left)?.job == requests(next).last?.job)
    }

    @Test func aSwapMovesTheReaderWithItsPane() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let mac = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, helper) = try await running(fixture, mac)

        #expect(try await fixture.dispatch(.sessionSwap).ok)
        mac.disconnect()
        try helper.report(.canceled)
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)

        let again = try #require(requests(next).last)
        #expect(fixture.session.remoteOverlays.slot(.left)?.job == again.job)
        #expect(fixture.session.remoteOverlays.slot(.right) == nil)
    }

    @Test func aLonePrimaryThatExitsKeepsNoJob() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let mac = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, helper) = try await running(fixture, mac, pane: nil)

        fixture.headless.paneExited(.left, of: fixture.session, in: fixture.store)
        try helper.report(.canceled)

        #expect(fixture.headless.respawns.isEmpty)
    }

    /// A presenter whose stream backs up on an overlay request, so the hub drops it as stalled.
    private final class Stalling: PresentationSink {
        var generation = 0
        func offer(_ frame: PresentationFrame) -> Bool {
            generation = frame.gen
            if case .overlayRequest = frame.body { return false }
            return true
        }
        func close(_: PresentationHub.CloseReason) {}
    }

    private func stalling(_ fixture: HeadlessActionFixture) throws {
        let hub = fixture.headless.hub
        let sink = Stalling()
        let id = try hub.subscribe(session: fixture.session.id, hello: PresentationHello(version: 1, kinds: ["forward"], mode: .presenter),
                                   sink: sink) { PresentationSnapshot(status: nil, hud: nil) }
        hub.receive(PresentationFrame(gen: sink.generation, rev: 0, body: .presenterAcquire), from: id)
    }

    @Test func anOpenWhoseRequestStallsThePresenterOpensAgainForTheNext() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        try stalling(fixture)
        #expect(fixture.headless.hub.presenter(of: fixture.session.id) != nil)
        _ = try fixture.split()

        #expect(try await fixture.dispatch(.sessionOverlayOpen) {
            $0.command = "agterm-chat-reader"
            $0.pane = "right"
            $0.respawn = true
        }.ok)
        #expect(fixture.headless.hub.presenter(of: fixture.session.id) == nil)
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)

        #expect(requests(next).count == 1)
    }

    @Test func aReopenThatStallsThePresenterKeepsEveryJobForTheNext() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let asleep = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, right) = try await running(fixture, asleep, command: "right-reader")
        let (_, left) = try await running(fixture, asleep, pane: "left", command: "left-reader")
        asleep.disconnect()
        try right.report(.canceled)
        try left.report(.canceled)

        try stalling(fixture)
        #expect(fixture.headless.hub.presenter(of: fixture.session.id) == nil)
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)

        #expect(Set(requests(next).compactMap { command(fixture, $0) }) == ["left-reader", "right-reader"])
    }

    @Test func aPlainOpenOnTheSlotDropsTheJobWaitingThere() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let mac = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, reader) = try await running(fixture, mac)
        try reader.report(.canceled)
        let (_, plain) = try await running(fixture, mac, respawn: false, command: "top")
        try plain.report(.exited(0))

        mac.disconnect()
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)

        #expect(requests(next).isEmpty)
    }

    @Test(arguments: [true, false])
    func aReaderHandedOnOpensAgainWhenItsPresenterTakesTheRoleBack(_ closeFirst: Bool) async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let old = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (job, helper) = try await running(fixture, old)
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)
        next.send(.presenterTake)
        #expect(closes(old) == [job])

        next.disconnect()
        #expect(fixture.headless.hub.presenter(of: fixture.session.id) != nil)
        if closeFirst { old.send(.overlayClosed(PresentationOverlayChange(job: job))) }
        try helper.report(.canceled)
        if !closeFirst { old.send(.overlayClosed(PresentationOverlayChange(job: job))) }

        let again = try #require(requests(old).last)
        #expect(requests(old).count == 2)
        #expect(fixture.session.remoteOverlays.slot(.right)?.job == again.job)
    }

    /// A presenter that takes overlay requests and closes until a test makes it stall on the next one.
    private final class Choking: PresentationSink, Recorded {
        var bodies: [PresentationFrame.Body] = []
        var stalls = false
        var stallsOnClose = false
        private var generation = 0

        init(_ hub: PresentationHub, session: UUID) throws {
            let id = try hub.subscribe(session: session, hello: PresentationHello(version: 1, kinds: ["forward"], mode: .presenter),
                                       sink: self) { PresentationSnapshot(status: nil, hud: nil) }
            hub.receive(PresentationFrame(gen: generation, rev: 0, body: .presenterAcquire), from: id)
        }

        func offer(_ frame: PresentationFrame) -> Bool {
            generation = frame.gen
            if stalls, case .overlayRequest = frame.body { return false }
            if stallsOnClose, case .overlayClose = frame.body { return false }
            bodies.append(frame.body)
            return true
        }

        func close(_: PresentationHub.CloseReason) {}
    }

    @Test func aNewOpenWhoseRequestStallsThePresenterReplacesTheJobWaitingThere() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let first = try Choking(fixture.headless.hub, session: fixture.session.id)
        let (_, reader) = try await running(fixture, first)
        try reader.report(.canceled)
        #expect(fixture.headless.respawns.isWaiting(session: fixture.session.id, pane: .right))
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)
        first.stalls = true

        #expect(try await fixture.dispatch(.sessionOverlayOpen) {
            $0.command = "top"
            $0.pane = "right"
            $0.respawn = true
        }.ok)

        #expect(requests(next).compactMap { command(fixture, $0) } == ["top"])
        #expect(fixture.session.remoteOverlays.slot(.right)?.job == requests(next).last?.job)
    }

    private func forwardedOpen(_ kind: String, _ fixture: HeadlessActionFixture, _ folder: HeadlessPagesTests.Folder) -> ControlRequest {
        HeadlessRequests.request(.sessionOverlayOpen, target: fixture.session.id.uuidString) {
            $0.pane = "right"
            switch kind {
            case "url": $0.url = "http://example.com"
            case "rebased": $0.rebased = true; $0.cwd = "/home/s/repo"
            default: $0.html = folder.path + "/report.html"
            }
        }
    }

    @Test(arguments: ["url", "rebased", "html"], [true, false])
    func aForwardedOpenOnTheSlotDropsTheJobWaitingThere(_ kind: String, _ opened: Bool) async throws {
        let folder = try HeadlessPagesTests.Folder()
        let fixture = try HeadlessActionFixture(pageHost: "127.0.0.1")
        defer { fixture.cleanUp() }
        let mac = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, reader) = try await running(fixture, mac)
        try reader.report(.canceled)
        #expect(fixture.headless.respawns.isWaiting(session: fixture.session.id, pane: .right))

        let answer = Task { await fixture.actions.respond(to: forwardedOpen(kind, fixture, folder)) }
        for _ in 0..<200 where mac.forwards.isEmpty { await Task.yield() }
        mac.reply(opened ? ControlResponse(ok: true, result: ControlResult(id: fixture.session.id.uuidString))
            : ControlResponse(ok: false, error: "slot taken"))
        #expect(await answer.value.ok == opened)

        #expect(fixture.headless.respawns.isWaiting(session: fixture.session.id, pane: .right) == !opened)
    }

    @Test(arguments: ["url", "rebased", "html"])
    func aForwardedOpenWhosePresenterGoesSilentReplacesTheJobWaitingThere(_ kind: String) async throws {
        let folder = try HeadlessPagesTests.Folder()
        let fixture = try HeadlessActionFixture(pageHost: "127.0.0.1")
        defer { fixture.cleanUp() }
        fixture.headless.forwarder = HeadlessForwarder(hub: fixture.headless.hub, deadline: 0.2)
        let silent = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, reader) = try await running(fixture, silent)
        try reader.report(.canceled)
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)

        let answer = Task { await fixture.actions.respond(to: forwardedOpen(kind, fixture, folder)) }
        for _ in 0..<200 where next.forwards.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        next.reply(ControlResponse(ok: true, result: ControlResult(id: fixture.session.id.uuidString)))
        #expect(await answer.value.ok)

        #expect(requests(next).isEmpty)
        #expect(!fixture.headless.respawns.isWaiting(session: fixture.session.id, pane: .right))
    }

    @Test func aCloseThatStallsTheDepartingPresenterReachesNoOtherViewer() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let departing = try Choking(fixture.headless.hub, session: fixture.session.id)
        let (_, right) = try await running(fixture, departing, command: "right-reader")
        let (_, left) = try await running(fixture, departing, pane: "left", command: "left-reader")
        let taker = try Presenter(fixture.headless.hub, session: fixture.session.id)
        departing.stallsOnClose = true

        taker.send(.presenterTake)
        #expect(fixture.headless.hub.presenter(of: fixture.session.id) != nil)
        #expect(closes(taker).isEmpty)

        try right.report(.canceled)
        try left.report(.canceled)
        #expect(Set(requests(taker).compactMap { command(fixture, $0) }) == ["left-reader", "right-reader"])
    }
}
