import ArgumentParser
import Foundation
import Testing
import agtermCore

@testable import agtermctlKit

struct OverlayCommandsTests {
    @Test func rebasedShowAndToggleBuildTheirRequests() throws {
        let diff = try request(["session", "rebased", "show", "--diff", "HEAD..", "--working-tree", "--target", "s", "--window", "w"])
        #expect(diff.cmd == .sessionRebasedShow)
        #expect(diff.target == "s")
        #expect(diff.args?.window == "w")
        #expect(diff.args?.diff == "HEAD..")
        #expect(diff.args?.workingTree == true)
        let file = try request(["session", "rebased", "show", "--file", "src/a.kt:3"])
        #expect(file.args?.file == URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("src/a.kt").path + ":3")
        let toggle = try request(["session", "rebased", "toggle", "--target", "s"])
        #expect(toggle.cmd == .sessionRebasedToggle)
        #expect(toggle.target == "s")
        #expect(toggle.args == nil)
    }

    @Test(arguments: [[], ["--diff", "A..", "--file", "a.kt"], ["--working-tree"], ["--diff", "A..B", "--working-tree"], ["--file", "a.kt:0"]])
    func rebasedShowRequiresExactlyOneValidView(extra: [String]) {
        #expect(rejects(["session", "rebased", "show"] + extra))
    }

    @Test(arguments: ["left", "right"])
    func rebasedPaneOpenCarriesTheNewFlags(pane: String) throws {
        let req = try request(["session", "overlay", "open", "--rebased", "--pane", pane, "--diff", "A..", "--working-tree",
                               "--project", "repo", "--cwd", "callbacks", "--on-close", "/bin/flush --final"])
        #expect(req.args?.pane == pane)
        #expect(req.args?.workingTree == true)
        #expect(req.args?.project == URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("repo").standardizedFileURL.path)
        #expect(req.args?.cwd == URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("callbacks").standardizedFileURL.path)
        #expect(req.args?.onClose == "/bin/flush --final")
    }

    @Test func rebasedRelativeFileKeepsItsLineWhileBecomingAbsolute() throws {
        let req = try request(["session", "overlay", "open", "--rebased", "--file", "src/a:b.kt:42", "--cwd", "/other"])
        let path = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("src/a:b.kt").standardizedFileURL.path
        #expect(req.args?.file == path + ":42")
    }

    @Test(arguments: [
        ["--rebased", "--working-tree"], ["--rebased", "--diff", "A..B", "--working-tree"],
        ["--rebased", "--file", "a.kt", "--diff", "A.."], ["--rebased", "--pane", "left", "--size-percent", "60"],
        ["cat", "--working-tree"], ["cat", "--file", "a.kt"], ["cat", "--project", "/repo"], ["cat", "--on-close", "/bin/flush"],
        ["--rebased", "--file", "a.kt:0"], ["--rebased", "--file", "a\tb.kt"], ["--rebased", "--file", "a\nb.kt"]
    ])
    func rebasedViewFlagsRefuseInvalidCombinations(extra: [String]) {
        #expect(rejects(["session", "overlay", "open"] + extra))
    }

    @Test func closeByOverlayIDIsExclusiveWithPane() throws {
        let id = UUID().uuidString
        let req = try request(["session", "overlay", "close", "--overlay", id, "--target", "s"])
        #expect(req.args?.overlay == id)
        #expect(req.target == "s")
        #expect(rejects(["session", "overlay", "close", "--overlay", id, "--pane", "left"]))
        #expect(rejects(["session", "overlay", "close", "--overlay", "invalid"]))
    }

    @Test func rebasedOpenSendsItsProjectSizeAndTarget() throws {
        let req = try request(["session", "overlay", "open", "--rebased", "--cwd", "repo", "--size-percent", "60", "--target", "s"])
        #expect(req.cmd == .sessionOverlayOpen)
        #expect(req.target == "s")
        #expect(req.args?.rebased == true)
        #expect(req.args?.cwd == URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("repo").standardizedFileURL.path)
        #expect(req.args?.sizePercent == 60)
        #expect(req.args?.command == nil)
        #expect(try request(["session", "overlay", "open", "--rebased"]).args?.cwd == nil)
        #expect(try request(["session", "overlay", "open", "cat"]).args?.rebased == nil)
    }

    @Test func rebasedDiffSendsTheRangeAsTyped() throws {
        let req = try request(["session", "overlay", "open", "--rebased", "--diff", "main...", "--target", "s"])
        #expect(req.args?.rebased == true)
        #expect(req.args?.diff == "main...")
        #expect(try request(["session", "overlay", "open", "--rebased"]).args?.diff == nil)
    }

