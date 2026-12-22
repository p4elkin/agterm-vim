import Foundation
import XCTest
import agtermCore

@MainActor
final class ZmxLiveUITests: ControlAPITestCase {
    override var seededSettings: [String: Any]? { ["restoreMode": "live"] }
    override var enablesZmxForUITest: Bool { true }

    override func tearDown() async throws {
        var cleanupError: Error?
        do { try reapTestDaemons() } catch { cleanupError = error }
        app?.terminate()
        try await super.tearDown()
        if let cleanupError { throw cleanupError }
    }

    func testBundledZmxBacksPrimaryAndSplitAndRunsLongCreationCommandOnce() throws {
        let sessionID = try activeSessionID()
        XCTAssertTrue(poll(until: self.isBacked(sessionID, expectedPanes: ["left"]), timeout: 20),
                      "the primary pane should report real zmx backing")

        let response = try sendCommand(
            #"{"cmd":"session.split","target":"\#(sessionID)","args":{"mode":"on"}}"#)
        XCTAssertEqual(response["ok"] as? Bool, true)
        XCTAssertTrue(poll(until: self.isBacked(sessionID, expectedPanes: ["left", "right"]), timeout: 20),
                      "both panes and the session aggregate should report zmx backing")

        let marker = stateDir.appendingPathComponent("creation-command.txt")
        let padding = String(repeating: "x", count: 2_048)
        let command = "payload='\(padding)'; printf x >> '\(marker.path)'"
        XCTAssertGreaterThan(command.utf8.count, 1_024)
        let request = try JSONSerialization.data(withJSONObject: [
            "cmd": "session.new",
            "args": ["command": command],
        ])
        let created = try sendCommand(String(decoding: request, as: UTF8.self))
        XCTAssertEqual(created["ok"] as? Bool, true)
        XCTAssertTrue(poll(until: (try? String(contentsOf: marker, encoding: .utf8)) == "x", timeout: 20),
                      "the create-only payload should bypass the pty input cap")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "x",
                       "the create-only payload must run exactly once")
    }

    func testAWorkspaceWithASplitMovesToAnotherWindowAndKeepsItsDaemons() throws {
        let sessionID = try activeSessionID()
        let windowList = try sendControlCommand("window.list")["result"] as? [String: Any]
        let source = try XCTUnwrap((windowList?["windows"] as? [[String: Any]])?.first?["id"] as? String)
        let moved = try XCTUnwrap(workspaces(window: source).first?["id"] as? String)
        XCTAssertEqual(try sendControlCommand("workspace.new", args: ["name": "stays", "window": source])["ok"] as? Bool, true)
        XCTAssertEqual(try sendControlCommand("session.split", target: sessionID, args: ["mode": "on"])["ok"] as? Bool, true)
        XCTAssertTrue(poll(until: self.isBacked(sessionID, expectedPanes: ["left", "right"]), timeout: 20))
        let panes = try ["left", "right"].map { try XCTUnwrap(paneID(sessionID, kind: $0)) }
        let daemons = try panes.map { try ZmxSupport.daemonName(for: XCTUnwrap(UUID(uuidString: $0))) }
        let created = try sendControlCommand("window.new", args: ["name": "dest"])
        let destination = try XCTUnwrap((created["result"] as? [String: Any])?["id"] as? String)
        XCTAssertTrue(poll(until: self.paneDaemons(of: sessionID).map(\.clients) == [1, 1], timeout: 20))
        let before = paneDaemons(of: sessionID)
        XCTAssertEqual(before.map(\.daemon), daemons)
        let destinationTree = sessionIDs(window: destination)
        let destinationDefault = try XCTUnwrap(workspaces(window: destination).first?["id"] as? String)

        let response = try sendControlCommand("workspace.move", target: moved, args: ["window": source, "toWindow": destination])
        XCTAssertEqual(response["ok"] as? Bool, true, "\(response)")
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        XCTAssertEqual((result["id"] as? String)?.uppercased(), destination.uppercased())
        XCTAssertEqual(result["affected"] as? Int, 1)
        XCTAssertEqual(sessionIDs(window: destination), destinationTree + [sessionID.uppercased()])
        XCTAssertFalse(sessionIDs(window: source).contains(sessionID.uppercased()))
        let settled = poll(until: self.paneDaemons(of: sessionID).map { "\($0.clients ?? 0) \($0.windowID?.uppercased() ?? "")" }
            == Array(repeating: "1 \(destination.uppercased())", count: 2), timeout: 20)
        let after = paneDaemons(of: sessionID)
        XCTAssertTrue(settled, "each daemon should get one client back in the destination window: \(after)")
        XCTAssertEqual(after.map(\.daemon), daemons)
        XCTAssertEqual(after.map(\.leaderPID), before.map(\.leaderPID), "the same daemons, not new ones")
        XCTAssertTrue(before.allSatisfy { $0.leaderPID != nil })
        XCTAssertEqual(try ["left", "right"].map { try XCTUnwrap(paneID(sessionID, kind: $0, window: destination)) }, panes)

        // back again as `dest`'s last workspace: the move deletes the emptied window and keeps both daemons
        let deleted = try sendControlCommand("workspace.delete", target: destinationDefault, args: ["window": destination])
        XCTAssertEqual(deleted["ok"] as? Bool, true, "\(deleted)")
        let back = try sendControlCommand("workspace.move", target: moved, args: ["window": destination, "toWindow": source])
        XCTAssertEqual(back["ok"] as? Bool, true, "\(back)")
        let listed = try sendControlCommand("window.list")["result"] as? [String: Any]
        let ids = ((listed?["windows"] as? [[String: Any]]) ?? []).compactMap { ($0["id"] as? String)?.uppercased() }
        XCTAssertFalse(ids.contains(destination.uppercased()), "the emptied window is deleted: \(ids)")
        let returned = poll(until: self.paneDaemons(of: sessionID).map { "\($0.clients ?? 0) \($0.windowID?.uppercased() ?? "")" }
            == Array(repeating: "1 \(source.uppercased())", count: 2), timeout: 20)
        let home = paneDaemons(of: sessionID)
        XCTAssertTrue(returned, "each daemon should get one client back in the source window: \(home)")
        XCTAssertEqual(home.map(\.leaderPID), before.map(\.leaderPID), "still the same daemons")
        XCTAssertTrue(sessionIDs(window: source).contains(sessionID.uppercased()))
    }

