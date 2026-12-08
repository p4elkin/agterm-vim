import Foundation
import Testing
@testable import agtermCore

@MainActor
struct HtmlPageOutcomesTests {
    let store = makeStore()
    let session: Session
    let outcomes = HtmlPageOutcomes.shared

    init() throws {
        let workspace = store.addWorkspace(name: "work")
        session = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp"))
    }

    private func open(pane: OverlayPane? = nil) throws -> UUID {
        let overlay = HtmlOverlay(source: .file(path: "/tmp/a/pick.html", grantRoot: nil))
        #expect(store.openHtmlOverlay(session.id, pane: pane, overlay: overlay, sizePercent: nil) == nil)
        return overlay.id
    }

    private func state(_ id: UUID) -> ControlHtmlPageOutcomeState? { outcomes.outcome(for: id)?.outcome }

    @Test func anOpenPageIsPendingAndARefusedOpenRegistersNothing() throws {
        let id = try open()
        #expect(state(id) == .pending)
        let refused = HtmlOverlay(source: .file(path: "/tmp/a/second.html", grantRoot: nil))
        #expect(store.openHtmlOverlay(session.id, pane: nil, overlay: refused, sizePercent: nil) == .alreadyOpen)
        #expect(outcomes.outcome(for: refused.id) == nil)
    }

