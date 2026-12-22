import Foundation
import Testing

@testable import agtermCore

@MainActor
struct AppStoreOverlayVisibilityTests {
    private final class Events {
        var kinds: [ControlEventKind] = []
        var treeChanges: Int { kinds.filter { $0 == .treeChanged }.count }
    }

    private struct Fixture {
        let store: AppStore
        let session: Session
        let events: Events
    }

    private func makeFixture() throws -> Fixture {
        let events = Events()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agterm-tests-\(UUID().uuidString)")
        let store = AppStore(persistence: PersistenceStore(directory: dir),
                             controlEventSink: { events.kinds.append($0.kind) }, paneFinalizer: nil)
        let workspace = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp"))
        session.isSplit = true
        session.hasSplit = true
        session.splitSurface = SpySurface()
        return Fixture(store: store, session: session, events: events)
    }

    private func openCover(_ fixture: Fixture, page: Bool) {
        if page {
            let overlay = HtmlOverlay(source: .file(path: "/tmp/cover.html", grantRoot: nil))
            #expect(fixture.store.openHtmlOverlay(fixture.session.id, pane: nil, overlay: overlay, sizePercent: nil) == nil)
        } else {
            #expect(fixture.store.openOverlay(fixture.session.id, command: "revdiff"))
        }
    }

    private func openOnPane(_ fixture: Fixture, _ pane: OverlayPane, page: Bool) {
        if page {
            let overlay = HtmlOverlay(source: .file(path: "/tmp/\(pane.rawValue).html", grantRoot: nil))
            #expect(fixture.store.openHtmlOverlay(fixture.session.id, pane: pane, overlay: overlay, sizePercent: nil) == nil)
        } else {
            #expect(fixture.store.openPaneOverlay(fixture.session.id, pane: pane, command: "htop") == nil)
        }
    }

    @Test(arguments: [false, true], [false, true])
    func aPaneOpenerDrawsAboveTheSessionCoverUntilItCloses(coverIsPage: Bool, openerIsPage: Bool) throws {
        let fixture = try makeFixture()
        let session = fixture.session
        openCover(fixture, page: coverIsPage)

        openOnPane(fixture, .left, page: openerIsPage)
        #expect(session.hiddenOverlayNames == ["session"])
        #expect(session.coverOverlayActive)
        #expect(!session.overlayHidden, "the user's own hidden bit is untouched")
        #expect(session.visibleCover == .focusedPane)

        #expect(fixture.store.closePaneOverlay(session.id, pane: .left))
        #expect(session.hiddenOverlayNames.isEmpty)
        #expect(session.visibleCover == .session)
    }

    @Test func revealingTheSessionOverlayShowsOnlyThatSlot() throws {
        let fixture = try makeFixture()
        let session = fixture.session
        openCover(fixture, page: false)
        openOnPane(fixture, .left, page: true)
        #expect(fixture.store.setOverlaysHidden(session.id, pane: nil, hidden: true) == nil)
        let before = fixture.events.treeChanges

        #expect(fixture.store.revealSessionOverlay(session.id))

        #expect(session.coverOverlayVisible)
        #expect(session.hiddenOverlayNames == ["left"])
        #expect(fixture.events.treeChanges == before + 1)
    }

    // regression: hiding or closing the unfocused pane's overlay refocused the active pane and stole Find's keys.
    @Test func theOtherPanesOverlayNeverChangesTheVisibleCover() throws {
        let fixture = try makeFixture()
        let session = fixture.session
        let id = session.id
        session.splitFocused = false
        #expect(fixture.store.openPaneOverlay(id, pane: .right, command: "htop") == nil)
        #expect(session.visibleCover == nil)

        fixture.store.setOverlaysHidden(id, pane: .right, hidden: true)
        #expect(session.visibleCover == nil)
        fixture.store.setOverlaysHidden(id, pane: .right, hidden: false)
        #expect(session.visibleCover == nil)
        #expect(fixture.store.closePaneOverlay(id, pane: .right))
        #expect(session.visibleCover == nil)

        #expect(fixture.store.openPaneOverlay(id, pane: .left, command: "htop") == nil)
        #expect(session.visibleCover == .focusedPane)
        fixture.store.setOverlaysHidden(id, pane: .left, hidden: true)
        #expect(session.visibleCover == nil)
    }

