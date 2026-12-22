import Foundation
import Testing

@testable import agtermCore

struct BuiltinActionTests {
    @Test func rawNamesAreTheKittyStyleNames() {
        #expect(BuiltinAction.newWindow.rawValue == "new_window")
        #expect(BuiltinAction.toggleSplit.rawValue == "toggle_split")
        #expect(BuiltinAction.toggleHorizontalSplit.rawValue == "toggle_horizontal_split")
        #expect(BuiltinAction.toggleTerminalZoom.rawValue == "toggle_terminal_zoom")
        #expect(BuiltinAction.toggleOverlay.rawValue == "toggle_overlay")
        #expect(BuiltinAction.toggleSearch.rawValue == "toggle_search")
        #expect(BuiltinAction.commandPalette.rawValue == "command_palette")
        #expect(BuiltinAction.customCommandPalette.rawValue == "custom_command_palette")
        #expect(BuiltinAction.nextAttentionSession.rawValue == "next_attention_session")
        #expect(BuiltinAction.toggleSidebar.rawValue == "toggle_sidebar")
        #expect(BuiltinAction.selectTheme.rawValue == "select_theme")
        #expect(BuiltinAction.toggleFlaggedView.rawValue == "toggle_flagged_view")
        #expect(BuiltinAction.toggleWorkspaceFilter.rawValue == "toggle_workspace_filter")
        #expect(BuiltinAction.toggleFlag.rawValue == "toggle_flag")
        #expect(BuiltinAction.focusWorkspace.rawValue == "focus_workspace")
        #expect(BuiltinAction.showAttention.rawValue == "show_attention")
        #expect(BuiltinAction.reopenRecent.rawValue == "reopen_recent")
        #expect(BuiltinAction.undoClose.rawValue == "undo_close")
        #expect(BuiltinAction.toggleFullscreen.rawValue == "toggle_fullscreen")
        #expect(BuiltinAction.dashboard.rawValue == "dashboard")
        #expect(BuiltinAction.duplicateSession.rawValue == "duplicate_session")
        #expect(BuiltinAction.newCompanion.rawValue == "new_companion")
        #expect(BuiltinAction.newCompanion.defaultChord == nil)
        #expect(BuiltinAction.duplicateCompanion.rawValue == "duplicate_companion")
        #expect(BuiltinAction.convertCompanion.rawValue == "convert_companion")
        #expect(BuiltinAction.convertCompanion.defaultChord == nil)
        #expect(BuiltinAction.previousWorkspace.rawValue == "previous_workspace")
        #expect(BuiltinAction.nextWorkspace.rawValue == "next_workspace")
        #expect(BuiltinAction.toggleWorkspaceCollapse.rawValue == "toggle_workspace_collapse")
        #expect(BuiltinAction.normalMode.rawValue == "normal_mode")
        #expect(BuiltinAction.overlayRedirectToggle.rawValue == "overlay_redirect_toggle")
        #expect(BuiltinAction.newSessionInWorkspace.rawValue == "new_session_in_workspace")
        #expect(BuiltinAction.rebasedToggle.rawValue == "rebased_toggle")
        #expect(BuiltinAction.previousWindow.rawValue == "previous_window")
        #expect(BuiltinAction.nextWindow.rawValue == "next_window")
        #expect(BuiltinAction.attachRemote.rawValue == "attach_remote")
        #expect(BuiltinAction.newRemoteSession.rawValue == "new_remote_session")
        #expect(BuiltinAction.attachRemoteAttention.rawValue == "attach_remote_attention")
        #expect(BuiltinAction.editFlaggedSessions.rawValue == "edit_flagged_sessions")
        #expect(BuiltinAction.editFocusedWorkspaces.rawValue == "edit_focused_workspaces")
        #expect(BuiltinAction.newRootSession.rawValue == "new_root_session")
        #expect(BuiltinAction.allCases.count == 74)
    }

    @Test func shippedDefaultsAreAllDistinct() {
        // resolveBuiltinOverrides' termination argument depends on this: every collision must involve at
        // least one user override, so no two shipped defaults may claim the same chord.
        let defaults = BuiltinAction.allCases.compactMap(\.defaultChord)
        #expect(Set(defaults).count == defaults.count)
    }

