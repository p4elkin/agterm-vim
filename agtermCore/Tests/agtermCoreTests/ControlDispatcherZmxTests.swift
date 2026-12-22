import Foundation
import Testing

@testable import agtermCore

/// Dispatcher coverage for `restore.mode` and the zmx group, kept out of the general dispatcher suite
/// because these turn on policy and inventory state rather than on target resolution.
@MainActor
struct ControlDispatcherZmxTests {
    private func dispatch(_ request: ControlRequest, _ actions: some ControlActions) async -> ControlResponse? {
        await ControlDispatcher(actions: actions).dispatch(request)
    }

    /// One refusal case: the request shape and the exact error it must produce before the host is called.
    struct KillRefusal {
        let target: String?
        let pane: String?
        let force: Bool
        let error: String
    }

    @Test(arguments: [
        KillRefusal(target: nil, pane: "left", force: true, error: "zmx.kill requires an explicit --target"),
        KillRefusal(target: "abc", pane: nil, force: true, error: "zmx.kill requires --pane left|right"),
        KillRefusal(target: "abc", pane: "scratch", force: true, error: "zmx.kill requires --pane left|right"),
        KillRefusal(target: "abc", pane: "left", force: false, error: "zmx.kill requires --force"),
    ])
    func zmxKillRefusesBeforeTheHostIsCalled(refusal: KillRefusal) async throws {
        let actions = MockControlActions()
        let args = ControlArgs(force: refusal.force ? true : nil, pane: refusal.pane)
        let request = ControlRequest(cmd: .zmxKill, target: refusal.target, args: args)

        let response = try #require(await dispatch(request, actions))
        #expect(!response.ok)
        #expect(response.error == refusal.error)
        // the refusal names no owner: the dispatcher cannot resolve one, the inventory can
        #expect(actions.calls.isEmpty)
    }

    @Test(arguments: [("left", ZmxPaneRole.left), ("primary", .left), ("right", .right), ("split", .right)])
    func zmxKillPassesTheResolvedPaneToTheHost(spelling: String, role: ZmxPaneRole) async throws {
        let actions = MockControlActions()
        let args = ControlArgs(force: true, window: "w1", pane: spelling)
        let request = ControlRequest(cmd: .zmxKill, target: "abc", args: args)

        let response = try #require(await dispatch(request, actions))
        #expect(response.ok)
        #expect(actions.calls == [.zmxKill(target: "abc", window: "w1", pane: role)])
    }

    struct PinnedKill: Sendable {
        let target: String?
        let pane: String?
        let force: Bool
        let paneID: String?
    }

    @Test(arguments: [
        (PinnedKill(target: nil, pane: "left", force: true, paneID: "p1"), "zmx.kill.pane requires an explicit --target"),
        (PinnedKill(target: "abc", pane: nil, force: true, paneID: "p1"), "zmx.kill.pane requires --pane left|right"),
        (PinnedKill(target: "abc", pane: "left", force: false, paneID: "p1"), "zmx.kill.pane requires --force"),
        (PinnedKill(target: "abc", pane: "left", force: true, paneID: nil), "zmx.kill.pane requires --pane-id"),
        (PinnedKill(target: "abc", pane: "left", force: true, paneID: " "), "zmx.kill.pane requires --pane-id"),
    ])
    func zmxKillPaneRefusesBeforeTheHostIsCalled(kill: PinnedKill, error: String) async throws {
        let actions = MockControlActions()
        let args = ControlArgs(force: kill.force ? true : nil, pane: kill.pane, paneID: kill.paneID)

        let response = try #require(await dispatch(ControlRequest(cmd: .zmxKillPane, target: kill.target, args: args), actions))

        #expect(response == ControlResponse(ok: false, error: error))
        #expect(actions.calls.isEmpty)
    }

