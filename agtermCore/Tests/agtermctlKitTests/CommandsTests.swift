import ArgumentParser
import Foundation
import Testing
import agtermCore

@testable import agtermctlKit

struct CommandsTests {
    /// Parse argv into a subcommand and build its `ControlRequest`. Throws if parsing or request-building fails.
    private func request(_ argv: [String]) throws -> ControlRequest {
        let parsed = try Agtermctl.parseAsRoot(argv)
        guard let command = parsed as? any RequestCommand else {
            throw SocketClientError("parsed \(argv) is not a RequestCommand")
        }
        return try command.makeRequest()
    }

    /// Parses argv expecting a validation failure and returns the user-facing message, or nil when it parses.
    private func validationMessage(_ argv: [String]) -> String? {
        do {
            _ = try Agtermctl.parseAsRoot(argv)
            return nil
        } catch {
            return Agtermctl.message(for: error)
        }
    }

    @Test func sessionTypeWithPane() throws {
        let expected = ControlRequest(cmd: .sessionType, target: "s1",
                                      args: ControlArgs(text: "ls\n", select: false, pane: "right"))
        #expect(try request(["session", "type", "ls\n", "--pane", "right", "--target", "s1"]) == expected)
    }

    @Test func sessionSplitWithCommandAndWait() throws {
        let expected = ControlRequest(cmd: .sessionSplit, target: "active",
                                      args: ControlArgs(mode: "on", command: "c", wait: true))
        #expect(try request(["session", "split", "on", "--command", "c", "--wait"]) == expected)
    }

    @Test func sessionSplitCommandValidation() {
        #expect(validationMessage(["session", "split", "on", "--wait"]) == "--wait requires --command")
        #expect(validationMessage(["session", "split", "off", "--command", "c"]) == "--command needs mode on")
        // mode defaults to toggle, so `on` must be spelled out
        #expect(validationMessage(["session", "split", "--command", "c"]) == "--command needs mode on")
    }

