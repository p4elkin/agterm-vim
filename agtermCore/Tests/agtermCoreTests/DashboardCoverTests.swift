import Foundation
import Testing
@testable import agtermCore

@MainActor
struct DashboardCoverTests {
    let store = makeStore()
    let session: Session

    init() throws {
        let workspace = store.addWorkspace(name: "work")
        session = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp"))
        store.toggleSplit(session.id)
    }

    @Test(arguments: OverlayPane.allCases)
    func aPaneRebasedOverlayCoversOnlyItsPane(pane: OverlayPane) {
        #expect(store.openRebasedOverlay(session.id, overlay: RebasedOverlay(project: "/tmp/repo"),
                                        sizePercent: nil, pane: pane) == nil)
        #expect(session.dashboardCover(for: pane) == .rebased(project: "/tmp/repo"))
        #expect(session.dashboardCover(for: pane == .left ? .right : .left) == nil)
    }

    @Test(arguments: ["session", "left", "right"])
    func hidingAnIDELeavesNoDashboardCover(slot: String) {
        let overlay = RebasedOverlay(project: "/tmp/repo")
        let pane = OverlayPane(rawValue: slot)
        #expect(store.openRebasedOverlay(session.id, overlay: overlay, sizePercent: nil, pane: pane) == nil)
        #expect(store.setRebasedHidden(session.id, id: overlay.id, true) == nil)
        #expect(session.dashboardCover(for: .left) == nil)
        #expect(session.dashboardCover(for: .right) == nil)
        #expect(store.setRebasedHidden(session.id, id: overlay.id, false) == nil)
        #expect(session.dashboardCover(for: pane ?? .left) == .rebased(project: "/tmp/repo"))
    }
}
