import Foundation
import Testing

@testable import agtermCore

struct ZmxLeadTests {
    @Test func aScreenHeaderBeyondARealTerminalGivesNoGrid() {
        #expect(ZmxScreen(output: "1 18446744073709551615 24 0 0 0\n") == nil)
        #expect(ZmxScreen(output: "1 1000 500 0 0 0\n")?.grid == nil)
        #expect(ZmxScreen(output: "1 1 24 0 0 0\n")?.grid == nil)
        #expect(ZmxScreen(output: "1 160 50 3 4 0\ntext")?.grid.map { [$0.columns, $0.rows] } == [160, 50])
    }

    @Test func aDropReclaimsFromALeadingAttachOrTheOneAnUnreportedReconnectWasReclaiming() throws {
        var leading = ZmxLeadState(attachment: ZmxLeadAttachment(nonce: "n1", claim: false))
        #expect(leading.reclaimAfterDrop == nil)
        _ = leading.apply(try #require(ZmxLeadNotice(title: "zmx-role;n1:leader:2")))
        #expect(leading.reclaimAfterDrop == "n1")

        let claiming = ZmxLeadState(attachment: ZmxLeadAttachment(nonce: "n3", claim: true))
        #expect(claiming.reclaimAfterDrop == "n3")

        var following = ZmxLeadState(attachment: ZmxLeadAttachment(nonce: "n2", claim: false, reclaim: "n1"))
        #expect(following.reclaimAfterDrop == "n1")
        _ = following.apply(try #require(ZmxLeadNotice(title: "zmx-role;n2:follower:3")))
        #expect(following.reclaimAfterDrop == nil)
    }

    @Test func stateDropsAnotherAttachmentsReportAndAnOlderGeneration() throws {
        var state = ZmxLeadState(attachment: ZmxLeadAttachment(nonce: "n1", claim: true))
        #expect(state.apply(try #require(ZmxLeadNotice(title: "zmx-role;n1:leader:5"))))

        #expect(!state.apply(try #require(ZmxLeadNotice(title: "zmx-role;forged:follower:9"))))
        #expect(!state.apply(try #require(ZmxLeadNotice(title: "zmx-role;n1:follower:4"))))
        #expect(!state.apply(try #require(ZmxLeadNotice(title: "zmx-role;n1:leader:6"))))
        #expect(state.role == .leader)
    }

    @MainActor
    @Test func aSilentFreshAttachIsReplacedTwiceThenLeftToAKeyPress() throws {
        let book = ZmxLeadBook()
        let pane = UUID()
        book.begin(ZmxLeadAttachment(nonce: "a", claim: false), pane: pane, reattaching: true)

        #expect(book.overdue(pane: pane, nonce: "a") == .attachAgain)
        book.begin(ZmxLeadAttachment(nonce: "b", claim: false), pane: pane, reattaching: true)
        #expect(book.overdue(pane: pane, nonce: "a") == nil, "the deadline of an attach already replaced")
        #expect(book.overdue(pane: pane, nonce: "b") == .attachAgain)
        book.begin(ZmxLeadAttachment(nonce: "c", claim: false), pane: pane, reattaching: true)
        #expect(book.overdue(pane: pane, nonce: "c") == .stalled)

        // still covered, but no longer on its way: the cover asks for a key and the key may claim
        #expect(book.covered(pane: pane))
        #expect(book.stalled(pane: pane))
        #expect(!book.reattaching(pane: pane))
        #expect(book.role(pane: pane) == nil)
        #expect(book.overdue(pane: pane, nonce: "c") == nil, "a stalled attach has no second deadline")

        // the key press attaches once more; silent again, it stalls without another round of retries
        book.begin(ZmxLeadAttachment(nonce: "d", claim: true), pane: pane, reattaching: true)
        #expect(!book.stalled(pane: pane))
        #expect(book.overdue(pane: pane, nonce: "d") == .stalled)
    }

    @MainActor
    @Test func aReportOrAForgottenPaneStartsTheSilentCountOver() throws {
        let book = ZmxLeadBook()
        let pane = UUID()
        for nonce in ["a", "b", "c"] {
            book.begin(ZmxLeadAttachment(nonce: nonce, claim: false), pane: pane, reattaching: true)
            _ = book.overdue(pane: pane, nonce: nonce)
        }
        #expect(book.stalled(pane: pane))

        // a late report still ends the stall
        #expect(book.apply(try #require(ZmxLeadNotice(title: "zmx-role;c:leader:1")), pane: pane) == .leader)
        #expect(!book.stalled(pane: pane))
        #expect(!book.covered(pane: pane))
        book.begin(ZmxLeadAttachment(nonce: "d", claim: false), pane: pane, reattaching: true)
        #expect(book.overdue(pane: pane, nonce: "d") == .attachAgain)

        book.begin(ZmxLeadAttachment(nonce: "e", claim: false), pane: pane, reattaching: true)
        #expect(book.overdue(pane: pane, nonce: "e") == .attachAgain)
        book.forget(pane: pane)
        book.begin(ZmxLeadAttachment(nonce: "f", claim: false), pane: pane, reattaching: true)
        #expect(book.overdue(pane: pane, nonce: "f") == .attachAgain)
    }

    @MainActor
    @Test func theDeadlineOfAnAttachThatReportedOrWasNeverCoveredChangesNothing() throws {
        let book = ZmxLeadBook()
        let reported = UUID(), uncovered = UUID()
        book.begin(ZmxLeadAttachment(nonce: "a", claim: false), pane: reported, reattaching: true)
        #expect(book.apply(try #require(ZmxLeadNotice(title: "zmx-role;a:follower:1")), pane: reported) == .follower)
        book.begin(ZmxLeadAttachment(nonce: "b", claim: true), pane: uncovered)

        #expect(book.overdue(pane: reported, nonce: "a") == nil)
        #expect(book.overdue(pane: uncovered, nonce: "b") == nil)
        #expect(book.overdue(pane: UUID(), nonce: "a") == nil)
        #expect(book.role(pane: reported) == .follower)
        #expect(!book.stalled(pane: reported))
        #expect(!book.covered(pane: uncovered))
    }

    @MainActor
    @Test func anArmedLeadWaitsForThePanesNextAttachAndIsSavedUntilThen() throws {
        let book = ZmxLeadBook()
        let pane = UUID(), gone = UUID(), unused = UUID()
        book.arm([pane: "n1", gone: "n2", unused: "n3"])

        #expect(book.pendingReclaim(pane: pane) == "n1")
        #expect(book.savedLead(pane: pane) == "n1")

        let attach = ZmxLeadAttachment(nonce: "n4", claim: false, reclaim: "n1")
        book.begin(attach, pane: pane)
        book.forget(pane: gone)
        book.disarm([unused])

        #expect(book.pendingReclaim(pane: pane) == nil)
        #expect(book.savedLead(pane: pane) == "n1")
        _ = book.apply(try #require(ZmxLeadNotice(title: "zmx-role;n4:follower:1")), pane: pane)
        book.arm([pane: "n1"])
        #expect(book.savedLead(pane: pane) == nil)
        #expect(book.savedLead(pane: gone) == nil)
        #expect(book.savedLead(pane: unused) == nil)
    }
}