    @Test(arguments: [
        ["session", "overlay", "open", "cat", "--diff", "a..b"],
        ["session", "overlay", "open", "--rebased", "--diff", "-p"],
    ])
    func rebasedDiffRefusesAMisuse(_ argv: [String]) {
        #expect(rejects(argv))
    }

    @Test(arguments: [
        ["cat"], ["--html", "/tmp/r.html"], ["--url", "http://localhost:5173/"],
        ["--wait"], ["--block"], ["--js"], ["--navigation"], ["--chromeless"], ["--persistent"], ["--browse"],
        ["--background-color", "#102030"],
    ])
    func rebasedRejectsIncompatibleOptions(_ extra: [String]) {
        #expect(rejects(["session", "overlay", "open", "--rebased"] + extra))
    }

    private func request(_ argv: [String]) throws -> ControlRequest {
        let parsed = try Agtermctl.parseAsRoot(argv)
        guard let command = parsed as? any RequestCommand else {
            throw SocketClientError("parsed \(argv) is not a RequestCommand")
        }
        return try command.makeRequest()
    }

    private func rejects(_ argv: [String]) -> Bool {
        (try? Agtermctl.parseAsRoot(argv)) == nil
    }

    @Test func openSendsRespawnOnlyWithACommand() throws {
        #expect(try request(["session", "overlay", "open", "reader", "--respawn", "--pane", "right"]).args?.respawn == true)
        #expect(try request(["session", "overlay", "open", "reader"]).args?.respawn == nil)
        #expect(rejects(["session", "overlay", "open", "--html", "/tmp/a.html", "--respawn"]))
    }

    @Test(arguments: [["--rebased", "--respawn"], ["--rebased", "--respawn", "reader"]])
    func openRefusesRespawnWithRebasedByName(_ argv: [String]) {
        do {
            _ = try Agtermctl.parseAsRoot(["session", "overlay", "open"] + argv)
            Issue.record("\(argv) was accepted")
        } catch {
            #expect(Agtermctl.message(for: error) == OverlayRespawnError.withRebased)
        }
    }

    @Test func submitSendsTheValuePaneAndTarget() throws {
        let req = try request(["session", "overlay", "submit", "--value", "", "--pane", "right", "--target", "s"])
        #expect(req.cmd == .sessionOverlaySubmit)
        #expect(req.target == "s")
        #expect(req.args?.value == "")
        #expect(req.args?.pane == "right")
        let draft = try request(["session", "overlay", "draft", "--value", "x", "--pane", "right"])
        #expect(draft.cmd == .sessionOverlayDraft && draft.args?.value == "x" && draft.args?.pane == "right")
        #expect(rejects(["session", "overlay", "draft"]))
        #expect(rejects(["session", "overlay", "submit"]))
        #expect(rejects(["session", "overlay", "submit", "--value", "x", "--pane", "middle"]))
    }

    @Test func overlaySendBuildsTheRequest() throws {
        let send = try request(["session", "overlay", "send", "--value", "", "--pane", "right", "--target", "s"])
        #expect(send.cmd == .sessionOverlaySend)
        #expect(send.target == "s")
        #expect(send.args?.value == "")
        #expect(send.args?.pane == "right")
        #expect(rejects(["session", "overlay", "send"]))
        #expect(rejects(["session", "overlay", "send", "--value", "x", "--pane", "middle"]))
    }

    @Test func overlayPushBuildsAPageRequest() throws {
        let push = try request(["session", "overlay", "push", "--page", "P1", "--value", ""])
        #expect(push.cmd == .sessionOverlayPush)
        #expect(push.target == nil)
        #expect(push.args == ControlArgs(value: "", page: "P1"))
        #expect(rejects(["session", "overlay", "push", "--value", "x"]))
        #expect(rejects(["session", "overlay", "push", "--page", "P1"]))
    }

    @Test func overlayPullBuildsAnAfterRequest() throws {
        let pull = try request(["session", "overlay", "pull", "--after", "1", "--pane", "right", "--target", "s"])
        #expect(pull.cmd == .sessionOverlayPull)
        #expect(pull.target == "s")
        #expect(pull.args?.after == "1")
        #expect(pull.args?.pane == "right")
        #expect(pull.args?.page == nil)
        #expect(try request(["session", "overlay", "pull"]).args?.after == nil)
        #expect(rejects(["session", "overlay", "pull", "--after", "-1"]))
        #expect(rejects(["session", "overlay", "pull", "--pane", "middle"]))
    }

    @Test func overlayPullByPageBuildsAPageRequest() throws {
        let pull = try request(["session", "overlay", "pull", "--page", "P1", "--after", "2"])
        #expect(pull.cmd == .sessionOverlayPull)
        #expect(pull.target == nil)
        #expect(pull.args == ControlArgs(after: "2", page: "P1"))
        #expect(rejects(["session", "overlay", "pull", "--page", "P1", "--pane", "right"]))
    }