    private struct PaneDaemon: CustomStringConvertible {
        let pane: String
        let daemon: String
        let leaderPID: Int?
        let clients: Int?
        let windowID: String?

        var description: String { "\(pane) \(daemon) pid=\(leaderPID ?? -1) clients=\(clients ?? -1) window=\(windowID ?? "-")" }
    }

    /// The session's running daemons from `zmx.list`, left before right.
    private func paneDaemons(of sessionID: String) -> [PaneDaemon] {
        guard let response = try? sendCommand(#"{"cmd":"zmx.list"}"#),
              let zmx = (response["result"] as? [String: Any])?["zmx"] as? [String: Any],
              let entries = zmx["entries"] as? [[String: Any]] else { return [] }
        return entries.compactMap { entry -> PaneDaemon? in
            guard (entry["sessionID"] as? String)?.caseInsensitiveCompare(sessionID) == .orderedSame,
                  entry["observation"] as? String == "running",
                  let pane = entry["pane"] as? String, let daemon = entry["daemon"] as? String else { return nil }
            return PaneDaemon(pane: pane, daemon: daemon, leaderPID: entry["leaderPID"] as? Int,
                              clients: entry["clients"] as? Int, windowID: entry["windowID"] as? String)
        }.sorted { $0.pane < $1.pane }
    }

    private func workspaces(window: String) -> [[String: Any]] {
        guard let response = try? sendControlCommand("tree", args: ["window": window]),
              let tree = (response["result"] as? [String: Any])?["tree"] as? [String: Any] else { return [] }
        return tree["workspaces"] as? [[String: Any]] ?? []
    }

    private func sessionIDs(window: String) -> [String] {
        workspaces(window: window).flatMap { $0["sessions"] as? [[String: Any]] ?? [] }
            .compactMap { ($0["id"] as? String)?.uppercased() }
    }

    private func restart(_ sessionID: String, paneID: String, command: String) throws -> (oldPid: Int, newPid: Int) {
        let request = try JSONSerialization.data(withJSONObject: [
            "cmd": "session.restart", "target": sessionID, "args": ["command": command, "paneID": paneID],
        ])
        let response = try sendCommand(String(decoding: request, as: UTF8.self))
        XCTAssertEqual(response["ok"] as? Bool, true, "\(response)")
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        let receipt = try XCTUnwrap(result["restart"] as? [String: Any])
        XCTAssertEqual(receipt["paneID"] as? String, paneID)
        return (try XCTUnwrap(receipt["oldPid"] as? Int), try XCTUnwrap(receipt["newPid"] as? Int))
    }

    private func paneID(_ sessionID: String, kind: String, window: String? = nil) -> String? {
        guard let response = try? sendControlCommand("tree", args: window.map { ["window": $0] }),
              let tree = (response["result"] as? [String: Any])?["tree"] as? [String: Any],
              let workspaces = tree["workspaces"] as? [[String: Any]],
              let session = workspaces.flatMap({ $0["sessions"] as? [[String: Any]] ?? [] })
                  .first(where: { ($0["id"] as? String)?.caseInsensitiveCompare(sessionID) == .orderedSame }),
              let surfaces = session["surfaces"] as? [[String: Any]] else { return nil }
        return surfaces.first { $0["kind"] as? String == kind }?["paneID"] as? String
    }

    private func isBacked(_ sessionID: String, expectedPanes: Set<String>) -> Bool {
        guard let response = try? sendCommand(#"{"cmd":"tree"}"#),
              let tree = (response["result"] as? [String: Any])?["tree"] as? [String: Any],
              let workspaces = tree["workspaces"] as? [[String: Any]],
              let session = workspaces.flatMap({ $0["sessions"] as? [[String: Any]] ?? [] })
                  .first(where: { ($0["id"] as? String)?.caseInsensitiveCompare(sessionID) == .orderedSame }),
              session["backedByZmx"] as? Bool == true,
              let surfaces = session["surfaces"] as? [[String: Any]] else { return false }
        let backed = Set(surfaces.compactMap { surface -> String? in
            guard surface["backedByZmx"] as? Bool == true else { return nil }
            return surface["kind"] as? String
        })
        return expectedPanes.isSubset(of: backed)
    }
}
