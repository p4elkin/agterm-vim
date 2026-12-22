import Foundation
import Testing

@testable import agtermCore

@MainActor
struct ControlDispatcherTests {
    @Test func normalModeParsesModesAndKeepsExactResponse() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)
        actions.nextNormalModeResponse = ControlResponse(ok: true)

        let response = await dispatcher.dispatch(ControlRequest(cmd: .normalMode, args: ControlArgs(mode: "on")))

        #expect(response == ControlResponse(ok: true))
        #expect(actions.calls == [.normalMode(.on)])
    }

    @Test func normalModeDefaultsToToggle() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        _ = await dispatcher.dispatch(ControlRequest(cmd: .normalMode))

        #expect(actions.calls == [.normalMode(.toggle)])
    }

    @Test func normalModeOffReachesActions() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        _ = await dispatcher.dispatch(ControlRequest(cmd: .normalMode, args: ControlArgs(mode: "off")))

        #expect(actions.calls == [.normalMode(.off)])
    }

    // an unknown token must never reach the host: entering the mode takes the keyboard away from the
    // terminal, so a typo that silently toggled it would be worse than an error.
    @Test func normalModeRejectsUnknownModeWithoutCallingActions() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let response = await dispatcher.dispatch(ControlRequest(cmd: .normalMode, args: ControlArgs(mode: "normal")))

        #expect(response == ControlResponse(ok: false, error: "invalid mode: normal"))
        #expect(actions.calls.isEmpty)
    }

    @Test func normalModePassesTheHostErrorThrough() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)
        actions.nextNormalModeResponse = ControlResponse(ok: false, error: "no open window")

        let response = await dispatcher.dispatch(ControlRequest(cmd: .normalMode, args: ControlArgs(mode: "on")))

        #expect(response == ControlResponse(ok: false, error: "no open window"))
    }

    @Test func sessionSelectGoCloseAndRenameRouteThroughActions() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let selected = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionSelect,
            target: "session",
            args: ControlArgs(window: "win")
        ))
        let navigated = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionGo,
            args: ControlArgs(window: "win", to: "next-attention")
        ))
        let closed = await dispatcher.dispatch(ControlRequest(cmd: .sessionClose, target: "session"))
        let renamed = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionRename,
            target: "session",
            args: ControlArgs(name: "api")
        ))
        let revealed = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionReveal,
            target: "session",
            args: ControlArgs(window: "win")
        ))

        #expect(selected == ControlResponse(ok: true))
        #expect(navigated == ControlResponse(ok: true))
        #expect(closed == ControlResponse(ok: true))
        #expect(renamed == ControlResponse(ok: true))
        #expect(revealed == ControlResponse(ok: true))
        #expect(actions.calls == [
            .sessionSelect(target: "session", window: "win"),
            .sessionGo(window: "win", .nextAttention),
            .sessionClose(target: "session", window: nil),
            .sessionRename(target: "session", window: nil, "api"),
            .sessionReveal(target: "session", window: "win")
        ])
    }

    // a command its handler does not expect ends the app with every terminal in it
    @Test(arguments: [
        "{}",
        #"""
        {"mode":"?","pane":"?","paneID":"?","to":"?","axis":"?","status":"?","tint":"?","text":"a\u0000b","lines":-1,"limit":-1,
        "sizePercent":0,"percent":900,"width":-5,"height":-5,"ratio":9,"position":"?","page":"?","run":"?","kinds":["?"],
        "spinner":"?","context":"a\nb","title":"t","query":"","host":"-x","opacity":9}
        """#,
        #"""
        {"mode":"toggle","pane":"left","to":"next","status":"active","tint":"red","text":"a","lines":5,"sizePercent":50,
        "width":100,"height":100,"x":1,"y":1,"sidebarWidth":200,"ratio":0.5,"name":"n","title":"t","body":"b","message":"m",
        "query":"q","host":"box","value":"v","command":"top","workspace":"w","html":"/tmp/a.html","prompt":"p",
        "items":[{"id":"a","label":"A"}],"identity":"left","context":"c"}
        """#,
        #"""
        {"mode":"on","to":"top","name":"n","input":"line","choices":[{"id":"a","label":"A"}],"title":"t","full":true,"all":true,
        "buttons":[{"id":"y","label":"Y","hotkey":"y"}],"parent":"p","image":"/tmp/a.png","current":true,"percent":40,
        "before":"b","close":true}
        """#,
        #"""
        {"pdf":"/tmp/a.pdf","targets":["a","b"],"workspace":"w","kinds":["status"],"run":"8B0B4B57-6E0B-4B7E-9B34-0D2C3B0E9E7A",
        "after":"1","input":"text","buttons":[{"id":"y","label":"Y"}],"title":"t","mode":"show"}
        """#
    ])
    func everyCommandIsAnsweredWhateverItsArguments(json: String) async throws {
        let args = try JSONDecoder().decode(ControlArgs.self, from: Data(json.utf8))
        let dispatcher = ControlDispatcher(actions: MockControlActions(), bus: MessageBus())
        for command in Command.allCases where command != .debugAppearance {
            let reply = await dispatcher.dispatch(ControlRequest(cmd: command, target: "session", args: args))
            #expect(reply != nil, "\(command)")
        }
    }

    @Test func sessionCloseRoutesBatchTargets() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let closed = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionClose,
            args: ControlArgs(targets: ["a", "b"], window: "win")
        ))
        let empty = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionClose,
            args: ControlArgs(targets: [])
        ))

        #expect(closed == ControlResponse(ok: true))
        #expect(empty == ControlResponse(ok: false, error: "session.close requires at least one --target"))
        #expect(actions.calls == [
            .sessionCloseBatch(targets: ["a", "b"], window: "win")
        ])
    }

    @Test func splitScratchFocusAndResizeRouteParsedInputs() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let split = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionSplit,
            target: "session",
            args: ControlArgs(mode: "off", axis: "horizontal", window: "win")
        ))
        let splitClose = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionSplitClose,
            target: "session",
            args: ControlArgs(window: "win")
        ))
        let scratch = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionScratch,
            target: "session",
            args: ControlArgs(mode: "on", command: "htop")
        ))
        let followed = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionScratch,
            target: "session",
            args: ControlArgs(mode: "on", follow: true)
        ))
        let focus = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionFocus,
            target: "session",
            args: ControlArgs(pane: "right")
        ))
        let resize = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionResize,
            target: "session",
            args: ControlArgs(window: "win", ratioDelta: -0.1)
        ))

        #expect(split == ControlResponse(ok: true))
        #expect(splitClose == ControlResponse(ok: true))
        #expect(scratch == ControlResponse(ok: true))
        #expect(followed == ControlResponse(ok: true))
        #expect(focus == ControlResponse(ok: true))
        #expect(resize == ControlResponse(ok: true))
        #expect(actions.calls == [
            .sessionSplit(target: "session", window: "win", "off", .topBottom, command: nil),
            .sessionSplitClose(target: "session", window: "win"),
            .sessionScratch(target: "session", window: nil, "on", command: "htop", follow: false),
            .sessionScratch(target: "session", window: nil, "on", command: nil, follow: true),
            .sessionFocus(target: "session", window: nil, "right"),
            .sessionResize(target: "session", window: "win", .delta(-0.1))
        ])
    }

    @Test func splitRoutesTheCommandAndWait() async {
        let actions = MockControlActions()
        let response = await ControlDispatcher(actions: actions).dispatch(ControlRequest(
            cmd: .sessionSplit,
            target: "session",
            args: ControlArgs(mode: "on", command: "c", wait: true, window: "win")
        ))

        #expect(response == ControlResponse(ok: true))
        #expect(actions.calls == [
            .sessionSplit(target: "session", window: "win", "on", nil,
                          command: ControlSplitCommand(command: "c", wait: true))
        ])
    }

    @Test func splitWithoutACommandStillReachesTheAxisForm() async {
        let actions = MockControlActions()
        let response = await ControlDispatcher(actions: actions).dispatch(ControlRequest(
            cmd: .sessionSplit,
            target: "session",
            args: ControlArgs(mode: "on", axis: "vertical")
        ))

        #expect(response == ControlResponse(ok: true))
        #expect(actions.calls == [
            .sessionSplit(target: "session", window: nil, "on", .leftRight, command: nil)
        ])
    }

    @Test func splitWaitWithoutACommandIsRejectedBeforeDispatch() async {
        let actions = MockControlActions()
        let response = await ControlDispatcher(actions: actions).dispatch(ControlRequest(
            cmd: .sessionSplit, args: ControlArgs(mode: "on", wait: true)
        ))
        #expect(response == ControlResponse(ok: false, error: "--wait needs --command"))
        #expect(actions.calls.isEmpty)
    }

    @Test func legacySplitHostForwardsAPlainSplitAndRefusesACommand() async {
        let actions = DefaultsOnlyActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let forwarded = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionSplit, target: "session", args: ControlArgs(mode: "on", axis: "vertical")
        ))
        let refused = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionSplit, target: "session", args: ControlArgs(mode: "on", command: "c")
        ))

        #expect(forwarded == ControlResponse(ok: true))
        #expect(refused == ControlResponse(ok: false, error: "split --command is not supported here"))
        #expect(actions.calls == [
            .sessionSplit(target: "session", window: nil, "on", .leftRight, command: nil)
        ])
    }

    // `validatePaneArgument` has always accepted the role and position aliases, but the app matched raw
    // spellings, so `--pane split` validated on the client and then failed on the server. The parse lives in
    // the dispatcher now, and these are the spellings it has to canonicalize for every pane-taking command.
    @Test func paneTakingCommandsCanonicalizeTheAliases() async {
        let aliases: [(String, StatusPane)] = [("left", .left), ("primary", .left), ("top", .left),
                                               ("right", .right), ("split", .right), ("bottom", .right),
                                               ("scratch", .scratch)]
        for (spelling, expected) in aliases {
            let actions = MockControlActions()
            let dispatcher = ControlDispatcher(actions: actions)

            _ = await dispatcher.dispatch(ControlRequest(cmd: .sessionType, target: "s",
                                                         args: ControlArgs(text: "x", pane: spelling)))
            _ = await dispatcher.dispatch(ControlRequest(cmd: .sessionText, target: "s",
                                                         args: ControlArgs(pane: spelling)))
            _ = await dispatcher.dispatch(ControlRequest(cmd: .fontInc, target: "s",
                                                         args: ControlArgs(pane: spelling)))

            #expect(actions.calls == [
                .sessionType(target: "s", window: nil,
                             ControlSessionTypeOptions(text: "x", select: false, pane: expected)),
                .sessionText(target: "s", window: nil,
                             ControlSessionTextOptions(pane: expected, all: false, lines: nil)),
                .font(target: "s", window: nil, pane: expected, "increase_font_size:1")
            ], "--pane \(spelling) must resolve to \(expected) on every command that takes it")
        }
    }

    // a raw socket client runs no `validate()`, so the rejection is the dispatcher's. Parsing the value moved
    // there, but the wording these three have answered since they shipped did not, so it stays
    // `invalid pane: <value>` rather than `session.status`'s pinned string. The action must not be reached.
    @Test func paneTakingCommandsRejectAnUnknownPaneWithoutCallingTheAction() async {
        let requests: [ControlRequest] = [
            ControlRequest(cmd: .sessionType, target: "s", args: ControlArgs(text: "x", pane: "middle")),
            ControlRequest(cmd: .sessionText, target: "s", args: ControlArgs(pane: "middle")),
            ControlRequest(cmd: .fontInc, target: "s", args: ControlArgs(pane: "middle")),
            ControlRequest(cmd: .fontDec, target: "s", args: ControlArgs(pane: "middle")),
            ControlRequest(cmd: .fontReset, target: "s", args: ControlArgs(pane: "middle"))
        ]
        for request in requests {
            let actions = MockControlActions()
            let dispatcher = ControlDispatcher(actions: actions)

            let response = await dispatcher.dispatch(request)

            #expect(response == ControlResponse(ok: false, error: "invalid pane: middle"),
                    "\(request.cmd.rawValue) must answer its own pane rejection")
            #expect(actions.calls.isEmpty, "\(request.cmd.rawValue) must not reach the action")
        }
    }

    @Test func sessionTypeRejectsNulBeforeCallingActions() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let response = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionType, target: "session",
            args: ControlArgs(text: "safe\u{0}danger\n")
        ))

        #expect(response == ControlResponse(ok: false, error: "text must not contain a NUL byte"))
        // no action call is what pins #455: the pre-fix path typed "safe" and still sent the Return.
        #expect(actions.calls.isEmpty)
    }

    @Test func surfaceCursorAndSessionTypeForwardThePaneID() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        _ = await dispatcher.dispatch(ControlRequest(cmd: .surfaceCursor, target: "s1", args: ControlArgs(paneID: "tok")))
        _ = await dispatcher.dispatch(ControlRequest(cmd: .sessionType, target: "s1",
                                                     args: ControlArgs(text: "x", pane: "right", paneID: "tok")))

        #expect(actions.calls == [
            .surfaceCursor(target: "s1", window: nil, paneID: "tok"),
            .sessionType(target: "s1", window: nil,
                         ControlSessionTypeOptions(text: "x", select: false, pane: .right, paneID: "tok")),
        ])
    }

    @Test func windowRemoteOpenPassesATrimmedHostAndRefusesOneSshCannotTake() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)
        actions.nextWindowRemoteOpenResponse = ControlResponse(ok: true, result: ControlResult(id: "win"))

        let opened = await dispatcher.dispatch(ControlRequest(cmd: .windowRemoteOpen, args: ControlArgs(host: " buildbox ")))
        let missing = await dispatcher.dispatch(ControlRequest(cmd: .windowRemoteOpen))
        let option = await dispatcher.dispatch(ControlRequest(cmd: .windowRemoteOpen, args: ControlArgs(host: "-oProxyCommand=x")))
        let spaced = await dispatcher.dispatch(ControlRequest(cmd: .windowRemoteOpen, args: ControlArgs(host: "a b")))

        #expect(opened == ControlResponse(ok: true, result: ControlResult(id: "win")))
        #expect(missing?.error == "window.remote.open requires a host")
        #expect(option?.error == "window.remote.open: not a host ssh can be given")
        #expect(spaced?.error == "window.remote.open: not a host ssh can be given")
        #expect(actions.calls == [.windowRemoteOpen(host: "buildbox", originWindow: nil)])
    }

    // an agterm-linux host that implements only the unpinned run must refuse a pinned one, never run it in the focused pane
    @Test func aHostThatCannotPlacePanesRefusesAPinnedCustomCommand() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let pinned = await dispatcher.dispatch(ControlRequest(cmd: .keymapRunPane, target: "a", args: ControlArgs(name: "Deploy", paneID: "P")))
        #expect(pinned == ControlResponse(ok: false, error: ControlActionsUnsupported.message("keymap.run.pane")))
        #expect(actions.calls.isEmpty)

        let plain = await dispatcher.dispatch(ControlRequest(cmd: .keymapRun, target: "a", args: ControlArgs(name: "Deploy")))
        #expect(plain?.ok == true)
    }
}
