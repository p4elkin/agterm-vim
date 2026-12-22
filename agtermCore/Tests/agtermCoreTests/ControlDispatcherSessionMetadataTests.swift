import Foundation
import Testing

@testable import agtermCore

// Dispatcher coverage for the session commands carrying per-session METADATA — flag, context, seen, status
// and restore — mirroring the `SessionMetadataCommands` split on the CLI side. Split out of
// `ControlDispatcherTests.swift` for the file size limit.
@MainActor
struct ControlDispatcherSessionMetadataTests {
    nonisolated static let sessionInfoRejections: [ControlArgs] = {
        var all = [
            ControlArgs(mode: "set"),
            ControlArgs(text: "x"),
            ControlArgs(text: "x", mode: "toggle"),
            ControlArgs(text: "x", mode: "clear"),
            ControlArgs(mode: "clear", markdown: true),
            ControlArgs(mode: "clear", hideAfter: 5),
            ControlArgs(text: "x", mode: "set", hideAfter: -1),
            ControlArgs(text: "x", mode: "set", hideAfter: 86_401),
            ControlArgs(text: "   ", mode: "set"),
            ControlArgs(text: "a\nb", mode: "set"),
            ControlArgs(text: String(repeating: "a", count: 513), mode: "set"),
        ]
        // Only a markdown parse rejects these; on Linux the source is literal text (SessionInfoMarkup).
        #if canImport(Darwin)
        all += [
            ControlArgs(text: "^[a](color: \"maroon\")", mode: "set", markdown: true),
            ControlArgs(text: "^[a](color: red)", mode: "set", markdown: true),
        ]
        #endif
        return all
    }()

    @Test(arguments: sessionInfoRejections)
    func sessionInfoRejectionNeverReachesTheHost(args: ControlArgs) async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let response = await dispatcher.dispatch(ControlRequest(cmd: .sessionInfo, args: args))

        #expect(response?.ok == false)
        #expect(actions.calls.isEmpty)
    }

    @Test func sessionStatusPassesTheTrimmedNote() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let response = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionStatus, target: "session", args: ControlArgs(status: "active", note: "  ci: waiting  ")
        ))

        #expect(response == ControlResponse(ok: true))
        #expect(actions.calls == [
            .sessionStatus(target: "session", window: nil,
                           ControlSessionStatusUpdate(status: .active, blink: nil, autoReset: nil,
                                                      sound: nil, note: "ci: waiting"))
        ])
    }

    @Test(arguments: [String(repeating: "a", count: 300), "ci\nwaiting", "   "])
    func sessionStatusRejectsAnInvalidNoteBeforeAnyMutation(note: String) async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let response = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionStatus, target: "session", args: ControlArgs(status: "active", note: note)
        ))

        #expect(response?.ok == false)
        #expect(response?.error?.hasPrefix("note ") == true)
        #expect(actions.calls.isEmpty)
    }

    @Test func sessionRestoreRejectsControlCharactersAndBadPane() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let newline = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionRestore, target: "session",
            args: ControlArgs(mode: "set", command: "echo one\necho two")
        ))
        let tab = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionRestore, target: "session",
            args: ControlArgs(mode: "set", command: "echo\tone")
        ))
        let badPane = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionRestore, target: "session",
            args: ControlArgs(mode: "set", command: "htop", pane: "middle")
        ))

        // the message names the whole control-character class, so a tab rejection is not called multi-line.
        #expect(newline == ControlResponse(ok: false, error: "command must not contain control characters"))
        #expect(tab == ControlResponse(ok: false, error: "command must not contain control characters"))
        #expect(badPane == ControlResponse(ok: false, error: "--pane must be left, right, or scratch"))
        #expect(actions.calls.isEmpty)
    }

    @Test func sessionRestoreCapsCommandAtByteLimitNotGraphemeCount() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)
        let cap = ControlRestoreOverride.maxCommandBytes

        let exact = String(repeating: "a", count: cap)
        let over = String(repeating: "a", count: cap + 1)
        // 1100 four-byte scalars = 4400 UTF-8 bytes but only 1100 characters: under the cap by grapheme
        // count, over it by BYTES — the cap is a storage bound, so this must be rejected.
        let multiByte = String(repeating: "🌍", count: 1100)

        let exactResponse = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionRestore, target: "session", args: ControlArgs(mode: "set", command: exact)))
        let overResponse = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionRestore, target: "session", args: ControlArgs(mode: "set", command: over)))
        let multiByteResponse = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionRestore, target: "session", args: ControlArgs(mode: "set", command: multiByte)))

        #expect(multiByte.count < cap)
        #expect(multiByte.utf8.count > cap)
        #expect(exactResponse == ControlResponse(ok: true))
        #expect(overResponse == ControlResponse(ok: false, error: "command too long (max \(cap) bytes)"))
        #expect(multiByteResponse == ControlResponse(ok: false, error: "command too long (max \(cap) bytes)"))
        #expect(actions.calls == [
            .sessionRestore(target: "session", window: nil, ControlSessionRestoreUpdate(pin: .pin(exact)))
        ])
    }

    @Test(arguments: [
        (ControlArgs(command: "", paneID: "token"), "session.restart takes a non-empty command, or none to replay"),
        (ControlArgs(command: "   ", paneID: "token"), "session.restart takes a non-empty command, or none to replay"),
        (ControlArgs(command: "a\nb", paneID: "token"), "command must not contain control characters"),
        (ControlArgs(command: "cld", pane: "middle"), "--pane must be left, right, or scratch"),
        (ControlArgs(command: "cld", pane: "scratch"), "session.restart does not address the scratch pane"),
        (ControlArgs(command: "cld"), "session.restart requires --pane-id or --pane"),
        (ControlArgs(command: "cld", paneID: ""), "session.restart requires --pane-id or --pane"),
        (ControlArgs(command: String(repeating: "a", count: ControlSessionRestartOptions.maxCommandBytes + 1),
                     paneID: "token"),
         "command too long (max \(ControlSessionRestartOptions.maxCommandBytes) bytes)")
    ])
    func sessionRestartRejectsBeforeTheHost(args: ControlArgs, error: String) async {
        let actions = MockControlActions()

        let response = await ControlDispatcher(actions: actions).dispatch(ControlRequest(
            cmd: .sessionRestart, target: "session", args: args))

        #expect(response == ControlResponse(ok: false, error: error))
        #expect(actions.calls.isEmpty)
    }
}
