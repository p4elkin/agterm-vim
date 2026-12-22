import Foundation
import Testing

@testable import agtermCore

@MainActor
struct ControlDispatcherOverlayTests {
    @Test func rebasedFlagValidationDoesNotDependOnTheErrorPrefix() {
        let parsed = ControlDispatcher.parseRebasedView(ControlArgs(command: "cat", project: "/repo"), command: "custom-prefix")
        switch parsed {
        case .rejected(let response): #expect(response.error == "custom-prefix: --project requires --rebased")
        case .view: Issue.record("changing the error prefix must not bypass --rebased validation")
        }
    }

    @Test func aRebasedPaneOpenRoutesItsViewProjectAndCallbackCwd() async throws {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)
        _ = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayOpen, target: "s",
            args: ControlArgs(cwd: "/callback", pane: "left", rebased: true, diff: "A..", workingTree: true,
                              project: "/repo", onClose: "/bin/flush")))
        #expect(actions.calls == [.overlayOpen(target: "s", window: nil,
            ControlSessionOverlayOpenOptions(command: "", cwd: "/callback", wait: false, sizePercent: nil, backgroundColor: nil,
                pane: .left, rebased: true, rebasedDiff: RebasedDiff(spec: "A.."),
                rebasedView: try #require(RebasedView(diff: "A..", workingTree: true)), rebasedProject: "/repo", rebasedOnClose: "/bin/flush"))])
    }

    @Test(arguments: [
        (ControlArgs(command: "cat", workingTree: true), "--working-tree requires --rebased"),
        (ControlArgs(command: "cat", file: "/repo/a"), "--file requires --rebased"),
        (ControlArgs(command: "cat", project: "/repo"), "--project requires --rebased"),
        (ControlArgs(command: "cat", onClose: "/bin/flush"), "--on-close requires --rebased"),
        (ControlArgs(rebased: true, workingTree: true), "--working-tree requires --diff"),
        (ControlArgs(rebased: true, diff: "A..B", workingTree: true), "--working-tree requires a default head or a merge-base range"),
        (ControlArgs(rebased: true, diff: "A..", file: "/repo/a"), "--file cannot be combined with --diff"),
        (ControlArgs(rebased: true, file: "a\tb.kt"), "invalid --file target"),
        (ControlArgs(rebased: true, file: "a.kt:0"), "invalid --file target")
    ])
    func invalidRebasedViewFlagsRefuseBeforeAnyAction(args: ControlArgs, detail: String) async {
        let actions = MockControlActions()
        let response = await ControlDispatcher(actions: actions).dispatch(ControlRequest(cmd: .sessionOverlayOpen, args: args))
        #expect(response == ControlResponse(ok: false, error: "session.overlay.open: " + detail))
        #expect(actions.calls.isEmpty)
    }

    @Test func overlayCloseRoutesAValidatedOverlayID() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)
        let id = UUID()
        _ = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayClose, target: "s", args: ControlArgs(window: "w", overlay: id.uuidString)))
        #expect(actions.calls == [.overlayCloseID(target: "s", window: "w", overlay: id)])
    }

    @Test(arguments: [("invalid", nil as String?), (UUID().uuidString, "left")])
    func overlayCloseRefusesInvalidOrConflictingSelectors(id: String, pane: String?) async {
        let actions = MockControlActions()
        let response = await ControlDispatcher(actions: actions).dispatch(ControlRequest(cmd: .sessionOverlayClose,
                                                                                       args: ControlArgs(pane: pane, overlay: id)))
        #expect(!response!.ok)
        #expect(actions.calls.isEmpty)
    }

    @Test func rebasedOpenRoutesItsOwnContentWithTheProject() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)
        _ = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayOpen, target: "session",
                                                     args: ControlArgs(cwd: "/repo", sizePercent: 60, rebased: true)))
        #expect(actions.calls == [
            .overlayOpen(target: "session", window: nil,
                         ControlSessionOverlayOpenOptions(command: "", cwd: "/repo", wait: false, sizePercent: 60,
                                                          backgroundColor: nil, rebased: true))
        ])
    }

    @Test func rebasedDiffRoutesTheParsedRange() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)
        _ = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayOpen, target: "session",
                                                     args: ControlArgs(cwd: "/repo", rebased: true, diff: "main...")))
        #expect(actions.calls == [
            .overlayOpen(target: "session", window: nil,
                         ControlSessionOverlayOpenOptions(command: "", cwd: "/repo", wait: false, sizePercent: nil,
                                                          backgroundColor: nil, rebased: true,
                                                          rebasedDiff: RebasedDiff(base: "main", head: "HEAD", mergeBase: true),
                                                          rebasedView: RebasedView(diff: "main...")))
        ])
    }

    @Test(arguments: [
        (ControlArgs(command: "cat", diff: "a..b"), "session.overlay.open: --diff requires --rebased"),
        (ControlArgs(rebased: true, diff: "-p"), "session.overlay.open: invalid --diff range"),
    ])
    func rebasedDiffRefusesAMisuse(_ args: ControlArgs, _ error: String) async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)
        let response = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayOpen, target: "session", args: args))
        #expect(response == ControlResponse(ok: false, error: error))
        #expect(actions.calls.isEmpty)
    }

    @Test(arguments: [
        (ControlArgs(command: "cat", rebased: true), "COMMAND"),
        (ControlArgs(html: "/tmp/r.html", rebased: true), "--html"),
        (ControlArgs(url: "http://localhost:5173/", rebased: true), "--url"),
        (ControlArgs(wait: true, rebased: true), "--wait"),
        (ControlArgs(javascript: true, rebased: true), "--js"),
        (ControlArgs(navigation: true, rebased: true), "--navigation"),
        (ControlArgs(chromeless: true, rebased: true), "--chromeless"),
        (ControlArgs(persistent: true, rebased: true), "--persistent"),
        (ControlArgs(browse: true, rebased: true), "--browse"),
        (ControlArgs(color: "#102030", rebased: true), "--background-color"),
        (ControlArgs(tail: 20, rebased: true), "--tail"),
        (ControlArgs(followFile: true, rebased: true), "--follow-file"),
    ])
    func rebasedRejectsOtherOccupantsAndTheirOptions(_ args: ControlArgs, _ option: String) async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)
        let response = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayOpen, target: "session", args: args))
        #expect(response == ControlResponse(ok: false, error: "session.overlay.open: --rebased cannot be combined with \(option)"))
        #expect(actions.calls.isEmpty)
    }

    @Test func sessionOverlayOpenRoutesRespawnOnlyWithACommand() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)
        var program = ControlArgs(command: "cat")
        program.respawn = true
        var page = ControlArgs(html: "/tmp/a.html")
        page.respawn = true
        var rebased = ControlArgs()
        rebased.rebased = true
        rebased.respawn = true

        _ = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayOpen, target: "session", args: program))
        let refused = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayOpen, target: "session", args: page))
        let refusedRebased = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayOpen, target: "session", args: rebased))

        guard case .overlayOpen(_, _, let options) = actions.calls.first else { Issue.record("no open"); return }
        #expect(options.respawn)
        #expect(actions.calls.count == 1)
        #expect(refused == ControlResponse(ok: false, error: OverlayRespawnError.needsCommand))
        #expect(refusedRebased == ControlResponse(ok: false, error: OverlayRespawnError.withRebased))
    }

    @Test func sessionOverlaySubmitRoutesValuePaneAndWindow() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let submit = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionOverlaySubmit, target: "session", args: ControlArgs(window: "win", pane: "right", value: "")))

        #expect(submit == ControlResponse(ok: true))
        #expect(actions.calls == [.overlaySubmit(target: "session", window: "win", pane: .right, value: "")])

        _ = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayDraft, target: "session", args: ControlArgs(pane: "right", value: "x")))
        #expect(actions.calls.last == .overlayDraft(target: "session", window: nil, pane: .right, value: "x"))
        let missing = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayDraft, target: "session"))
        #expect(missing == ControlResponse(ok: false, error: OverlayHtmlError.draftValue))
    }

    @Test func sendRequiresAValue() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let missing = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlaySend, target: "session"))

        #expect(missing == ControlResponse(ok: false, error: OverlayHtmlError.sendValue))
        #expect(actions.calls.isEmpty)
    }

    @Test func sendPassesPaneAndValueToActions() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let sent = await dispatcher.dispatch(ControlRequest(
            cmd: .sessionOverlaySend, target: "session", args: ControlArgs(window: "win", pane: "right", value: "")))

        #expect(sent == ControlResponse(ok: true))
        #expect(actions.calls == [.overlaySend(target: "session", window: "win", pane: .right, value: "")])
    }

    @Test func pushNeedsAValidPageAndAValue() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)
        let page = UUID()

        let noPage = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayPush, args: ControlArgs(value: "x")))
        let badPage = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayPush, args: ControlArgs(value: "x", page: "not-a-uuid")))
        let noValue = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayPush, args: ControlArgs(page: page.uuidString)))

        #expect(noPage == ControlResponse(ok: false, error: OverlayHtmlError.pushPage))
        #expect(badPage == ControlResponse(ok: false, error: OverlayHtmlError.invalidPageID))
        #expect(noValue == ControlResponse(ok: false, error: OverlayHtmlError.pushValue))
        #expect(actions.calls.isEmpty)

        let pushed = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayPush, target: "ignored",
                                                              args: ControlArgs(value: "", page: page.uuidString.lowercased())))
        #expect(pushed == ControlResponse(ok: true))
        #expect(actions.calls == [.pagePush(page, value: "")])
    }

    @Test func pullRejectsANegativeAfter() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        for after in ["-1", "x", "1.5", ""] {
            let refused = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayPull, target: "session", args: ControlArgs(after: after)))
            #expect(refused == ControlResponse(ok: false, error: OverlayHtmlError.pullAfter))
        }
        #expect(actions.calls.isEmpty)
    }

    @Test func pullReadsTheSlotOrThePage() async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)
        let page = UUID()

        _ = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayPull, target: "session", args: ControlArgs(window: "win", pane: "right")))
        _ = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayPull, target: "session", args: ControlArgs(after: "4")))
        _ = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayPull, args: ControlArgs(after: "2", page: page.uuidString)))
        let badPage = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayPull, args: ControlArgs(page: "nope")))
        let badPane = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayPull, target: "session", args: ControlArgs(pane: "middle")))

        #expect(actions.calls == [
            .overlayPull(target: "session", window: "win", pane: .right, after: 0),
            .overlayPull(target: "session", window: nil, pane: nil, after: 4),
            .pagePull(page, after: 2),
        ])
        #expect(badPage == ControlResponse(ok: false, error: OverlayHtmlError.invalidPageID))
        #expect(badPane?.ok == false)
    }

    @Test(arguments: [
        (ControlArgs(command: "cat", html: "/tmp/r.html"), OverlayHtmlError.commandAndHtml),
        (ControlArgs(wait: true, html: "/tmp/r.html"), OverlayHtmlError.waitWithHtml),
        (ControlArgs(cwd: "/tmp/a", html: "/tmp/b/r.html"), "session.overlay.open: html file is outside cwd"),
        (ControlArgs(cwd: "/tmp/r.html", html: "/tmp/r.html"), "session.overlay.open: cwd must be a directory containing the html file"),
        (ControlArgs(html: "r.html"), "session.overlay.open: html file must be an absolute path"),
        (ControlArgs(cwd: "/", html: "/tmp/r.html"), "session.overlay.open: cwd must not be / or the home directory"),
        (ControlArgs(cwd: NSHomeDirectory(), html: NSHomeDirectory() + "/r.html"),
         "session.overlay.open: cwd must not be / or the home directory"),
        (ControlArgs(sizePercent: 50, pane: "left", html: "/tmp/r.html"), PaneOverlayError.sizePercentConflict),
        (ControlArgs(command: "cat", navigation: true), OverlayHtmlError.navigationWithoutPage),
        (ControlArgs(command: "cat", javascript: true), OverlayHtmlError.javascriptWithoutPage),
        (ControlArgs(command: "cat", chromeless: true), OverlayHtmlError.chromelessRequiresFile),
        (ControlArgs(command: "cat", javascript: true, acceptFiles: true), OverlayHtmlError.acceptFilesRequiresHtml),
        (ControlArgs(url: "http://localhost:5173/", javascript: true, acceptFiles: true), OverlayHtmlError.acceptFilesRequiresHtml),
        (ControlArgs(html: "/tmp/r.html", acceptFiles: true), OverlayHtmlError.acceptFilesRequiresJS),
        (ControlArgs(url: "http://example.com/", chromeless: true), OverlayHtmlError.chromelessRequiresLoopback),
        (ControlArgs(url: "http://127.0.0.2:8792/", chromeless: true), OverlayHtmlError.chromelessRequiresLoopback),
        (ControlArgs(navigation: true, url: "http://localhost:5173/", chromeless: true), OverlayHtmlError.chromelessWithNavigation),
        (ControlArgs(html: "/tmp/r.html", navigation: true, chromeless: true), OverlayHtmlError.chromelessWithNavigation),
        (ControlArgs(command: "cat", persistent: true), OverlayHtmlError.persistentRequiresURL),
        (ControlArgs(html: "/tmp/r.html", persistent: true), OverlayHtmlError.persistentRequiresURL),
        (ControlArgs(command: "cat", browse: true), OverlayHtmlError.browseRequiresURL),
        (ControlArgs(html: "/tmp/r.html", browse: true), OverlayHtmlError.browseRequiresURL),
        (ControlArgs(url: "http://localhost:5173/", chromeless: true, browse: true), OverlayHtmlError.chromelessWithBrowse),
        (ControlArgs(html: "/tmp/r.html", url: "http://localhost:5173/"), OverlayHtmlError.htmlAndURL),
        (ControlArgs(command: "cat", url: "http://localhost:5173/"), OverlayHtmlError.commandAndURL),
        (ControlArgs(wait: true, url: "http://localhost:5173/"), OverlayHtmlError.waitWithURL),
        (ControlArgs(cwd: "/tmp", url: "http://localhost:5173/"), OverlayHtmlError.cwdWithURL),
        (ControlArgs(url: "ftp://example.com/"), OverlayHtmlError.invalidURL),
        (ControlArgs(url: "localhost:5173"), OverlayHtmlError.invalidURL),
    ])
    func htmlOpenRejectsInvalidInputsBeforeCallingActions(_ args: ControlArgs, _ error: String) async {
        let actions = MockControlActions()
        let dispatcher = ControlDispatcher(actions: actions)

        let response = await dispatcher.dispatch(ControlRequest(cmd: .sessionOverlayOpen, target: "session", args: args))

        #expect(response == ControlResponse(ok: false, error: error))
        #expect(actions.calls.isEmpty)
    }
}