    @Test func sessionStatusWithNote() throws {
        let req = try request(["session", "status", "blocked", "--note", "perm: Bash"])
        #expect(req == ControlRequest(cmd: .sessionStatus, target: "active",
                                      args: ControlArgs(status: "blocked", note: "perm: Bash")))
        #expect(try request(["session", "status", "blocked"]).args?.note == nil)
    }

    @Test func sessionStatusWithPaneID() throws {
        let expected = ControlRequest(cmd: .sessionStatus, target: "s1",
                                      args: ControlArgs(pane: "right", paneID: "agent-tok", status: "blocked"))
        #expect(try request(["session", "status", "blocked", "--pane", "right",
                             "--pane-id", "agent-tok", "--target", "s1"]) == expected)
    }

    @Test func sessionOverlayBlockPollCarriesPane() throws {
        let parsed = try Agtermctl.parseAsRoot(["session", "overlay", "open", "revdiff", "--block", "--pane", "right"])
        let open = try #require(parsed as? agtermctlKit.Session.Overlay.Open)
        #expect(open.resultRequest(id: "9f3c")
            == ControlRequest(cmd: .sessionOverlayResult, target: "9f3c", args: ControlArgs(pane: "right")))
    }

    @Test(arguments: [["--target", "explicit"], ["--session", "explicit"]])
    func pickOpenTargetIsAnAliasOfSession(_ arguments: [String]) throws {
        let command = try Pick.Open.parse(arguments)

        #expect(try command.makeRequest(input: Data("One\n".utf8)).target == "explicit")
    }

    @Test func pickOpenExecuteSendsTheSessionFromTheEnvironmentToAHeadlessOrigin() throws {
        var sent: [ControlRequest] = []
        let command = try Pick.Open.parse(["--no-block"])

        try command.execute(input: Data("One\n".utf8), send: { request in
            sent.append(request)
            var result = ControlResult(id: "pick-1")
            result.headless = request.cmd == .version ? true : nil
            return SocketReply(ControlResponse(ok: true, result: result))
        }, sleep: { _ in }, output: { _ in }, errorOutput: { _ in }, environment: ["AGTERM_SESSION_ID": "pane"])

        #expect(sent.map(\.target) == [nil, "pane"])
    }

    @Test func sidebarParkedDefaultsToggle() throws {
        #expect(try request(["sidebar", "parked"]) ==
            ControlRequest(cmd: .sidebarParked, args: ControlArgs(mode: "toggle")))
    }

    @Test func sidebarParkedHide() throws {
        #expect(try request(["sidebar", "parked", "hide"]) ==
            ControlRequest(cmd: .sidebarParked, args: ControlArgs(mode: "hide")))
    }

    @Test func sidebarParkedWorkspaceScope() throws {
        #expect(try request(["sidebar", "parked", "show", "--workspace", "ws1"]) ==
            ControlRequest(cmd: .sidebarParked, args: ControlArgs(workspace: "ws1", mode: "show")))
    }

    @Test func sidebarParkedWorkspaceAll() throws {
        #expect(try request(["sidebar", "parked", "hide", "--workspace", "all"]) ==
            ControlRequest(cmd: .sidebarParked, args: ControlArgs(workspace: "all", mode: "hide")))
    }

    @Test func sidebarParkedWithWindow() throws {
        #expect(try request(["sidebar", "parked", "show", "--window", "abc"]) ==
            ControlRequest(cmd: .sidebarParked, args: ControlArgs(mode: "show", window: "abc")))
    }

    @Test func sidebarParkedRejectsBadMode() {
        #expect(validationMessage(["sidebar", "parked", "sideways"]) ==
            "mode must be show, hide, or toggle")
    }

    @Test func modeDefaultsToggle() throws {
        #expect(try request(["mode"]) == ControlRequest(cmd: .normalMode, args: ControlArgs(mode: "toggle")))
    }

    @Test func modeOnAndOff() throws {
        #expect(try request(["mode", "on"]) == ControlRequest(cmd: .normalMode, args: ControlArgs(mode: "on")))
        #expect(try request(["mode", "off"]) == ControlRequest(cmd: .normalMode, args: ControlArgs(mode: "off")))
    }

    @Test func modeRejectsBadMode() {
        #expect(validationMessage(["mode", "normal"]) == "mode must be on, off, or toggle")
    }

    @Test func sessionParkDefaultsToggle() throws {
        #expect(try request(["session", "park"]) == ControlRequest(cmd: .sessionPark, target: "active", args: ControlArgs(mode: "toggle")))
    }

    @Test func sessionParkOnWithTarget() throws {
        let expected = ControlRequest(cmd: .sessionPark, target: "9f3c", args: ControlArgs(mode: "on"))
        #expect(try request(["session", "park", "on", "--target", "9f3c"]) == expected)
    }

    @Test func sessionParkOff() throws {
        #expect(try request(["session", "park", "off"]) == ControlRequest(cmd: .sessionPark, target: "active", args: ControlArgs(mode: "off")))
    }

    @Test func sessionParkRejectsClear() {
        #expect(validationMessage(["session", "park", "clear"]) == "mode must be on, off, or toggle")
    }

    @Test func sessionParkRejectsBadMode() {
        #expect(validationMessage(["session", "park", "bogus"]) == "mode must be on, off, or toggle")
    }

    @Test func sessionSleepAndWakeDefaultToTheActiveRow() throws {
        #expect(try request(["session", "sleep"]) == ControlRequest(cmd: .sessionSleep, target: "active"))
        #expect(try request(["session", "wake"]) == ControlRequest(cmd: .sessionWake, target: "active"))
    }

    @Test func sessionSleepAndWakeCarryTargetAndWindow() throws {
        #expect(try request(["session", "sleep", "--target", "9f3c", "--window", "w1"])
            == ControlRequest(cmd: .sessionSleep, target: "9f3c", args: ControlArgs(window: "w1")))
        #expect(try request(["session", "wake", "--target", "9f3c"]) == ControlRequest(cmd: .sessionWake, target: "9f3c"))
    }

    @Test func sessionSleepTakesNoMode() {
        #expect(throws: (any Error).self) { try request(["session", "sleep", "on"]) }
    }

    // MARK: - socket-path precedence

    @Test func socketPathExplicitFlagWins() throws {
        let command = try Tree.parse(["--socket", "/tmp/explicit.sock"])
        let env = ["AGTERM_STATE_DIR": "/tmp/state", "HOME": "/Users/x"]
        #expect(command.options.socketPath(env: env) == "/tmp/explicit.sock")
    }

    @Test func socketPathStateDirOverHome() throws {
        let command = try Tree.parse([])
        let env = ["AGTERM_STATE_DIR": "/tmp/state", "HOME": "/Users/x"]
        #expect(command.options.socketPath(env: env) == "/tmp/state/agterm.sock")
    }

    #if os(Linux)

    @Test func socketPathFallsBackToTheHeadlessServer() throws {
        let command = try Tree.parse([])
        let env = ["HOME": "/home/x"]
        #expect(command.options.socketPath(env: env) == "/home/x/.local/state/agterm-headless/agterm.sock")
    }

    @Test func socketPathFallsBackToHome() throws {
        let command = try Tree.parse([])
        let env = ["HOME": "/Users/x"]
        #expect(command.options.socketPath(env: env) == "/Users/x/Library/Application Support/agterm/agterm.sock")
    }

    #else

    #endif
}
