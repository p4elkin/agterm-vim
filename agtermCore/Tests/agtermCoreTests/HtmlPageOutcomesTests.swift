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

    // MARK: the page inbox

    private func message(_ seq: Int, _ value: String) -> ControlPageInboxMessage {
        ControlPageInboxMessage(seq: seq, value: value)
    }

    @Test func pushNumbersFromOne() throws {
        let id = try open()
        #expect(outcomes.push(id, value: "a") == .success(1))
        #expect(outcomes.push(id, value: "") == .success(2))
        #expect(outcomes.pull(id, after: 0) == ControlPageInbox(messages: [message(1, "a"), message(2, "")], last: 2, newest: 2))
        #expect(outcomes.pushResponse(for: id, value: "c")
            == ControlResponse(ok: true, result: { var result = ControlResult(pageID: id.uuidString); result.seq = 3; return result }()))
    }

    @Test func pullReturnsOnlyAfterTheCursor() throws {
        let id = try open()
        for value in ["one", "two", "three"] { _ = outcomes.push(id, value: value) }

        #expect(outcomes.pull(id, after: 1) == ControlPageInbox(messages: [message(2, "two"), message(3, "three")], last: 3, newest: 3))
        #expect(outcomes.pull(id, after: 3) == ControlPageInbox(messages: [], last: 3, newest: 3))
        #expect(outcomes.pull(id, after: 9) == ControlPageInbox(messages: [], last: 3, newest: 3))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let wire = String(decoding: try encoder.encode(try #require(outcomes.pull(id, after: 2))), as: UTF8.self)
        #expect(wire == #"{"last":3,"messages":[{"seq":3,"value":"three"}],"newest":3}"#)
    }

    @Test func pullAfterZeroReturnsTheKeptHistory() throws {
        let id = try open()
        for value in ["one", "two"] { _ = outcomes.push(id, value: value) }
        #expect(outcomes.pull(id, after: 2)?.messages == [])

        #expect(outcomes.pull(id, after: 0)?.messages == [message(1, "one"), message(2, "two")])
        #expect(outcomes.pull(id, after: 0)?.messages == [message(1, "one"), message(2, "two")])
    }

    @Test func oneAnswerCarriesAtMost120KiB() throws {
        let id = try open()
        let big = String(repeating: "x", count: 50 * 1024)
        for _ in 0..<3 { _ = outcomes.push(id, value: big) }

        let first = try #require(outcomes.pull(id, after: 0))
        #expect(first.messages.map(\.seq) == [1, 2])
        #expect(first.last == 2)
        #expect(first.newest == 3)
        #expect(first.messages.reduce(0) { $0 + PageInbox.measure($1.value) + PageInbox.messageOverhead } <= PageInbox.answerBytes)
        #expect(outcomes.pull(id, after: first.last)?.messages.map(\.seq) == [3])
    }

    @Test func theMeasureIsTheJsonEscapedLength() {
        #expect(PageInbox.measure("ab") == 2)
        #expect(PageInbox.measure(#""\/"#) == 6)
        #expect(PageInbox.measure("\n\u{1b}") == 12)
        #expect(PageInbox.measure("é€😀") == 2 + 3 + 4)
        #expect(PageInbox.cursor(nil) == 0)
        #expect(PageInbox.cursor("7") == 7)
        for bad in ["-1", "x", "1.5", ""] { #expect(PageInbox.cursor(bad) == nil) }
    }

    // only a page with a bridge can read its inbox, so another page's id is refused, never filled for nobody
    @Test func pushAndPullOnAPageWithNoBridgeAreRefused() throws {
        let page = HtmlOverlay(source: .markdown(path: "/tmp/a/notes.md"))
        #expect(store.openHtmlOverlay(session.id, pane: nil, overlay: page, sizePercent: nil) == nil)

        #expect(outcomes.push(page.id, value: "lost") == .failure(.noBridge))
        #expect(outcomes.pushResponse(for: page.id, value: "lost")
            == ControlResponse(ok: false, error: "session.overlay.push: this page has no bridge to read it"))
        #expect(outcomes.pullResponse(for: page.id, after: 0)
            == ControlResponse(ok: false, error: "session.overlay.pull: this page has no bridge to read it"))
        #expect(store.pullHtmlOverlay(session.id, pane: nil, after: 0) == .failure(.noBridge))
        #expect(outcomes.outcome(for: page.id)?.outcome == .pending)
    }

    // a headless origin's page opens on the Mac as a --url page: its inbox is the origin's, read over the page server
    @Test func theMacsIdOfAServedPageHasNoInbox() throws {
        let served = HtmlOverlay(source: .url(try #require(URL(string: "http://buildbox:8765/0a1b2c/report.html"))))
        #expect(store.openHtmlOverlay(session.id, pane: nil, overlay: served, sizePercent: nil) == nil)

        #expect(outcomes.pushResponse(for: served.id, value: "lost")
            == ControlResponse(ok: false, error: OverlayHtmlError.pushNoBridge))
        #expect(outcomes.pullResponse(for: served.id, after: 0)
            == ControlResponse(ok: false, error: OverlayHtmlError.pullNoBridge))
        #expect(store.pullHtmlOverlay(session.id, pane: nil, after: 0) == .failure(.noBridge))
        #expect(HtmlOverlayCommandFailure.noBridge.message(for: .sessionOverlayPull) == OverlayHtmlError.pullNoBridge)
    }

    // the measure bounds what this platform's encoder writes, so a measured cap holds after encoding
    @Test func theMeasureIsNeverBelowTheEncodedLength() throws {
        let scalars = (0...0x7F).compactMap(Unicode.Scalar.init) + ["\u{80}", "\u{2028}", "\u{2029}", "\u{FEFF}", "😀"]
        for scalar in scalars {
            let text = String(scalar)
            let encoded = try JSONEncoder().encode(text).count - 2
            #expect(encoded <= PageInbox.measure(text), "U+\(String(scalar.value, radix: 16))")
        }
    }

    @Test func aFullAnswerOfEscapedValuesFitsThePageChannelFrame() throws {
        let id = try open()
        let kinds = [String(repeating: #""\"#, count: PageInbox.valueBytes / 4),
                     String(repeating: "\n/\u{1b}", count: PageInbox.valueBytes / 14),
                     String(repeating: #"{"k":"a\"b"}\n"#, count: PageInbox.valueBytes / 21)]
        for value in kinds {
            #expect(PageInbox.measure(value) <= PageInbox.valueBytes)
            #expect(outcomes.push(id, value: value).map { $0 > 0 } == .success(true))
            let half = String(value.prefix(value.count / 2 - 64))
            _ = outcomes.push(id, value: half)
            _ = outcomes.push(id, value: half)
        }
        var cursor = 0
        var answers = 0
        while let inbox = outcomes.pull(id, after: cursor), !inbox.messages.isEmpty {
            var result = ControlResult(id: UUID().uuidString)
            result.pageInbox = inbox
            let response = String(decoding: try JSONEncoder().encode(ControlResponse(ok: true, result: result)), as: UTF8.self)
            let frame = try PageServeCodec.encode(.reply(id: Int.max, response: response))
            #expect(frame.count < PageServeCodec.maxFrameBytes)
            cursor = inbox.last
            answers += 1
        }
        #expect(cursor == 9)
        #expect(answers >= 5)
    }

    @Test func inboxKeepsTheNewest200() throws {
        let id = try open()
        for index in 1...(PageInbox.keptMessages + 5) { _ = outcomes.push(id, value: "m\(index)") }

        let kept = try #require(outcomes.pull(id, after: 0))
        #expect(kept.messages.count == PageInbox.keptMessages)
        #expect(kept.messages.first == message(6, "m6"))
        #expect(kept.newest == PageInbox.keptMessages + 5)
    }

    @Test func inboxKeepsAtMostTwoMiBPerPage() throws {
        let id = try open()
        let big = String(repeating: "x", count: 60 * 1024)
        for _ in 0..<40 { _ = outcomes.push(id, value: big) }

        var seqs: [Int] = []
        var cursor = 0
        while let page = outcomes.pull(id, after: cursor), !page.messages.isEmpty {
            seqs += page.messages.map(\.seq)
            cursor = page.last
        }
        #expect(seqs.count * big.utf8.count <= PageInbox.keptBytes)
        #expect(seqs.count == PageInbox.keptBytes / big.utf8.count)
        #expect(seqs.last == 40)
        #expect(seqs.first == 40 - seqs.count + 1)
    }

    @Test func pushOverTheLimitIsRefused() throws {
        let id = try open()
        #expect(outcomes.push(id, value: String(repeating: "x", count: PageInbox.valueBytes + 1)) == .failure(.tooLarge))
        #expect(outcomes.pull(id, after: 0) == ControlPageInbox(messages: [], last: 0, newest: 0))
        #expect(outcomes.push(id, value: String(repeating: "x", count: PageInbox.valueBytes)) == .success(1))
        #expect(outcomes.pushResponse(for: id, value: String(repeating: "é", count: PageInbox.valueBytes / 2 + 1))
            == ControlResponse(ok: false, error: OverlayHtmlError.pushTooLarge))
        #expect(outcomes.push(id, value: String(repeating: "\"", count: PageInbox.valueBytes / 2 + 1)) == .failure(.tooLarge))
        #expect(outcomes.push(id, value: String(repeating: "\\", count: PageInbox.valueBytes / 2)) == .success(2))
    }

    @Test func pushToUnknownOrEndedPageIsRefused() throws {
        #expect(outcomes.push(UUID(), value: "x") == .failure(.unknownPage))
        let id = try open()
        #expect(store.closeOverlay(session.id))

        #expect(outcomes.push(id, value: "late") == .failure(.unknownPage))
        #expect(outcomes.pushResponse(for: id, value: "late") == ControlResponse(ok: false, error: OverlayHtmlError.unknownPage))
    }

    @Test func endingThePageDropsItsInbox() throws {
        let submitted = try open()
        _ = outcomes.push(submitted, value: "for the submitted page")
        #expect(store.submitHtmlOverlay(session.id, pane: nil, value: "final") == nil)
        #expect(outcomes.pull(submitted, after: 0) == nil)
        #expect(outcomes.pullResponse(for: submitted, after: 0) == ControlResponse(ok: false, error: OverlayHtmlError.unknownPage))

        let dismissed = try open()
        _ = outcomes.push(dismissed, value: "for the dismissed page")
        #expect(store.closeOverlay(session.id))
        #expect(outcomes.pull(dismissed, after: 0) == nil)
    }

    @Test func pullByPageIdReadsThatPage() throws {
        let workspace = try #require(store.workspaces.first)
        let other = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp"))
        let mine = try open()
        let theirs = HtmlOverlay(source: .file(path: "/tmp/a/other.html", grantRoot: nil))
        #expect(store.openHtmlOverlay(other.id, pane: nil, overlay: theirs, sizePercent: nil) == nil)
        _ = outcomes.push(mine, value: "for mine")

        var inbox = ControlResult()
        inbox.pageInbox = ControlPageInbox(messages: [message(1, "for mine")], last: 1, newest: 1)
        #expect(outcomes.pullResponse(for: mine, after: 0) == ControlResponse(ok: true, result: inbox))
        #expect(outcomes.pull(theirs.id, after: 0) == ControlPageInbox(messages: [], last: 0, newest: 0))
        #expect(store.pullHtmlOverlay(session.id, pane: nil, after: 0) == .success(ControlPageInbox(messages: [message(1, "for mine")],
                                                                                                 last: 1, newest: 1)))
        #expect(store.pullHtmlOverlay(other.id, pane: nil, after: 0) == .success(ControlPageInbox(messages: [], last: 0, newest: 0)))
    }

    @Test func pullOnAReplicaPageNamesPull() throws {
        let replica = HtmlOverlay(source: .file(path: "/tmp/a/pick.html", grantRoot: nil), replicaOf: UUID())
        #expect(store.openHtmlOverlay(session.id, pane: nil, overlay: replica, sizePercent: nil) == nil)

        let pulled = store.pullHtmlOverlay(session.id, pane: nil, after: 0)

        #expect(pulled == .failure(.replica))
        #expect(HtmlOverlayCommandFailure.replica.message(for: .sessionOverlayPull) == "pull on the Mac that opened the page")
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
