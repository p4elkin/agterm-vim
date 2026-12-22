import Foundation
import Testing

@testable import agtermCore

@MainActor
struct TerminalZoomTests {
    @Test(arguments: OverlayPane.allCases)
    func hidingAPaneIDEOffersTheUnderlyingTerminalForZoom(pane: OverlayPane) throws {
        let store = makeStore()
        let workspace = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp"))
        store.toggleSplit(session.id)
        session.splitFocused = pane == .right
        let overlay = RebasedOverlay(project: "/tmp/repo")
        #expect(store.openRebasedOverlay(session.id, overlay: overlay, sizePercent: nil, pane: pane) == nil)
        #expect(store.setRebasedHidden(session.id, id: overlay.id, true) == nil)
        #expect(pane.paneZoomSurface.isAvailable(in: session))
        #expect(pane.paneZoomSurface.isActive(in: session))
        #expect(pane.paneZoomSurface.isVisible(in: session))
        #expect(!pane.zoomSurface.isAvailable(in: session))
        #expect(!pane.zoomSurface.isActive(in: session))
        #expect(!pane.zoomSurface.isVisible(in: session))
        #expect(TerminalZoomController.resolveTarget(store: store) == .session(session.id, pane.paneZoomSurface))
        #expect(store.setRebasedHidden(session.id, id: overlay.id, false) == nil)
        #expect(TerminalZoomController.resolveTarget(store: store) == nil)
    }

    @Test(arguments: OverlayPane.allCases)
    func rebasedPaneHasNoTerminalZoomTarget(pane: OverlayPane) throws {
        let store = makeStore()
        let workspace = store.addWorkspace(name: "work")
        let session = try #require(store.addSession(toWorkspace: workspace.id, cwd: "/tmp"))
        store.toggleSplit(session.id)
        session.splitFocused = pane == .right
        #expect(store.openRebasedOverlay(session.id, overlay: RebasedOverlay(project: "/tmp/repo"),
                                        sizePercent: nil, pane: pane) == nil)
        #expect(!pane.zoomSurface.isAvailable(in: session))
        #expect(!pane.zoomSurface.isActive(in: session))
        #expect(!pane.zoomSurface.isVisible(in: session))
        #expect(!pane.paneZoomSurface.isVisible(in: session))
        #expect(TerminalZoomController.resolveTarget(store: store) == nil)
        #expect(!TerminalZoomController.isTargetValid(.session(session.id, pane.zoomSurface), in: store))
        session.splitFocused.toggle()
        #expect(TerminalZoomController.resolveTarget(store: store) == .session(session.id, session.focusedPane.paneZoomSurface))
    }

    @Test func splitTargetStaysValidWhenHiddenAndClearsWhenPromotedOrClosed() {
        let store = makeStore()
        let ws = store.addWorkspace(name: "work")
        let session = store.addSession(toWorkspace: ws.id, cwd: "/a")!

        store.toggleSplit(session.id)
        #expect(TerminalZoomController.isTargetValid(.session(session.id, .split), in: store))

        store.toggleSplit(session.id)
        #expect(session.isSplit == false)
        #expect(session.hasSplit == true)
        #expect(TerminalZoomController.isTargetValid(.session(session.id, .split), in: store))
        session.splitFocused = true
        session.splitSurface = SpySurface()
        #expect(TerminalZoomController.isTargetValid(.session(session.id, .primary), in: store))

        // the primary exiting PROMOTES the survivor into the main slot, leaving no right pane to zoom.
        session.surface = SpySurface()
        session.splitSurface = SpySurface()
        store.closePrimaryPane(session.id)
        #expect(session.hasSplit == false)
        #expect(session.splitSurface == nil)
        #expect(!TerminalZoomController.isTargetValid(.session(session.id, .split), in: store))

        store.toggleSplit(session.id)
        #expect(TerminalZoomController.isTargetValid(.session(session.id, .split), in: store))
        store.closeSplit(session.id)
        #expect(!TerminalZoomController.isTargetValid(.session(session.id, .split), in: store))
    }

    @Test func exactlyOneSurfaceIsActiveAndItIsTheOneTheDeckShowsAcrossEverySessionShape() {
        let store = makeStore()
        let ws = store.addWorkspace(name: "work")
        let session = store.addSession(toWorkspace: ws.id, cwd: "/a")!
        let names = ["isSplit", "hasSplit", "focusRight", "splitSurface", "scratch", "sessionOverlay",
                     "leftOverlay", "rightOverlay", "hud"]

        for combination in 0..<(1 << names.count) {
            let on: (Int) -> Bool = { combination & (1 << $0) != 0 }
            session.isSplit = on(0)
            session.hasSplit = on(1)
            session.splitFocused = on(2)
            session.splitSurface = on(3) ? SpySurface() : nil
            session.scratchActive = on(4)
            session.overlayActive = on(5)
            session.leftOverlay = on(6) ? PaneOverlay(command: "top") : nil
            session.rightOverlay = on(7) ? PaneOverlay(command: "top") : nil
            session.hudSpec = on(8) ? HudSpec(message: "gathering options") : nil

            // derived from the deck's OWN predicates (`focusedPane`, the pane slots), never from `isActive`,
            // so a wrong-but-unique active case cannot pass by cardinality alone.
            let focused = session.focusedPane
            let expected: TerminalZoomSurface
            if session.programOverlayActive {
                expected = .overlay
            } else if session.scratchActive {
                expected = .scratch
            } else {
                expected = session.paneOverlay(focused) != nil ? focused.zoomSurface : focused.paneZoomSurface
            }

            let active = TerminalZoomSurface.allCases.filter { $0.isActive(in: session) }
            let shape = names.indices.filter { on($0) }.map { names[$0] }.joined(separator: "+")
            #expect(active == [expected], "[\(shape.isEmpty ? "bare" : shape)] resolved to \(active)")
            #expect(TerminalZoomController.resolveTarget(store: store)
                == .session(session.id, expected), "[\(shape.isEmpty ? "bare" : shape)] wrong zoom target")
            // a pane overlay is only ever the active target while its own pane is the one on screen.
            if expected == .overlayLeft || expected == .overlayRight {
                #expect(session.focusedOverlayPane == focused && session.rendersPane(focused),
                        "[\(shape)] pane overlay active over a pane the deck does not lay out")
            }
        }
    }
}
