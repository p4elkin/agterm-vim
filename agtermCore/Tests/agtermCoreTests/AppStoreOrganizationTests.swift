import Foundation
import Testing

@testable import agtermCore

@MainActor
struct AppStoreOrganizationTests {
    @Test func moveSessionDoesNotTearDownSurface() {
        let store = makeStore()
        let work = store.addWorkspace(name: "work")
        let personal = store.addWorkspace(name: "personal")
        let session = store.addSession(toWorkspace: work.id, cwd: "/a")!
        let surface = SpySurface()
        session.surface = surface
        store.moveSession(session.id, toWorkspace: personal.id)
        #expect(surface.teardownCount == 0)
        #expect(store.workspaces[1].sessions[0].surface === surface)
    }

    @Test func setParkedPersistsTrueAndOmitsFalse() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agterm-tests-\(UUID().uuidString)")
        let persistence = PersistenceStore(directory: dir)
        let store = AppStore(persistence: persistence)
        let ws = store.addWorkspace(name: "work")
        let a = store.addSession(toWorkspace: ws.id, cwd: "/a")!
        #expect(!a.parked)
        store.setParked(true, forSession: a.id)
        #expect(a.parked)
        #expect(persistence.load().workspaces[0].sessions[0].parked == true)
        store.setParked(false, forSession: a.id)
        #expect(!a.parked)
        #expect(persistence.load().workspaces[0].sessions[0].parked == nil) // false is omitted on write
    }

    @Test func setParkedUnknownIdIsNoOp() {
        let store = makeStore()
        let ws = store.addWorkspace(name: "work")
        let a = store.addSession(toWorkspace: ws.id, cwd: "/a")!
        store.setParked(true, forSession: UUID()) // unknown id
        #expect(!a.parked)
    }

    @Test func setParkedUnchangedValueWritesNothingAndTouchesNothingElse() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agterm-tests-\(UUID().uuidString)")
        let persistence = PersistenceStore(directory: dir)
        let store = AppStore(persistence: persistence)
        let ws = store.addWorkspace(name: "work")
        let a = store.addSession(toWorkspace: ws.id, cwd: "/a")!
        let b = store.addSession(toWorkspace: ws.id, cwd: "/b")!
        store.setFlag(true, forSession: b.id)
        store.setSidebarMode(.flagged)
        store.selectSession(b.id)
        store.setParked(true, forSession: a.id)
        let file = dir.appendingPathComponent("workspaces.json")
        try? FileManager.default.removeItem(at: file) // a no-op setter must NOT recreate the file
        store.setParked(true, forSession: a.id)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(a.parked)
        // parking is a mark: it moves no selection, changes no flag and does not leave the flagged view
        #expect(store.selectedSessionID == b.id)
        #expect(store.flaggedSessions.map(\.id) == [b.id])
        #expect(store.sidebarMode == .flagged)
        #expect(store.workspaces[0].sessions.map(\.id) == [a.id, b.id])
    }

    @Test func aBatchCarriesCompanionsOnceAndLeavesALoneCompanion() throws {
        let g = try CompanionGroup()
        let (store, _, personal, parent, first, second, after) = (g.store, g.work, g.personal, g.parent, g.first, g.second, g.after)

        let moved = store.moveSessions([first.id, parent.id, second.id], toWorkspace: personal.id)

        #expect(moved == 3)
        #expect(store.workspaces[1].sessions.map(\.id) == [parent.id, first.id, second.id])
        #expect(store.moveSessions([first.id, after.id], toWorkspace: personal.id) == 1)
        #expect(store.workspaces[0].sessions.isEmpty)
        #expect(store.workspaces[1].sessions.map(\.id) == ([parent.id, first.id, second.id, after.id] as [UUID]))
    }
}