    @Test func submitRecordsTheValueAndClosesThePage() throws {
        let id = try open()
        #expect(store.submitHtmlOverlay(session.id, pane: nil, value: "feature-x") == nil)
        #expect(outcomes.outcome(for: id) == ControlHtmlPageOutcome(pageID: id.uuidString, outcome: .submitted,
                                                                    value: "feature-x"))
        #expect(!session.overlayActive)
    }

    @Test func settleCopiesAnotherMacsSubmissionAndDismissesOtherwise() throws {
        let answered = try open()
        outcomes.settle(answered, like: ControlHtmlPageOutcome(pageID: "origin", outcome: .submitted, value: "yes"))
        #expect(outcomes.outcome(for: answered) == ControlHtmlPageOutcome(pageID: answered.uuidString, outcome: .submitted, value: "yes"))

        store.closeOverlay(session.id)
        let unknown = try open()
        outcomes.settle(unknown, like: nil)
        #expect(state(unknown) == .dismissed)
    }

    @Test func anEmptyOrMultilineValueIsARealAnswer() throws {
        let first = try open()
        #expect(store.submitHtmlOverlay(session.id, pane: nil, value: "") == nil)
        #expect(outcomes.outcome(for: first)?.value == "")
        let second = try open()
        #expect(store.submitHtmlOverlay(session.id, pane: nil, value: "a\nb") == nil)
        #expect(outcomes.outcome(for: second)?.value == "a\nb")
    }

    @Test func submitWithoutAPageIsRefused() {
        #expect(store.submitHtmlOverlay(session.id, pane: nil, value: "x") == .noOverlay)
        #expect(store.submitHtmlOverlay(UUID(), pane: nil, value: "x") == .unknownSession)
    }

    @Test func aCloseAnswersDismissedWithTheLastDraftAndASubmitIgnoresIt() throws {
        let closed = try open()
        #expect(store.draftHtmlOverlay(session.id, pane: nil, value: "first") == nil)
        #expect(store.draftHtmlOverlay(session.id, pane: nil, value: "second") == nil)
        #expect(state(closed) == .pending)
        #expect(session.overlayActive)
        #expect(store.closeOverlay(session.id))
        #expect(outcomes.outcome(for: closed) == ControlHtmlPageOutcome(pageID: closed.uuidString, outcome: .dismissed, value: "second"))

        let submitted = try open()
        #expect(store.draftHtmlOverlay(session.id, pane: nil, value: "draft") == nil)
        #expect(store.submitHtmlOverlay(session.id, pane: nil, value: "final") == nil)
        #expect(outcomes.outcome(for: submitted)?.value == "final")
    }

    @Test func anEmptyDraftDropsTheKeptOne() throws {
        let id = try open()
        #expect(store.draftHtmlOverlay(session.id, pane: nil, value: "notes") == nil)
        #expect(store.draftHtmlOverlay(session.id, pane: nil, value: "") == nil)
        #expect(store.closeOverlay(session.id))
        #expect(outcomes.outcome(for: id) == ControlHtmlPageOutcome(pageID: id.uuidString, outcome: .dismissed))
    }

    @Test func aDraftNeedsAWaitingPage() throws {
        #expect(store.draftHtmlOverlay(session.id, pane: nil, value: "x") == .noOverlay)
        #expect(store.draftHtmlOverlay(UUID(), pane: nil, value: "x") == .unknownSession)
        let id = try open()
        #expect(store.closeOverlay(session.id))
        #expect(!outcomes.draft(id, value: "late"))
        #expect(outcomes.outcome(for: id)?.value == nil)
    }

    @Test func settleKeepsTheDraftAnotherMacDismissedWith() throws {
        let id = try open()
        outcomes.settle(id, like: ControlHtmlPageOutcome(pageID: "origin", outcome: .dismissed, value: "typed"))
        #expect(outcomes.outcome(for: id) == ControlHtmlPageOutcome(pageID: id.uuidString, outcome: .dismissed, value: "typed"))
    }

    @Test func sendKeepsLastSnapshotAndCountsWhilePending() throws {
        let id = try open()
        #expect(store.sendHtmlOverlay(session.id, pane: nil, value: "one") == nil)
        #expect(store.sendHtmlOverlay(session.id, pane: nil, value: "") == nil)
        #expect(store.sendHtmlOverlay(session.id, pane: nil, value: "three") == nil)
        #expect(session.overlayActive)
        #expect(outcomes.outcome(for: id) == ControlHtmlPageOutcome(pageID: id.uuidString, outcome: .pending, sends: 3, sent: "three"))
        #expect(store.sendHtmlOverlay(session.id, pane: nil, value: "") == nil)
        #expect(outcomes.outcome(for: id) == ControlHtmlPageOutcome(pageID: id.uuidString, outcome: .pending, sends: 4, sent: ""))
    }

    @Test func pendingBeforeAnySendEncodesWithoutSendFields() throws {
        let id = try open()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let wire = String(decoding: try encoder.encode(try #require(outcomes.outcome(for: id))), as: UTF8.self)
        #expect(wire == #"{"outcome":"pending","pageID":"\#(id.uuidString)"}"#)
    }

    @Test func sendOnEndedPageIsRefused() throws {
        #expect(store.sendHtmlOverlay(session.id, pane: nil, value: "x") == .noOverlay)
        #expect(store.sendHtmlOverlay(UUID(), pane: nil, value: "x") == .unknownSession)
        let id = try open()
        #expect(store.closeOverlay(session.id))
        #expect(!outcomes.send(id, value: "late"))
        #expect(outcomes.outcome(for: id) == ControlHtmlPageOutcome(pageID: id.uuidString, outcome: .dismissed))
    }

    @Test func submitAndDismissDropTheSentSnapshot() throws {
        let submitted = try open()
        #expect(store.sendHtmlOverlay(session.id, pane: nil, value: "sent") == nil)
        #expect(store.submitHtmlOverlay(session.id, pane: nil, value: "final") == nil)
        #expect(outcomes.outcome(for: submitted) == ControlHtmlPageOutcome(pageID: submitted.uuidString, outcome: .submitted, value: "final"))

        let dismissed = try open()
        #expect(store.sendHtmlOverlay(session.id, pane: nil, value: "sent") == nil)
        #expect(store.closeOverlay(session.id))
        #expect(outcomes.outcome(for: dismissed) == ControlHtmlPageOutcome(pageID: dismissed.uuidString, outcome: .dismissed))
    }

    @Test func sendOnAReplicaPageNamesSend() throws {
        let replica = HtmlOverlay(source: .file(path: "/tmp/a/pick.html", grantRoot: nil), replicaOf: UUID())
        #expect(store.openHtmlOverlay(session.id, pane: nil, overlay: replica, sizePercent: nil) == nil)

        let failure = store.sendHtmlOverlay(session.id, pane: nil, value: "x")

        #expect(failure == .replica)
        #expect(failure?.message(for: .sessionOverlaySend) == "send on the Mac that opened the page")
        #expect(failure?.message(for: .sessionOverlaySubmit) == OverlayHtmlError.replicaSubmit)
    }

    @Test func draftOnAReplicaPageNamesDraft() throws {
        let replica = HtmlOverlay(source: .file(path: "/tmp/a/pick.html", grantRoot: nil), replicaOf: UUID())
        #expect(store.openHtmlOverlay(session.id, pane: nil, overlay: replica, sizePercent: nil) == nil)

        let failure = store.draftHtmlOverlay(session.id, pane: nil, value: "x")

        #expect(failure == .replica)
        #expect(failure?.message(for: .sessionOverlayDraft) == "draft on the Mac that opened the page")
    }

    @Test func settleTreatsPendingWithSendsAsNoDraft() throws {
        let id = try open()
        outcomes.settle(id, like: ControlHtmlPageOutcome(pageID: "origin", outcome: .pending, sends: 2, sent: "notes"))
        #expect(outcomes.outcome(for: id) == ControlHtmlPageOutcome(pageID: id.uuidString, outcome: .dismissed))
    }

    @Test func closingAPendingPageRecordsDismissed() throws {
        let id = try open()
        #expect(store.closeOverlay(session.id))
        #expect(state(id) == .dismissed)
        #expect(outcomes.outcome(for: id)?.value == nil)
    }

    @Test func aPaneSlotPageSubmitsAndDismissesLikeTheSessionSlot() throws {
        store.toggleSplit(session.id)
        session.surface = SpySurface(paneToken: "left")
        session.splitSurface = SpySurface(paneToken: "right")
        let submitted = try open(pane: .right)
        #expect(store.submitHtmlOverlay(session.id, pane: .right, value: "r") == nil)
        #expect(state(submitted) == .submitted)
        let dismissed = try open(pane: .right)
        #expect(store.closePaneOverlay(session.id, pane: .right))
        #expect(state(dismissed) == .dismissed)
    }

    @Test func eachTransitionHappensOnce() {
        let outcomes = HtmlPageOutcomes()
        let id = UUID()
        outcomes.register(id)
        #expect(outcomes.submit(id, value: "first"))
        #expect(!outcomes.submit(id, value: "second"))
        outcomes.dismiss(id)
        #expect(outcomes.outcome(for: id)?.outcome == .submitted)
        #expect(outcomes.outcome(for: id)?.value == "first")
        let unknown = UUID()
        #expect(!outcomes.submit(unknown, value: "x"))
        outcomes.dismiss(unknown)
        #expect(outcomes.outcome(for: unknown) == nil)
    }

    @Test func theResultReplyCarriesTheOutcomeOrNamesAnUnknownPage() {
        let outcomes = HtmlPageOutcomes()
        let id = UUID()
        outcomes.register(id)
        #expect(outcomes.submit(id, value: "v"))
        let expected = ControlHtmlPageOutcome(pageID: id.uuidString, outcome: .submitted, value: "v")
        #expect(outcomes.response(for: id) == ControlResponse(ok: true, result: ControlResult(pageOutcome: expected)))
        #expect(outcomes.response(for: UUID()) == ControlResponse(ok: false, error: OverlayHtmlError.unknownPage))
    }

    @Test func aReadNeverConsumesTheOutcome() {
        let outcomes = HtmlPageOutcomes()
        let id = UUID()
        outcomes.register(id)
        outcomes.dismiss(id)
        #expect(outcomes.outcome(for: id)?.outcome == .dismissed)
        #expect(outcomes.outcome(for: id)?.outcome == .dismissed)
    }

    @Test func retentionEvictsOldFinishedOutcomesButNeverAPendingOne() {
        let outcomes = HtmlPageOutcomes()
        let waiting = UUID()
        outcomes.register(waiting)
        let finished = (0..<(HtmlPageOutcomes.retainedLimit + 1)).map { _ in UUID() }
        for id in finished {
            outcomes.register(id)
            outcomes.dismiss(id)
        }
        #expect(outcomes.outcome(for: finished[0]) == nil)
        #expect(outcomes.outcome(for: finished[1])?.outcome == .dismissed)
        #expect(outcomes.outcome(for: waiting)?.outcome == .pending)
    }

    @Test func anOutcomeOutlivesItsPageAndSession() throws {
        let id = try open()
        #expect(store.submitHtmlOverlay(session.id, pane: nil, value: "kept") == nil)
        store.closeSession(session.id)
        #expect(outcomes.outcome(for: id)?.value == "kept")
    }

    @Test func aSingleSessionCloseDismissesAtOnce() throws {
        let id = try open()
        store.closeSession(session.id)
        #expect(state(id) == .dismissed)
    }

    @Test func aSoftClosedPageStaysPendingThroughUndoAndIsDismissedWhenTheCloseIsFinal() throws {
        let workspace = try #require(store.workspaces.first)
        let other = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp"))
        let id = try open()
        #expect(store.softCloseSessions([session.id, other.id], grace: 60))
        #expect(state(id) == .pending)
        #expect(store.undoPendingClose())
        #expect(state(id) == .pending)
        #expect(store.softCloseSessions([session.id, other.id], grace: 60))
        store.finalizeAllPendingCloses()
        #expect(state(id) == .dismissed)
    }

    @Test func aSwapKeepsThePagePending() throws {
        store.toggleSplit(session.id)
        session.surface = SpySurface(paneToken: "left")
        session.splitSurface = SpySurface(paneToken: "right")
        let id = try open(pane: .left)
        #expect(store.swapPanes(session.id) == nil)
        #expect(session.paneOverlay(.right)?.html?.id == id)
        #expect(state(id) == .pending)
    }
}