    @Test func zmxInventoryReachesACallerThroughTheWholeResponse() throws {
        let pane = UUID()
        let claim = ZmxPaneClaim(paneIdentity: pane, pane: .right, pendingClose: true, windowID: UUID(),
                                 windowName: nil, windowState: .unindexed, workspaceID: UUID(),
                                 workspaceName: "workspace 1", sessionID: UUID(), sessionName: "build")
        let result = ZmxInventory.join(
            observed: [ZmxSessionRecord(name: ZmxSupport.daemonName(for: pane), clients: 2, leaderPID: 9),
                       ZmxSessionRecord(name: "notes", clients: 0, leaderPID: 7)],
            claims: [claim], inventoryComplete: false)
        let status = ControlRestoreStatus(configured: .live, requestedAtLaunch: .live, active: .live,
                                          unavailableReason: nil)

        let payload = ControlZmxInventory(restore: status, result: result,
                                            socketDirectory: "/tmp/agterm-zmx-e37fc371e9dbafce")
        // through the whole response, which is the boundary a caller actually reads `result.zmx` from
        let response = ControlResponse(ok: true, result: ControlResult(zmx: payload))
        let encoded = try JSONEncoder().encode(response)
        let decoded = try #require(try JSONDecoder().decode(ControlResponse.self, from: encoded).result?.zmx)

        #expect(decoded == payload)
        let json = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let rows = try #require((json["result"] as? [String: Any])?["zmx"] as? [String: Any])
        let entries = try #require(rows["entries"] as? [[String: Any]])
        let foreignRow = try #require(entries.first { $0["daemon"] as? String == "notes" })
        #expect(foreignRow["sessionID"] == nil, "an unclaimed row omits its owner fields, never nulls them")
        #expect(foreignRow["clients"] as? Int == 0)
        #expect(!decoded.inventoryComplete)
        let claimed = try #require(decoded.entries.first { $0.state == "pendingClose" })
        #expect(claimed.observation == "running")
        #expect(claimed.clients == 2)
        #expect(claimed.pane == "right")
        #expect(claimed.windowName == nil)
        #expect(claimed.windowState == "unindexed")
        #expect(claimed.sessionName == "build")

        let foreign = try #require(decoded.entries.first { $0.daemon == "notes" })
        #expect(foreign.state == "foreign")
        #expect(foreign.sessionID == nil)
    }

    @Test func zmxAttachCarriesBothTheHostAndTheRemoteSession() async {
        let actions = MockControlActions()
        let request = ControlRequest(cmd: .zmxAttach, target: "s1", args: ControlArgs(host: "buildbox"))

        _ = await ControlDispatcher(actions: actions).dispatch(request)

        #expect(actions.calls == [.zmxAttach(host: "buildbox", session: "s1", window: nil)])
    }

    @Test func zmxAttachWithAParentCarriesItAndNoWindow() async {
        let actions = MockControlActions()
        let request = ControlRequest(cmd: .zmxAttach, target: "s1", args: ControlArgs(host: "buildbox", parent: " row "))

        _ = await ControlDispatcher(actions: actions).dispatch(request)

        #expect(actions.calls == [.zmxAttachUnder(host: "buildbox", session: "s1", parent: "row")])
    }

    @Test(arguments: [
        ControlArgs(host: "buildbox", attach: "s1", parent: "row"),
        ControlArgs(host: "buildbox", window: "w", parent: "row"),
    ])
    func zmxAttachRefusesAPlacementBesideAParent(_ args: ControlArgs) async throws {
        let actions = MockControlActions()

        let response = try #require(await ControlDispatcher(actions: actions)
            .dispatch(ControlRequest(cmd: .zmxAttach, target: "s1", args: args)))