    @Test func defaultChordMatchesShippedTable() {
        let expected: [BuiltinAction: Chord?] = [
            .newWindow: Chord(mods: [.command, .option], key: "n"),
            .renameWindow: nil,
            .deleteWindow: nil,
            .newWorkspace: Chord(mods: [.command, .shift], key: "n"),
            .renameWorkspace: nil,
            .deleteWorkspace: nil,
            .newSession: Chord(mods: [.command], key: "n"),
            .openDirectory: Chord(mods: [.command], key: "o"),
            .renameSession: nil,
            .duplicateSession: nil,
            .newCompanion: nil,
            .duplicateCompanion: nil,
            .convertCompanion: nil,
            .closeSession: Chord(mods: [.command], key: "w"),
            .reopenRecent: Chord(mods: [.command, .shift], key: "t"),
            .undoClose: Chord(mods: [.command], key: "z"),
            .clearStatus: nil,
            .increaseFontSize: Chord(mods: [.command], key: "+"),
            .decreaseFontSize: Chord(mods: [.command], key: "-"),
            .resetFontSize: Chord(mods: [.command], key: "0"),
            .toggleSplit: Chord(mods: [.command], key: "d"),
            .toggleHorizontalSplit: Chord(mods: [.command, .shift], key: "d"),
            .toggleScratch: Chord(mods: [.command], key: "j"),
            .toggleOverlay: Chord(mods: [.command, .shift], key: "j"),
            .reloadPage: Chord(mods: [.command], key: "r"),
            .toggleTerminalZoom: Chord(mods: [.command, .shift], key: "return"),
            .toggleSearch: Chord(mods: [.command], key: "f"),
            .toggleSidebar: Chord(mods: [.command, .control], key: "s"),
            .toggleFullscreen: Chord(mods: [.command, .control], key: "f"),
            .selectTheme: nil,
            .toggleFlaggedView: nil,
            .toggleWorkspaceFilter: nil,
            .toggleFlag: Chord(mods: [.command, .shift], key: "f"),
            .focusWorkspace: nil,
            .previousWorkspace: nil,
            .nextWorkspace: nil,
            .toggleWorkspaceCollapse: nil,
            .previousWindow: nil,
            .nextWindow: nil,
            .focusLeftPane: Chord(mods: [.command, .option], key: "left"),
            .focusRightPane: Chord(mods: [.command, .option], key: "right"),
            .previousSession: Chord(mods: [.command, .option], key: "up"),
            .nextSession: Chord(mods: [.command, .option], key: "down"),
            .previousAttentionSession: Chord(mods: [.control, .option], key: "up"),
            .nextAttentionSession: Chord(mods: [.control, .option], key: "down"),
            .firstSession: nil,
            .lastSession: nil,
            .sessionBack: Chord(mods: [.command], key: "["),
            .sessionForward: Chord(mods: [.command], key: "]"),
            .quickTerminal: Chord(mods: [.control], key: "`"),
            .sessionPalette: Chord(mods: [.control], key: "p"),
            .commandPalette: Chord(mods: [.control, .shift], key: "p"),
            .customCommandPalette: Chord(mods: [.control, .shift], key: "o"),
            .showAttention: Chord(mods: [.control, .shift], key: "i"),
            .dashboard: Chord(mods: [.command, .shift], key: "g"),
            .normalMode: nil,
            .overlayRedirectToggle: nil,
            .rebasedToggle: nil,
            .newSessionInWorkspace: nil,
            .attachRemote: Chord(mods: [.command, .shift], key: "r"),
            .attachRemoteAttention: Chord(mods: [.command, .option, .shift], key: "r"),
            .openRemoteWindow: nil,
            .detachedSessions: nil,
            .newRemoteSession: nil,
            .newRootSession: nil,
            .editFlaggedSessions: nil,
            .editFocusedWorkspaces: nil,
            .snooze1h: nil, .snooze4h: nil, .snooze8h: nil, .snooze1d: nil, .snooze2d: nil, .snooze1w: nil,
            .goToSnoozed: nil,
        ]
        #expect(expected.count == BuiltinAction.allCases.count)
        for action in BuiltinAction.allCases {
            #expect(expected[action] == action.defaultChord, "default chord mismatch for \(action.rawValue)")
        }
    }

    @Test func keylessActionsHaveNilDefault() {
        let keyless: Set<BuiltinAction> = [
            .renameWindow, .deleteWindow, .renameWorkspace, .deleteWorkspace, .renameSession, .duplicateSession, .newCompanion,
            .duplicateCompanion,
            .convertCompanion,
            .clearStatus, .firstSession, .lastSession, .selectTheme, .toggleFlaggedView, .focusWorkspace,
            .toggleWorkspaceFilter, .previousWorkspace, .nextWorkspace, .toggleWorkspaceCollapse,
            .normalMode, .overlayRedirectToggle, .newSessionInWorkspace, .rebasedToggle,
            .previousWindow, .nextWindow, .editFlaggedSessions, .editFocusedWorkspaces, .openRemoteWindow, .detachedSessions,
            .newRemoteSession, .newRootSession,
            .snooze1h, .snooze4h, .snooze8h, .snooze1d, .snooze2d, .snooze1w, .goToSnoozed,
        ]
        for action in keyless {
            #expect(action.defaultChord == nil, "expected nil default for \(action.rawValue)")
        }
        #expect(BuiltinAction.allCases.filter { $0.defaultChord == nil } == BuiltinAction.allCases.filter { keyless.contains($0) })
    }

    @Test func normalModeHasNoDefaultChordSoItIsUnreachableUntilBound() {
        #expect(BuiltinAction.normalMode.defaultChord == nil)
    }

    @Test func newSessionInWorkspaceIsKeylessAndRoundTrips() {
        #expect(BuiltinAction.newSessionInWorkspace.defaultChord == nil)
        #expect(BuiltinAction(rawValue: "new_session_in_workspace") == .newSessionInWorkspace)
    }

    // the picker's own search field ends the mode and takes the key, so the action must not ALSO leave it —
    // the three existing palette launchers rely on the same thing.
    @Test func theWorkspacePickerLeavesNormalModeToItsSearchField() {
        #expect(!BuiltinAction.newSessionInWorkspace.leavesNormalMode)
    }

    @Test func onlyPaneCreatingActionsLeaveNormalMode() {
        let leaving = Set(BuiltinAction.allCases.filter(\.leavesNormalMode))
        #expect(leaving == [.newSession, .newWindow, .newWorkspace, .duplicateSession])
    }

    @Test func theTogglesThatAlsoShowAPaneStayInNormalMode() {
        #expect(!BuiltinAction.toggleSplit.leavesNormalMode)
        #expect(!BuiltinAction.toggleScratch.leavesNormalMode)
        #expect(!BuiltinAction.quickTerminal.leavesNormalMode)
    }
}
