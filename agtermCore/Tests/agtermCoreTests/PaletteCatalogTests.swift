import Testing

@testable import agtermCore

struct PaletteCatalogTests {
    @Test func titlesMatchThePaletteSourceOrder() {
        #expect(PaletteCommand.allCases.map(\.title) == [
            "New Session",
            "New Top-Level Session",
            "New Workspace",
            "Open Directory…",
            "Rename Session",
            "Duplicate Session",
            "New Companion",
            "Duplicate as Companion",
            "Convert to Companion",
            "Rename Workspace",
            "Close Session",
            "Reopen Last Closed Item",
            "Reopen Closed Item",
            "Clear Status",
            "Previous Session",
            "Next Session",
            "Previous Attention Session",
            "Next Attention Session",
            "Previous Workspace",
            "Next Workspace",
            "Previous Window",
            "Next Window",
            "First Session",
            "Last Session",
            "Back",
            "Forward",
            "Show Attention",
            "Toggle Vertical Split",
            "Toggle Horizontal Split",
            "Close Split",
            "Swap Panes",
            "Toggle Scratch",
            "Toggle Overlays",
            "Reload Page",
            "Toggle Terminal Zoom",
            "Toggle Sidebar",
            "Flag Session",
            "Focus Workspace",
            "Find…",
            "Quick Terminal",
            "Dashboard",
            "Toggle Full Screen",
            "Increase Font Size",
            "Decrease Font Size",
            "Actual Font Size",
            "Select Theme…",
            "Attach Remote…",
            "Attach Remote Attention…",
            "Open Remote Window…",
            "Detached Sessions…",
            "New Remote Session…",
            "Edit Keymap",
            "Reload Keymap",
            "Edit Hooks",
            "Reload Hooks",
            "Edit ghostty.conf",
            "Reload Config",
            "Edit Remotes",
            "Delete Workspace",
            "Show Flagged Sessions",
            "Clear Flagged",
            "Edit Flagged Sessions…",
            "Clear Focus",
            "Edit Focused Workspaces…",
            "Add Workspace to Focus",
            "Toggle Workspace Filter",
            "Expand Workspaces",
            "Collapse Workspaces",
            "Collapse Workspace",
            "Focus Left Pane",
            "Focus Right Pane",
            "Toggle Rebased",
            "Snooze for 1 Hour",
            "Snooze for 4 Hours",
            "Snooze for 8 Hours",
            "Snooze for 1 Day",
            "Snooze for 2 Days",
            "Snooze for 1 Week",
            "Go to Snoozed…",
        ])
    }

    @Test func catalogHasTheExpectedStaticCommandCount() {
        #expect(PaletteCommand.allCases.count == 79)
    }

    @Test func idsRoundTripThroughRawValue() {
        #expect(PaletteCommand.toggleRebased.builtinAction == .rebasedToggle)
        for command in PaletteCommand.allCases {
            #expect(PaletteCommand(rawValue: command.rawValue) == command)
        }
    }

    private static let needSession: Set<PaletteCommand> = [
        .renameSession, .duplicateSession, .newCompanion, .duplicateCompanion, .convertCompanion, .clearStatus, .toggleFlag, .toggleSplit,
        .toggleHorizontalSplit, .swapPanes, .toggleScratch, .toggleRebased, .toggleOverlay, .find,
        .previousSession, .nextSession, .previousAttentionSession, .nextAttentionSession,
        .firstSession, .lastSession,
        .editKeymap, .editHooks, .editGhosttyConfig, .editRemotes,
    ]

    @Test func dashboardNeedsContentToOpenButAlwaysClosesAnOpenGrid() {
        #expect(!PaletteCommand.dashboard.isEnabled(in: PaletteContext(hasDashboardContent: false)))
        #expect(PaletteCommand.dashboard.isEnabled(in: PaletteContext(hasDashboardContent: true)))
        #expect(PaletteCommand.dashboard.isEnabled(in: PaletteContext(dashboardOpen: true, hasDashboardContent: false)))
    }
}