    @Test func bareHideShowAndToggleParkAndUnparkASessionWideIDE() throws {
        let fixture = try makeFixture()
        let store = fixture.store, session = fixture.session
        let overlay = RebasedOverlay(project: "/tmp/repo")
        var heard: [Bool] = []
        RebasedOverlayReleases.shared.onHiddenChange = { _, _, hidden in heard.append(hidden) }
        defer { RebasedOverlayReleases.shared.onHiddenChange = nil }
        #expect(store.openRebasedOverlay(session.id, overlay: overlay, sizePercent: nil) == nil)
        #expect(store.setOverlaysHidden(session.id, pane: nil, hidden: true) == nil)
        #expect(session.parkedRebased != nil && !session.overlayActive)
        #expect(session.hiddenOverlayNames == ["session"] && !session.anyOverlayShown(nil))
        #expect(store.setOverlaysHidden(session.id, pane: nil, hidden: false) == nil)
        #expect(session.rebasedOverlayVisible && session.hiddenOverlayNames.isEmpty)
        #expect(store.toggleOverlaysHidden(session.id, pane: nil) == nil)
        #expect(session.parkedRebased != nil)
        #expect(store.applyOverlayVisibility(session.id, pane: nil, mode: .toggle) == nil)
        #expect(session.rebasedOverlayVisible)
        #expect(heard == [true, false, true, false])
    }

    @Test func aBareHideWhileParkedLeavesTheBitClearAndAPickerOpens() throws {
        let fixture = try makeFixture()
        let store = fixture.store, session = fixture.session
        let overlay = RebasedOverlay(project: "/tmp/repo")
        #expect(store.openRebasedOverlay(session.id, overlay: overlay, sizePercent: nil) == nil)
        #expect(store.setRebasedHidden(session.id, id: overlay.id, true) == nil)
        #expect(store.setOverlaysHidden(session.id, pane: nil, hidden: true) == nil)
        #expect(!session.overlayHidden && session.hiddenOverlayNames == ["session"])
        #expect(store.openOverlay(session.id, command: "picker"))
        #expect(session.programOverlayVisible && session.hiddenOverlayNames.isEmpty)
        #expect(session.anyOverlayShown(nil))
    }

    @Test func withAPickerInTheSlotABareShowActsOnThePickerOnly() throws {
        let fixture = try makeFixture()
        let store = fixture.store, session = fixture.session
        let overlay = RebasedOverlay(project: "/tmp/repo")
        #expect(store.openRebasedOverlay(session.id, overlay: overlay, sizePercent: nil) == nil)
        #expect(store.setRebasedHidden(session.id, id: overlay.id, true) == nil)
        #expect(store.openOverlay(session.id, command: "picker"))
        #expect(store.setOverlaysHidden(session.id, pane: nil, hidden: true) == nil)
        #expect(session.overlayHidden && session.hiddenOverlayNames == ["session"])
        #expect(store.setOverlaysHidden(session.id, pane: nil, hidden: false) == nil)
        #expect(session.programOverlayVisible && session.overlayCommand == "picker")
        #expect(session.parkedRebased?.overlay.id == overlay.id)
        #expect(store.setOverlaysHidden(session.id, pane: nil, hidden: false) == nil)
        #expect(session.parkedRebased != nil)
    }

    @Test func aBareShowAppliesEverySlotBeforeRefusingTheUnpark() throws {
        let fixture = try makeFixture()
        let store = fixture.store, session = fixture.session
        let overlay = RebasedOverlay(project: "/tmp/repo")
        #expect(store.openRebasedOverlay(session.id, overlay: overlay, sizePercent: nil) == nil)
        #expect(store.setRebasedHidden(session.id, id: overlay.id, true) == nil)
        #expect(store.openPaneOverlay(session.id, pane: .left, command: "reader") == nil)
        #expect(store.setOverlaysHidden(session.id, pane: .left, hidden: true) == nil)
        session.remoteOverlays.reserve(RemoteOverlaySlot(job: "job", pane: nil, owner: 1, sizePercent: nil))
        let failure = store.setOverlaysHidden(session.id, pane: nil, hidden: false)
        #expect(failure == .rebased(.alreadyOpen))
        #expect(failure?.message == "overlay already open")
        #expect(session.paneOverlayVisible(.left))
        #expect(session.parkedRebased != nil && session.hiddenOverlayNames == ["session"])
    }
}
