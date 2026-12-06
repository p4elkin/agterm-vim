import Foundation
import Testing
import agtermCore
@testable import AgtermHeadlessKit

@MainActor
@Suite(.serialized)
struct HeadlessRespawnTests {
    typealias Presenter = HeadlessForwarderTests.Presenter

    private func requests(_ presenter: Presenter) -> [PresentationOverlay] {
        presenter.bodies.compactMap { if case .overlayRequest(let overlay) = $0 { overlay } else { nil } }
    }

    /// A reader opened with `--respawn` over the right pane, claimed and running under `presenter`.
    private func running(_ fixture: HeadlessActionFixture, _ presenter: Presenter, respawn: Bool = true) async throws
        -> (job: String, helper: ActionTestStreams.Job) {
        if fixture.session.splitSurface == nil { _ = try fixture.split() }
        let opened = try await fixture.dispatch(.sessionOverlayOpen) {
            $0.command = "agterm-chat-reader"
            $0.pane = "right"
            $0.respawn = respawn ? true : nil
        }
        #expect(opened.ok)
        let job = try #require(requests(presenter).last?.job)
        _ = await fixture.actions.serve(ControlRequest(cmd: .sessionOverlayJobRun, target: job), connection: -1)
        let helper = try #require(fixture.streams.jobs.last)
        try helper.report(.started)
        return (job, helper)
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
        #expect(fixture.headless.overlayJobs.job(again.job)?.context.command == "agterm-chat-reader")
        #expect(fixture.session.remoteOverlays.slot(.right)?.job == again.job)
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

    @Test func aCloseOnTheOriginOrTheProgramsOwnExitEndsItForGood() async throws {
        let fixture = try HeadlessActionFixture()
        defer { fixture.cleanUp() }
        let mac = try Presenter(fixture.headless.hub, session: fixture.session.id)
        let (_, closed) = try await running(fixture, mac)
        #expect(try await fixture.dispatch(.sessionOverlayClose) { $0.pane = "right" }.ok)
        try closed.report(.canceled)
        let (_, exited) = try await running(fixture, mac)
        try exited.report(.exited(0))
        let before = requests(mac).count

        mac.disconnect()
        let next = try Presenter(fixture.headless.hub, session: fixture.session.id)

        #expect(requests(next).isEmpty)
        #expect(requests(mac).count == before)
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

        #expect(try await fixture.dispatch(.sessionOverlayClose) { $0.pane = "right" }.ok)
        let awake = try Presenter(fixture.headless.hub, session: fixture.session.id)

        #expect(requests(awake).isEmpty)
    }
}