        #expect(response.error == "zmx.attach --parent takes the parent row's window")
        #expect(actions.calls.isEmpty)
    }

    @Test func aGroupAttachRefusesAParent() async throws {
        let actions = MockControlActions()

        let response = try #require(await ControlDispatcher(actions: actions)
            .dispatch(ControlRequest(cmd: .zmxAttachGroup, target: "s1", args: ControlArgs(host: "buildbox", parent: "row"))))

        #expect(response.error == "zmx.attach --parent attaches one session, not its companions")
        #expect(actions.calls.isEmpty)
    }

    @Test(arguments: ["", "  ", "row\u{1B}[31m", "two words"])
    func zmxAttachRefusesAParentThatIsNotPlain(_ parent: String) async throws {
        let actions = MockControlActions()

        let response = try #require(await ControlDispatcher(actions: actions)
            .dispatch(ControlRequest(cmd: .zmxAttach, target: "s1", args: ControlArgs(host: "buildbox", parent: parent))))

        #expect(response.error == "invalid parent")
        #expect(actions.calls.isEmpty)
    }

    @Test func anUnconvertedHostRefusesAParentByName() async throws {
        let actions = DefaultsOnlyActions()

        let response = try #require(await dispatch(
            ControlRequest(cmd: .zmxAttach, target: "s1", args: ControlArgs(host: "buildbox", parent: "row")), actions))

        #expect(response.error == "zmx.attach --parent is not supported on this platform")
        #expect(actions.calls.isEmpty)
    }

    @Test func zmxAttachBesideIsRefusedBeforeTheHost() async throws {
        let actions = MockControlActions()
        let request = ControlRequest(cmd: .zmxAttach, target: "row", args: ControlArgs(host: "buildbox", attach: "s1"))

        let response = try #require(await ControlDispatcher(actions: actions).dispatch(request))

        #expect(response.error == "zmx.attach --beside is for a headless origin")
        #expect(actions.calls.isEmpty)
    }

    @Test func zmxAttachCarriesTheWindow() async {
        let actions = MockControlActions()
        let request = ControlRequest(cmd: .zmxAttach, target: "s1", args: ControlArgs(host: "buildbox", window: "w2"))

        _ = await ControlDispatcher(actions: actions).dispatch(request)

        #expect(actions.calls == [.zmxAttach(host: "buildbox", session: "s1", window: "w2")])
    }

    @Test func anUnconvertedHostStillAttachesOverSsh() async throws {
        let actions = DefaultsOnlyActions()

        let response = try #require(await dispatch(
            ControlRequest(cmd: .zmxAttach, target: "s1", args: ControlArgs(host: "buildbox")), actions))

        #expect(response.ok)
        #expect(actions.calls == [.zmxAttach(host: "buildbox", session: "s1", window: nil)])
    }

    // the unresolved-session message names the id, so a control character reaching it would be printed
    // to a terminal by agtermctl after JSON decoding
    @Test(arguments: ["s1\nrm -rf /", "s1\u{1B}[31m", "s1\u{7F}", "s 1"])
    func zmxAttachRefusesASessionCarryingControlCharactersOrEmbeddedWhitespace(_ session: String) async {
        let actions = MockControlActions()

        let response = await ControlDispatcher(actions: actions).dispatch(
            ControlRequest(cmd: .zmxAttach, target: session, args: ControlArgs(host: "buildbox")))

        #expect(response?.error == "invalid remote session")
        #expect(actions.calls.isEmpty, "it must refuse before the host is reached")
    }

    @Test func zmxInventoryCarriesTheEndpointARemoteAttachNeeds() throws {
        let status = ControlRestoreStatus(configured: .live, requestedAtLaunch: .live, active: .live,
                                          unavailableReason: nil)
        let result = ZmxInventory.join(observed: [], claims: [], inventoryComplete: true)
        let endpoint = ControlZmxEndpoint(executable: "/Applications/agterm.app/Contents/Resources/zmx/zmx",
                                          socketDirectory: "/tmp/agterm-zmx-abc123")

        let payload = ControlZmxInventory(restore: status, result: result,
                                          socketDirectory: "/tmp/agterm-zmx-abc123", endpoint: endpoint)
        let response = ControlResponse(ok: true, result: ControlResult(zmx: payload))
        let encoded = try JSONEncoder().encode(response)
        let decoded = try #require(try JSONDecoder().decode(ControlResponse.self, from: encoded).result?.zmx)

        #expect(decoded.endpoint == endpoint)
        let json = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let zmx = try #require((json["result"] as? [String: Any])?["zmx"] as? [String: Any])
        let wire = try #require(zmx["endpoint"] as? [String: Any])
        #expect(wire["socketDirectory"] as? String == "/tmp/agterm-zmx-abc123")
    }

    @Test func zmxInventoryOmitsTheEndpointRatherThanNullingIt() throws {
        let status = ControlRestoreStatus(configured: .none, requestedAtLaunch: .none, active: .none,
                                          unavailableReason: nil)
        let result = ZmxInventory.join(observed: [], claims: [], inventoryComplete: true)

        let payload = ControlZmxInventory(restore: status, result: result,
                                          socketDirectory: "/tmp/agterm-zmx-abc123")
        let encoded = try JSONEncoder().encode(ControlResponse(ok: true, result: ControlResult(zmx: payload)))
        let decoded = try #require(try JSONDecoder().decode(ControlResponse.self, from: encoded).result?.zmx)

        #expect(decoded.endpoint == nil)
        let json = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let zmx = try #require((json["result"] as? [String: Any])?["zmx"] as? [String: Any])
        #expect(zmx["endpoint"] == nil, "a remote reader tells an older server apart by absence")
    }

    @Test func theWholeResponseCarriesTheStatusAndKeepsAFutureModeIntact() throws {
        let status = ControlRestoreStatus(configured: .live, requestedAtLaunch: .live, active: .live,
                                          unavailableReason: nil)
        let response = ControlResponse(ok: true, result: ControlResult(restore: status))
        let decoded = try JSONDecoder().decode(ControlResponse.self, from: JSONEncoder().encode(response))
        #expect(decoded.result?.restore == status)

        let json = try #require(try JSONSerialization
            .jsonObject(with: JSONEncoder().encode(response)) as? [String: Any])
        let result = try #require(json["result"] as? [String: Any])
        let restore = try #require(result["restore"] as? [String: Any])
        #expect(restore["configured"] as? String == "live")
        #expect(restore["unavailableReason"] == nil, "an absent reason must be omitted, not null")

        // a future server's mode must reach a stale CLI intact, nested where a caller actually reads it,
        // rather than collapsing to `none` the way RestoreMode's own lossy decoder would
        let future = Data("""
        {"ok":true,"result":{"restore":{"configured":"mirrored","requestedAtLaunch":"live",\
        "active":"live","restartRequired":true}}}
        """.utf8)
        let fromFuture = try JSONDecoder().decode(ControlResponse.self, from: future)
        #expect(fromFuture.result?.restore?.configured == "mirrored")
    }

    @Test func anOlderAttachHostRefusesExplicitWindowPlacement() async throws {
        let actions = DefaultsOnlyActions()
        let response = try #require(await dispatch(ControlRequest(cmd: .zmxAttach, target: "s1",
            args: ControlArgs(host: "buildbox", window: "other")), actions))
        #expect(!response.ok)
        #expect(response.error == "zmx.attach --window is not supported on this platform")
        #expect(actions.calls.isEmpty)
    }

    @Test func resetRefusesWithoutForce() async throws {
        let actions = MockControlActions()

        let response = try #require(await dispatch(ControlRequest(cmd: .zmxReset), actions))

        #expect(!response.ok)
        #expect(response.error == "zmx.reset requires --force")
        #expect(actions.calls.isEmpty)
    }

    @Test func hostlessZmxNewPassesCreationOptions() async throws {
        let actions = MockControlActions()
        let options = ControlZmxNewOptions(name: "two words", command: "echo hello", cwd: "/x")
        let response = try #require(await dispatch(ControlRequest(cmd: .zmxNew,
            args: ControlArgs(name: options.name, cwd: options.cwd, command: options.command)), actions))

        #expect(response.ok)
        #expect(actions.calls == [.zmxNew(options)])
    }

    @Test func hostedZmxNewCarriesTheLocalWindowSeparately() async throws {
        let actions = MockControlActions()
        let options = ControlZmxNewOptions(name: "t", command: "c", cwd: "/x")
        let response = try #require(await dispatch(ControlRequest(cmd: .zmxNew,
            args: ControlArgs(name: "t", cwd: "/x", host: " p4linux ", command: "c", window: " W ")), actions))

        #expect(response.ok)
        #expect(actions.calls == [.zmxNewRemote(host: "p4linux", options: options, window: "W")])
    }

    @Test(arguments: ["-option", "bad host", "bad\nhost"])
    func zmxNewRefusesInvalidHostsBeforeAnyAction(_ host: String) async throws {
        let actions = MockControlActions()
        let response = try #require(await dispatch(ControlRequest(cmd: .zmxNew, args: ControlArgs(host: host)), actions))

        #expect(response.error == "invalid host")
        #expect(actions.calls.isEmpty)
    }

    @Test(arguments: ["bad\nname", "bad\u{1B}name", "bad\u{7F}name"])
    func zmxNewRefusesControlCharactersInNamesBeforeAnyAction(_ name: String) async throws {
        let actions = MockControlActions()
        let response = try #require(await dispatch(ControlRequest(cmd: .zmxNew, args: ControlArgs(name: name)), actions))

        #expect(!response.ok)
        #expect(actions.calls.isEmpty)
    }

    @Test(arguments: [nil, "", "   "] as [String?])
    func zmxNewWithoutAUsableHostIsLocal(_ host: String?) async throws {
        let actions = MockControlActions()
        #expect(try #require(await dispatch(ControlRequest(cmd: .zmxNew, args: ControlArgs(host: host)), actions)).ok)
        #expect(actions.calls == [.zmxNew(ControlZmxNewOptions())])
    }

    @Test(arguments: [nil, "buildbox"] as [String?])
    func zmxNewDefaultsRefuseWithoutCreatingAnything(_ host: String?) async throws {
        let actions = DefaultsOnlyActions()
        let response = try #require(await dispatch(ControlRequest(cmd: .zmxNew, args: ControlArgs(host: host)), actions))

        #expect(!response.ok)
        #expect(response.error == ControlActionsUnsupported.message("zmx.new"))
        #expect(actions.calls.isEmpty)
    }
}