    @Test func pullPrintsTheInboxAndPushItsSeq() throws {
        var pulled = ControlResult()
        pulled.pageInbox = ControlPageInbox(messages: [ControlPageInboxMessage(seq: 2, value: "b")], last: 2, newest: 2)
        let printed = SocketClient.formatResponse(ControlResponse(ok: true, result: pulled))
        #expect(try JSONDecoder().decode(ControlPageInbox.self, from: Data(printed.utf8)) == pulled.pageInbox)

        var pushed = ControlResult(pageID: "P1")
        pushed.seq = 3
        #expect(SocketClient.formatResponse(ControlResponse(ok: true, result: pushed)) == "seq 3")
    }

    private final class Wire {
        var replies: [ControlResponse]
        var sent: [ControlRequest] = []
        var slept = 0
        var out: [String] = []
        var err: [String] = []
        var lastLine = ""

        init(_ replies: [ControlResponse]) { self.replies = replies }

        func runner(json: Bool = false) -> HtmlPageRunner {
            HtmlPageRunner(json: json, send: { request in
                self.sent.append(request)
                let response = self.replies.removeFirst()
                let raw = try JSONEncoder().encode(response)
                self.lastLine = String(decoding: raw, as: UTF8.self)
                return SocketReply(response: response, raw: raw)
            }, sleep: { _ in self.slept += 1 }, output: { self.out.append($0) }, errorOutput: { self.err.append($0) })
        }
    }

    private static func outcome(_ state: ControlHtmlPageOutcomeState, _ value: String? = nil) -> ControlResponse {
        ControlResponse(ok: true, result: ControlResult(pageOutcome: ControlHtmlPageOutcome(pageID: "P1", outcome: state, value: value)))
    }

    private static let opened = ControlResponse(ok: true, result: ControlResult(id: "S1", pageID: "P1"))
    private static let open = ControlRequest(cmd: .sessionOverlayOpen, args: ControlArgs(html: "/tmp/r.html"))

    @Test func aBlockedSelectorPrintsTheSubmittedValueAndExitsZero() throws {
        let wire = Wire([Self.opened, Self.outcome(.pending), Self.outcome(.submitted, "a\nb")])
        try wire.runner().block(Self.open)
        #expect(wire.slept == 1)
        #expect(wire.sent.dropFirst().allSatisfy { $0.cmd == .sessionOverlayResult && $0.args?.page == "P1" && $0.target == nil })
        let printed = try JSONDecoder().decode(ControlHtmlPageOutcome.self, from: Data(try #require(wire.out.last).utf8))
        #expect(printed == ControlHtmlPageOutcome(pageID: "P1", outcome: .submitted, value: "a\nb"))
    }

    @Test func aDismissedSelectorExitsTwo() throws {
        let wire = Wire([Self.opened, Self.outcome(.dismissed)])
        #expect(throws: ExitCode(rawValue: 2)) { try wire.runner().block(Self.open) }
        #expect(try #require(wire.out.last).contains(#""outcome":"dismissed""#))
    }

    @Test func aFailedOpenOrPollExitsOne() throws {
        let refused = Wire([ControlResponse(ok: false, error: "overlay already open")])
        #expect(throws: ExitCode.failure) { try refused.runner().block(Self.open) }
        #expect(refused.err.last?.contains("overlay already open") == true)
        let lost = Wire([Self.opened, ControlResponse(ok: false, error: OverlayHtmlError.unknownPage)])
        #expect(throws: ExitCode.failure) { try lost.runner().block(Self.open) }
    }

    @Test func resultPagePrintsSendFields() throws {
        let sent = ControlHtmlPageOutcome(pageID: "P1", outcome: .pending, sends: 2, sent: "{\"notes\":[]}")
        let wire = Wire([ControlResponse(ok: true, result: ControlResult(pageOutcome: sent)),
                         Self.outcome(.pending)])
        #expect(throws: ExitCode.failure) { try wire.runner().read("P1") }
        let printed = try #require(wire.out.last)
        #expect(try JSONDecoder().decode(ControlHtmlPageOutcome.self, from: Data(printed.utf8)) == sent)
        #expect(printed.contains(#""sends":2"#))

        #expect(throws: ExitCode.failure) { try wire.runner().read("P1") }
        let before = try #require(wire.out.last)
        #expect(!before.contains("sends") && !before.contains("sent"))
    }

    @Test func pageBodyPrintedToATerminalCarriesNoEscapeSequence() {
        let body = Session.Overlay.Page.terminalSafe("<p>a\u{1B}]52;c;aGk=\u{07}b</p>\n\tc\r\n\u{9B}2J")
        #expect(body == "<p>a\u{FFFD}]52;c;aGk=\u{FFFD}b</p>\n\tc\r\n\u{FFFD}2J")
    }
}
