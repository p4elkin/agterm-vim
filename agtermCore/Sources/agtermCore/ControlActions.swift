import Foundation

/// App-facing operations a host must provide for commands routed through `ControlDispatcher`.
/// The dispatcher owns command parsing and response shape; the host keeps target resolution and
/// platform-specific side effects.
@MainActor
public protocol ControlActions {
    func controlTree(window: String?) -> ControlResponse
    func readEvents(_ options: ControlEventReadOptions) -> ControlResponse
    func createSession(_ options: ControlSessionCreateOptions) -> ControlResponse
    /// createSession with a creation tint; the default keeps tintless hosts working and refuses a tint.
    func createSession(_ options: ControlSessionCreateOptions, tint: SidebarTint?) -> ControlResponse
    func duplicateSession(_ target: String?, window: String?) -> ControlResponse
    /// Creates a companion of the target session, or a sibling when the target is itself a companion.
    func createCompanion(_ target: String?, options: CompanionOptions, window: String?) async -> ControlResponse
    /// newRemoteSession creates `request`'s session on its host and attaches it into a local window's current workspace.
    func newRemoteSession(_ request: RemoteSessionCreate) async -> ControlResponse
    /// Creates a page companion of the target session showing `options.page` full size.
    func createPageCompanion(_ target: String?, window: String?, options: ControlSessionOverlayOpenOptions) async -> ControlResponse
    /// createPageSession opens `options.page` as a top-level page session after the target's group.
    func createPageSession(_ target: String?, window: String?, options: ControlSessionOverlayOpenOptions) async -> ControlResponse
    /// Creates a companion copying the target's layout and running another copy of each pane's program.
    func duplicateAsCompanion(_ target: String?, window: String?, select: Bool) async -> ControlResponse
    /// convertToCompanion nests the target and its companions under a fresh session in its slot.
    func convertToCompanion(_ target: String?, window: String?) -> ControlResponse
    /// moveCompanion puts the target session under `parent`, a top-level one with its companions, at `index` among
    /// the parent's companions or last.
    func moveCompanion(_ target: String?, parent: String, index: Int?, window: String?) async -> ControlResponse
    /// promoteCompanion makes the target companion a top-level session at `placement`.
    func promoteCompanion(_ target: String?, placement: ControlCompanionPromotion, window: String?) async -> ControlResponse
    /// Hands out one attachment of the target page companion to another Mac.
    func attachCompanionPage(_ target: String?, window: String?) -> ControlResponse
    /// Hands out one attachment to a Mac that says whether it shows a page taking dropped files.
    func attachCompanionPage(_ target: String?, window: String?, acceptsFiles: Bool) -> ControlResponse
    /// Folds or unfolds a parent's companions in the sidebar tree.
    func setSessionExpansion(_ target: String?, window: String?, expanded: Bool) -> ControlResponse
    func selectSession(_ target: String?, window: String?) -> ControlResponse
    /// selectSession with `reveal: false` leaves the folded owners of the session folded and the sidebar unscrolled.
    func selectSession(_ target: String?, window: String?, reveal: Bool) -> ControlResponse
    func goSession(window: String?, direction: SessionNavigation) -> ControlResponse
    func closeSession(_ target: String?, window: String?) -> ControlResponse
    func closeSessions(_ targets: [String], window: String?) -> ControlResponse
    /// The `session.close --undoable` forms; their defaults refuse an undoable request.
    func closeSession(_ target: String?, window: String?, undoable: Bool) -> ControlResponse
    func closeSessions(_ targets: [String], window: String?, undoable: Bool) -> ControlResponse
    /// Resolve one local owner and compare its exact companion set before a hard close.
    /// Refuse without changes if the owner is ambiguous or the close would finalize a companion pending undo.
    func closeSessionChecked(_ target: UUID, window: UUID, expectCompanions: Set<UUID>) -> Result<CheckedSessionClose, CheckedSessionClose.Refusal>
    /// terminateSessions ends sessions where they run: a row attached from another host on its origin, any other
    /// row as `session.close` does. The default refuses, so a host never detaches what was asked to end.
    func terminateSessions(_ targets: [String], window: String?, undoable: Bool) -> ControlResponse
    /// undoClose undoes the pending close an undoable close answered as `undoID`; the default refuses.
    func undoClose(_ undoID: String) -> ControlResponse
    func renameSession(_ target: String?, window: String?, name: String) async -> ControlResponse
    func revealSession(_ target: String?, window: String?) -> ControlResponse
    func createWorkspace(window: String?, name: String?, collapsed: Bool) -> ControlResponse
    /// createWorkspace with a creation tint; the default keeps tintless hosts working and refuses a tint.
    func createWorkspace(window: String?, name: String?, collapsed: Bool, tint: SidebarTint?) -> ControlResponse
    func selectWorkspace(_ target: String?, window: String?) -> ControlResponse
    /// Step the placement store's CURRENT workspace one place through the sidebar's visible order, selecting
    /// the destination's first session when it has one — an EMPTY destination becomes current with the
    /// selection left where it was. Relative, so no target: the counterpart of `session.go` one level up.
    func goWorkspace(window: String?, direction: WorkspaceNavigation) -> ControlResponse
    func renameWorkspace(_ target: String?, window: String?, name: String) -> ControlResponse
    func deleteWorkspace(_ target: String?, window: String?) -> ControlResponse
    func moveSession(_ target: String?, window: String?, move: ControlSessionMove) -> ControlResponse
    func moveSessions(_ targets: [String], window: String?, move: ControlSessionMove) -> ControlResponse
    func moveWorkspace(_ target: String?, window: String?, direction: ReorderDirection) -> ControlResponse
    /// Move a workspace to another window. Async because a new or closed destination opens a window first.
    func transferWorkspace(_ target: String?, window: String?, toWindow: String, windowName: String?) async -> ControlResponse
    /// Move sessions to another window, into the workspace `transfer` names there by id or by name.
    func transferSessions(_ targets: [String], window: String?, transfer: ControlSessionTransfer) async -> ControlResponse
    func focusWorkspace(_ target: String?, window: String?, mode: ControlWorkspaceFocusMode) -> ControlResponse
    /// Turn a window's workspace focus filter on/off WITHOUT touching the marked set. Window-scoped, so
    /// it takes no workspace target — the host resolves the store from `window` (frontmost when nil).
    func setWorkspaceFilter(window: String?, mode: ControlToggleMode) -> ControlResponse
    func setWorkspaceExpansion(_ target: String?, window: String?, expanded: Bool) -> ControlResponse
    /// Flags or unflags every session of the target workspace as one value; `toggle` unflags only when all are.
    func setWorkspaceFlag(_ target: String?, window: String?, mode: ControlToggleMode) -> ControlResponse
    func setSessionFlag(_ target: String?, window: String?, mode: String?) -> ControlResponse
    /// Set the target's parked mark — the row is kept, whatever agent it held is not. The mode arrives
    /// PARSED, unlike `setSessionFlag`; the host resolves the session and reads `Session.parked` for `toggle`.
    func setSessionParked(_ target: String?, window: String?, mode: ControlToggleMode) -> ControlResponse
    /// Puts the target remote row to sleep or wakes it now (`session.sleep` / `session.wake`); a row already so answers ok.
    func setSessionAsleep(_ target: String?, window: String?, asleep: Bool) -> ControlResponse
    /// snoozeSession snoozes the target until `until`, replacing its time, or with `until` nil changes a snoozed
    /// target's mode to `wake`; a new snooze without `wake` takes the host's default mode.
    func snoozeSession(_ target: String?, window: String?, until: Date?, wake: SnoozeWakeMode?) -> ControlResponse
    /// unsnoozeSession clears the target's snooze, and its parent's when that hides it.
    func unsnoozeSession(_ target: String?, window: String?) -> ControlResponse
    /// moveFlaggedSession moves the flagged target just before or after the flagged `anchor` in its window's
    /// saved flagged order.
    func moveFlaggedSession(_ target: String?, window: String?, anchor: String,
                            placement: FlaggedOrderPlacement) -> ControlResponse
    /// Sets or clears the session's title-bar context; `context` is already trimmed and validated, and nil
    /// means clear.
    func setSessionContext(_ target: String?, window: String?, context: String?) -> ControlResponse
    /// setSessionInfo sets or clears the session's sidebar info line; `info` is already validated and parsed, and nil
    /// means clear.
    func setSessionInfo(_ target: String?, window: String?, info: SessionInfo?) -> ControlResponse
    /// setSessionProgress writes or clears one terminal's sidebar progress bar; the dispatcher has checked the verb,
    /// percent and slot name.
    func setSessionProgress(_ target: String?, window: String?, write: ControlProgressWrite) -> ControlResponse
    /// Sets or clears a session's sidebar tint; the dispatcher has parsed the color and parts.
    func setSessionTint(_ target: String?, window: String?, update: ControlTintUpdate) -> ControlResponse
    /// Sets or clears a workspace row's own tint.
    func setWorkspaceTint(_ target: String?, window: String?, update: ControlTintUpdate) -> ControlResponse
    func markSessionSeen(_ target: String?, window: String?) -> ControlResponse
    func setSessionStatus(_ target: String?, window: String?, update: ControlSessionStatusUpdate) async -> ControlResponse
    /// Advance the target session's turn counter, write the visible `TurnMark` into its pane's pty, and
    /// return the new number in `result.count`. A failed pty write is NOT an error — the number still names
    /// the turn and a bookmark on it just loses the jump. Fork only.
    func markSessionTurn(_ target: String?, window: String?, paneID: String?) -> ControlResponse
    /// Bookmark a turn on the target session (fork only): `turn` nil means the session's current turn, and
    /// the host rejects a session with no marked turn yet. Same session + turn updates the existing entry.
    func addSessionBookmark(_ target: String?, window: String?, turn: Int?, prompt: String) -> ControlResponse
    /// The stored bookmarks as `result.bookmarks`: the target session's, or every session's with `all`
    /// (`all` ignores the target — the hub view spans sessions).
    func listSessionBookmarks(_ target: String?, window: String?, all: Bool) -> ControlResponse
    /// Drop the bookmark for `turn` on the target session; an absent bookmark is an error, not a no-op.
    func removeSessionBookmark(_ target: String?, window: String?, turn: Int) -> ControlResponse
    /// Write a pane's PERSISTED restore-command override (consumed on the NEXT launch, never this run).
    /// The host resolves the target session and the live pane slot, then stores the tri-state value; it
    /// also owns the pane rejections that need a session (`scratch`, `right` without a split, an
    /// unresolvable `paneID` given without an explicit `pane`).
    func setSessionRestore(_ target: String?, window: String?,
                           update: ControlSessionRestoreUpdate) -> ControlResponse
    /// restartSessionPane replaces one live pane's shell with a new one running `options.command`, keeping
    /// the pane and its stable id. The default below keeps existing hosts source-compatible.
    func restartSessionPane(_ target: String?, window: String?,
                            options: ControlSessionRestartOptions) async -> ControlResponse
    /// Source-compatible axis-agnostic entry point retained for existing conformers and callers.
    func splitSession(_ target: String?, window: String?, mode: String?) -> ControlResponse
    /// Axis-aware entry point. Its default delegates to the original method so an existing conformer does
    /// not have to implement the new requirement until it needs axis support.
    func splitSession(_ target: String?, window: String?, mode: String?, axis: SplitAxis?) -> ControlResponse
    /// `split --command` entry point: the bundled command runs in the new split pane. Its default
    /// forwards to the axis form when no command is present and refuses a command, so a host that has
    /// not adopted the operation never silently opens a plain shell instead.
    func splitSession(_ target: String?, window: String?, mode: String?, axis: SplitAxis?,
                      command: ControlSplitCommand?) -> ControlResponse
    /// Tear the split pane down rather than hide it, the write side `splitSession`'s `on|off|toggle` cannot
    /// express: the surface dies and `hasSplit`/`splitRatio`/`splitFocused` go nil in `tree`.
    func closeSessionSplit(_ target: String?, window: String?) -> ControlResponse
    /// Exchange the two live pane roles. The default below keeps existing hosts source-compatible and
    /// reports that the optional operation is unsupported.
    func swapSessionPanes(_ target: String?, window: String?) async -> ControlResponse
    /// Take the lead of a pane's zmx daemon for this Mac, as a key press on the pane's cover does. The
    /// default below keeps existing hosts source-compatible.
    func takeSessionLead(_ target: String?, window: String?, pane: StatusPane?) -> ControlResponse
    /// Take the lead of the pane whose stable identity is `identity`, wherever it sits in the session now, so a
    /// caller that holds the pane across a swap or a promotion never takes the one that replaced it in its slot.
    func takeSessionLead(_ target: String?, window: String?, identity: UUID) -> ControlResponse
    func scratchSession(_ target: String?, window: String?, mode: String?, command: String?) -> ControlResponse
    /// Selection-aware entry point: `follow` selects the target when showing its scratch. Its default
    /// delegates to the original method so an existing conformer keeps its own selection behavior.
    func scratchSession(_ target: String?, window: String?, mode: String?, command: String?,
                        follow: Bool) -> ControlResponse
    func focusSessionPane(_ target: String?, window: String?, pane: String?) -> ControlResponse
    func resizeSplit(_ target: String?, window: String?, resize: ControlSplitResize) -> ControlResponse
    func setSurfaceZoom(_ target: String?, window: String?, mode: ControlToggleMode) -> ControlResponse
    /// The addressed surface's cursor column. Takes `surface.zoom`'s target vocabulary, `quick` included,
    /// because it addresses the same set of surfaces; unlike zoom it is a pure read and changes nothing.
    func readSurfaceCursor(_ target: String?, window: String?) -> ControlResponse
    /// readSurfaceCursor with a non-empty `paneID` takes a session target; the token picks the pane.
    func readSurfaceCursor(_ target: String?, window: String?, paneID: String?) -> ControlResponse
    func setDashboard(targets: [String], window: String?, close: Bool,
                      fontMode: DashboardFontMode, mru: Bool) -> ControlResponse
    func font(_ target: String?, window: String?, pane: StatusPane?, action: String) -> ControlResponse
    func reloadKeymap() -> ControlResponse
    func listKeymap() -> ControlResponse
    /// runCustomCommand starts the one custom command named `name` against the addressed session. Ok
    /// means the process started, not that it finished or succeeded.
    func runCustomCommand(name: String, target: String?, window: String?) -> ControlResponse
    /// runCustomCommand with `paneID` runs in that pane instead of the focused one.
    func runCustomCommand(name: String, target: String?, window: String?, paneID: String?) -> ControlResponse
    /// `hooks.reload` / `hooks.list`, app-global like the keymap pair.
    func reloadHooks() -> ControlResponse
    func listHooks() -> ControlResponse
    /// `recent.list` / `recent.clear`, app-global over the one Recent Closed list.
    func listRecentClosed() -> ControlResponse
    func clearRecentClosed() -> ControlResponse
    /// The `--window` forms, for a window whose host keeps its own list; the defaults refuse a window.
    func listRecentClosed(window: String?) -> ControlResponse
    func clearRecentClosed(window: String?) -> ControlResponse
    /// `recent.open` restores the entry `target` names, the newest when nil, into `window`'s store or the
    /// frontmost one. The host owns resolution and reports the window the entry actually went to.
    func openRecentClosed(_ target: String?, window: String?) -> ControlResponse
    /// `browser.clear` empties the saved browser store; the reply waits for the removal to finish.
    func clearBrowser() async -> ControlResponse
    /// `browser.links` sets where a clicked web link opens, or with nil only reads it; the reply's text is
    /// the effective mode either way.
    func linkOpenMode(_ mode: LinkOpenMode?) -> ControlResponse
    func appIdentity() -> ControlResponse
    /// `update.check` asks the app's updater to check now; a host with no updater refuses.
    func checkForUpdates() async -> ControlResponse
    /// `remote.list` answers `remotes.conf` with this Mac's entry marked, once the pending self check settles.
    func listRemotes() async -> ControlResponse
    func reloadGhosttyConfig() -> ControlResponse
    func sendNotification(_ target: String?, window: String?, title: String?, body: String) -> ControlResponse
    func setTheme(args: ControlArgs?) -> ControlResponse
    func listThemes() -> ControlResponse
    func setSidebarVisibility(_ mode: ControlToggleMode) -> ControlResponse
    func setSidebarViewMode(_ mode: ControlSidebarViewMode) -> ControlResponse
    /// Apply one `sidebar.parked` mode: `.window` drives `hideParked`, `.workspace` edits the revealed
    /// exception set, `.all` clears it and drives the flag. The host errors on an id naming no workspace —
    /// a phantom member is what broke the focus read-back.
    func setSidebarParked(window: String?, mode: ControlParkedVisibilityMode,
                          scope: ControlParkedScope) -> ControlResponse
    /// setSidebarViewMode with `window` sets that window's mode; the frontmost one's when nil.
    func setSidebarViewMode(_ mode: ControlSidebarViewMode, window: String?) -> ControlResponse
    /// setSidebarProjection stores `sessions`, session targets, as the window's projection `name` without showing it.
    func setSidebarProjection(_ name: String, sessions: [String], window: String?) -> ControlResponse
    func showSidebarProjection(_ name: String, window: String?) -> ControlResponse
    func deleteSidebarProjection(_ name: String, window: String?) -> ControlResponse
    func setFlaggedViewLayout(_ mode: ControlFlaggedLayoutMode) -> ControlResponse
    func setSidebarDensity(_ mode: ControlSidebarDensityMode) -> ControlResponse
    func setSidebarWorkspaceWeight(_ weight: SidebarWorkspaceWeight) -> ControlResponse
    func expandSidebar(window: String?) -> ControlResponse
    func collapseSidebar(window: String?) -> ControlResponse
    /// Turn normal mode on/off for the frontmost window. The host owns the entry gate (the mode cannot arm
    /// behind terminal zoom, the dashboard or a picker, each of which already owns the keyboard, nor with no
    /// key window for the key monitor to act in) and reports a blocked entry as an error rather than a
    /// silent ok.
    func setNormalMode(_ mode: ControlToggleMode) -> ControlResponse
    /// Set or clear a session's overlay-redirect pairing (`session.pairing`): MIRRORS on the LAPTOP's row
    /// (which workstation session it stands in for), VIEWER on the WORKSTATION session (which remote
    /// agterm is watching it). The host stamps `viewer`'s confirmation time on receipt — the two machines'
    /// clocks never need to agree.
    func setOverlayPairing(_ target: String?, window: String?,
                           update: ControlOverlayPairingUpdate) -> ControlResponse
    /// Turn the overlay-redirect toggle on/off/toggle. App-wide like `setNormalMode`, but PERSISTED across
    /// a restart — the host writes it through `SettingsModel` and fans it into `OverlayRedirectController`.
    func setOverlayRedirectToggle(_ mode: ControlToggleMode) -> ControlResponse
    func setSidebarWidth(_ points: Double, window: String?) -> ControlResponse
    func openSidebarPanel(_ options: ControlSidebarPanelOpenOptions, window: String?) -> ControlResponse
    func closeSidebarPanel(window: String?) -> ControlResponse
    func reloadSidebarPanel(window: String?) -> ControlResponse
    func setSidebarPanelCollapsed(_ collapsed: Bool, window: String?) -> ControlResponse
    func setQuickTerminal(mode: String?) -> ControlResponse
    func typeQuick(text: String) async -> ControlResponse
    func readQuickText(all: Bool, lines: Int?) async -> ControlResponse
    func typeSession(_ target: String?, window: String?, options: ControlSessionTypeOptions) async -> ControlResponse
    func copySessionSelection(_ target: String?, window: String?) -> ControlResponse
    func pasteSession(_ target: String?, window: String?, pane: StatusPane?) async -> ControlResponse
    /// pasteSessionText pastes `text` into the addressed pane as a paste, bracketed when its program asked for it;
    /// `paneID` resolves before `pane` as `session.type`'s does.
    func pasteSessionText(_ target: String?, window: String?, pane: StatusPane?, paneID: String?,
                          text: String) async -> ControlResponse
    /// insertText types `text` into the focused field of the page or ask `target` names in `window`, only while
    /// the user is looking at it.
    func insertText(window: String, target: InsertTarget, text: String) async -> ControlResponse
    func selectAllSession(_ target: String?, window: String?) -> ControlResponse
    func searchSession(_ target: String?, window: String?,
                       text: String?, to: String?) async -> ControlResponse
    func showRebasedView(_ target: String?, window: String?, view: RebasedView) -> ControlResponse
    func toggleRebasedOverlay(_ target: String?, window: String?) -> ControlResponse
    /// searchSessionOverlay sets, steps or closes the search on the text or markdown page in the addressed slot;
    /// a step answers `N of M` for the match it reached.
    func searchSessionOverlay(_ target: String?, window: String?, pane: OverlayPane?,
                              request: TextSearchRequest) async -> ControlResponse
    /// stepSessionOverlayChanges moves the diff page in the addressed slot to its next or previous change and answers
    /// `N of M`.
    func stepSessionOverlayChanges(_ target: String?, window: String?, pane: OverlayPane?,
                                   forward: Bool) async -> ControlResponse
    /// goSessionOverlayFiles moves the diff page in the addressed slot to a file, or a markdown page to a heading, named
    /// by its number from 1 or its path or text as the page shows it, and answers `N of M: path`.
    func goSessionOverlayFiles(_ target: String?, window: String?, pane: OverlayPane?, to: String) async -> ControlResponse
    func openSessionOverlay(_ target: String?, window: String?,
                            options: ControlSessionOverlayOpenOptions) -> ControlResponse
    func closeSessionOverlay(_ target: String?, window: String?, pane: OverlayPane?) -> ControlResponse
    func closeSessionOverlay(_ target: String?, window: String?, overlay: UUID) -> ControlResponse
    func resizeSessionOverlay(_ target: String?, window: String?, sizePercent: Int?) -> ControlResponse
    /// resizeSessionOverlay with `points` re-sizes from `sizePercent` with exactly those axes, or alone changes only them.
    func resizeSessionOverlay(_ target: String?, window: String?, sizePercent: Int?,
                              points: OverlayPointSize) -> ControlResponse
    func reloadSessionOverlay(_ target: String?, window: String?, pane: OverlayPane?, current: Bool) -> ControlResponse
    func navigateSessionOverlay(_ target: String?, window: String?, pane: OverlayPane?,
                                navigation: HtmlNavigation) -> ControlResponse
    func sessionOverlayResult(_ target: String?, window: String?, pane: OverlayPane?) -> ControlResponse
    /// Hides, shows or toggles the session's overlays, or one pane's; a hidden overlay keeps running.
    func setSessionOverlayVisibility(_ target: String?, window: String?, pane: OverlayPane?,
                                     mode: OverlayVisibilityMode) -> ControlResponse
    /// setSessionOverlayFollow sets whether the log page in the addressed slot follows its file; `result.text` names
    /// the state left.
    func setSessionOverlayFollow(_ target: String?, window: String?, pane: OverlayPane?,
                                 mode: ControlToggleMode) async -> ControlResponse
    /// setSessionOverlayWrap sets whether the text page in the addressed slot wraps long lines; `result.text` names
    /// the state left.
    func setSessionOverlayWrap(_ target: String?, window: String?, pane: OverlayPane?,
                               mode: ControlToggleMode) async -> ControlResponse
    /// setSessionOverlayExpand sets whether the JSON Lines, CSV or TSV page in the addressed slot lays its records out;
    /// `result.text` names the state left.
    func setSessionOverlayExpand(_ target: String?, window: String?, pane: OverlayPane?,
                                 mode: ControlToggleMode) async -> ControlResponse
    /// Answers the page in the addressed slot with `value` and closes it; `session.overlay.result --page` reads it.
    func submitSessionOverlay(_ target: String?, window: String?, pane: OverlayPane?, value: String) -> ControlResponse
    /// Keeps `value` as the draft of the page in the addressed slot and leaves it open: a close then ends it
    /// dismissed with the draft as its value, and an empty value drops it.
    func draftSessionOverlay(_ target: String?, window: String?, pane: OverlayPane?, value: String) -> ControlResponse
    /// Keeps `value` as the last notes snapshot the page in the addressed slot sent and leaves it open; its pending
    /// `session.overlay.result --page` carries the snapshot and the count of sends.
    func sendSessionOverlay(_ target: String?, window: String?, pane: OverlayPane?, value: String) -> ControlResponse
    /// The selector outcome of page `pageID`, readable after the page and its session are gone.
    func htmlPageResult(_ pageID: UUID) -> ControlResponse
    /// Queues `value` in the inbox of pending page `pageID` and answers its `seq`.
    func pushHtmlPage(_ pageID: UUID, value: String) -> ControlResponse
    /// The inbox of pending page `pageID` after `after`, which `session.overlay.pull --page` reads.
    func pullHtmlPage(_ pageID: UUID, after: Int) -> ControlResponse
    /// The inbox of the page in the addressed slot after `after`, the page's own bridge pull.
    func pullSessionOverlay(_ target: String?, window: String?, pane: OverlayPane?, after: Int) -> ControlResponse
    /// The overlay's own current selection, the arm `session.copy` cannot reach: that one addresses the pane
    /// UNDER the overlay, and the selection the user made is on the surface covering it. `pane` nil reads
    /// the session-wide overlay.
    func copySessionOverlaySelection(_ target: String?, window: String?, pane: OverlayPane?) -> ControlResponse
    /// The overlay's own terminal buffer, `session.text`'s counterpart for the covering surface. A TUI's
    /// buffer is its drawn screen, so this reads what is rendered, not what the program would print.
    func readSessionOverlayText(_ target: String?, window: String?,
                                options: ControlSessionOverlayTextOptions) -> ControlResponse
    /// readSessionOverlayPage returns the document the HTML overlay in the addressed slot shows: its address, title and
    /// HTML, or with `visibleText` its rendered text.
    func readSessionOverlayPage(_ target: String?, window: String?, pane: OverlayPane?,
                                visibleText: Bool) async -> ControlResponse
    /// The host measures the validated message and reserves the shared overlay slot for the native panel.
    func openHud(_ target: String?, window: String?, spec: HudSpec) -> ControlResponse
    func openHud(_ target: String?, window: String?, spec: HudSpec,
                 placement: ControlHudPlacement) -> ControlResponse
    /// Update the panel in place, preserving the background and font size chosen at open.
    func updateHud(_ target: String?, window: String?, spec: HudSpec) -> ControlResponse
    func updateHud(_ target: String?, window: String?, spec: HudSpec,
                   placement: ControlHudPlacement) -> ControlResponse
    func closeHud(_ target: String?, window: String?) -> ControlResponse
    func setSessionBackground(_ target: String?, window: String?,
                              options: ControlSessionBackgroundOptions) -> ControlResponse
    func readSessionText(_ target: String?, window: String?, options: ControlSessionTextOptions) -> ControlResponse
    func windowNew(name: String?, minimized: Bool) async -> ControlResponse
    func windowList() -> ControlResponse
    func windowSelect(_ target: String?) async -> ControlResponse
    func windowGo(direction: WorkspaceNavigation) -> ControlResponse
    func windowClose(_ target: String?) async -> ControlResponse
    func windowRename(_ target: String?, name: String) -> ControlResponse
    func windowDelete(_ target: String?) -> ControlResponse
    func windowResize(_ target: String?, width: Int, height: Int) -> ControlResponse
    func windowMove(_ target: String?, x: Int, y: Int, display: Int?) -> ControlResponse
    func windowZoom(_ target: String?) -> ControlResponse
    func windowFullscreen(_ target: String?) -> ControlResponse
    func windowMinimize(_ target: String?, mode: ControlToggleMode) async -> ControlResponse
    /// windowRemoteOpen answers `window.remote.open` with the id of the window showing `host`'s catalog.
    func windowRemoteOpen(host: String) async -> ControlResponse
    /// windowRemoteOpen opens the window showing `originWindow` of a Mac `host`, or, with none named, the one window
    /// it has open.
    func windowRemoteOpen(host: String, originWindow: String?) async -> ControlResponse
    /// Open a native picker. The host owns window resolution, registry lookup, and presentation.
    func openPick(_ pick: PendingPick, window: String?, follow: Bool) -> ControlResponse
    /// openPick bound to `session`: drawn by the session's presenter or in the session's own window.
    func openPick(_ pick: PendingPick, session: String, window: String?, follow: Bool) -> ControlResponse
    /// Read a native picker's current result. The host owns window resolution and registry lookup.
    func pickResult(_ target: String, window: String?) -> ControlResponse
    /// Cancel a native picker. The host owns window resolution, registry lookup, and dismissal.
    func cancelPick(_ target: String, window: String?) -> ControlResponse
    /// openAsk lets the host resolve a validated dialog's window and session or pane anchor.
    func openAsk(_ ask: PendingAsk, target: String?, window: String?,
                 placement: ControlAskPlacement, follow: Bool) -> ControlResponse
    /// openAgentAsk holds an agent's own question for the phone list while nobody is at a Mac, and opens nothing
    /// otherwise.
    func openAgentAsk(_ ask: PendingAsk, target: String?, window: String?,
                      placement: ControlAskPlacement, token: String?) -> ControlResponse
    /// askResult reads the current or retained outcome by globally unique dialog id.
    func askResult(_ target: String, window: String?) -> ControlResponse
    /// cancelAsk administratively cancels a dialog without answering a named button.
    func cancelAsk(_ target: String, window: String?) -> ControlResponse
    func clearRestoreCommands() -> ControlResponse
    /// Capture every open pane's foreground command now, the same read `applicationWillTerminate` does. The
    /// host owns the `sysctl` read, the save, and the count it reports back.
    func captureRestoreCommands() -> ControlResponse
    /// The restore-mode policy: what settings hold, what this launch requested, and what it got.
    func readRestoreMode() -> ControlResponse
    /// Persist the mode for the NEXT launch. The host owns the save and must report a failed write rather
    /// than leaving memory claiming a value the disk rejected.
    func setRestoreMode(_ mode: RestoreMode) -> ControlResponse
    /// The daemon inventory: observed daemons joined against the panes that claim them.
    func listZmxDaemons() -> ControlResponse
    /// Kill the daemons no pane claims and nothing is attached to.
    func pruneZmxDaemons() -> ControlResponse
    /// The Rebased mirrors on disk. Async because the host walks the mirror directories off the main actor.
    func listRebasedMirrors() async -> ControlResponse
    /// Remove the mirrors not opened for `olderThanDays` (nil: the setting's age) and not in use. Async because
    /// the host waits for the mirror queue, a running fetch included.
    func pruneRebasedMirrors(olderThanDays: Int?, dryRun: Bool) async -> ControlResponse
    /// readZmxScreen returns a daemon's own screen by daemon name, which reaches a pane no open window
    /// shows. `fullBuffer` adds the retained scrollback; `lines` keeps the last N of it.
    func readZmxScreen(name: String, fullBuffer: Bool, lines: Int?) -> ControlResponse
    /// Destroy ONE pane's daemon. The host resolves the owner against the inventory rather than the open
    /// stores, since this reaches closed and unindexed claims the target resolver cannot see.
    func killZmxDaemon(target: String, window: String?, pane: ZmxPaneRole) -> ControlResponse
    /// killZmxPane is `killZmxDaemon` refused before any kill unless `paneID` is still that pane's token.
    func killZmxPane(target: String, window: String?, pane: ZmxPaneRole, paneID: String) -> ControlResponse
    /// Confirm the Live sessions reset without the dialog: the host selects the panes, refuses outside Live
    /// or on an incomplete inventory, answers, and quits only after this reply is written.
    func resetLiveSessions() -> ControlResponse
    /// Another machine's attachable sessions. Async because it runs ssh: a blocking wait here would hold
    /// the main actor for the whole network deadline.
    func remoteTree(host: String?) async -> ControlResponse
    /// Create on this origin without attaching a local terminal surface.
    func createAttachableSession(_ options: ControlZmxNewOptions) -> ControlResponse
    /// Create on the remote origin, then attach into the local window.
    func createRemoteSession(host: String, options: ControlZmxNewOptions, window: String?) async -> ControlResponse
    /// Create a local session attached to `session` on `host`. Resolves the remote itself before inserting
    /// anything, so a session that has gone since the tree was read creates nothing.
    func attachRemoteSession(host: String, session: String) async -> ControlResponse
    /// Accept a viewer's presentation stream. After an ok answer the host speaks frames on that connection.
    func openPresentation(session: String) -> ControlResponse
    /// catalogSubscribe answers `catalog.subscribe`; after an ok answer the connection carries catalog frames.
    func catalogSubscribe() async -> ControlResponse
    /// detachSessions hides `targets`, rows of one remote window, on this Mac; reattachSession shows a detached one
    /// again. A local window's rows refuse both.
    func detachSessions(_ targets: [String], window: String?) -> ControlResponse
    func reattachSession(_ target: String, window: String?) -> ControlResponse
    func detachWorkspace(_ target: String?, window: String?) -> ControlResponse
    func reattachWorkspace(_ target: String, window: String?) -> ControlResponse
    /// reconnectSession launches an attached row's stream to its origin now, the way out of an agent-refusal
    /// pause; a stream with a link is left alone, and a row with no running stream is refused.
    func reconnectSession(_ target: String?, window: String?) -> ControlResponse
    /// dismissRemoteUnknown drops window `window`'s marks for actions with an unknown outcome.
    func dismissRemoteUnknown(window: String?) -> ControlResponse
    /// reconnectRemoteWindow lifts window `window`'s pause on new logins and connects its stream, rows and panes that
    /// wait for one now; a window that is not remote is refused.
    func reconnectRemoteWindow(window: String?) -> ControlResponse
    /// heldQuestions is the book of agent questions this host holds for the phone list; nil holds none.
    var heldQuestions: HeldQuestions? { get }

    /// catalogOperation answers `catalog.op`: what became of `opID`, sent to window `window`'s catalog when it
    /// stood at `sent`, fencing an id the host has not seen.
    func catalogOperation(_ opID: String, sent: CatalogPosition?, window: String?) -> ControlResponse
    /// takesOperationReceipts is whether this host answers a structural command's `opID` with a receipt.
    var takesOperationReceipts: Bool { get }
    /// Claim a remote overlay job for the helper asking. After an ok answer the connection carries job frames.
    func claimOverlayJob(_ job: String) -> ControlResponse
    /// claimOverlayJob with the offer token the helper was handed, which a tokened offer requires.
    func claimOverlayJob(_ job: String, token: String?) -> ControlResponse
    /// claimPageServe claims a handed-over page's channel with its single-use token. After an ok answer the
    /// connection carries page channel frames.
    func claimPageServe(_ token: String) -> ControlResponse
    /// Attach into an open local window, defaulting to the frontmost window after discovery.
    func attachRemoteSession(host: String, session: String, window: String?) async -> ControlResponse
    /// attachRemoteGroup attaches a remote top-level session, then each companion its origin lists, from one
    /// discovery read. A partial attach answers not ok with `result.id` and `result.remoteGroup` still set.
    func attachRemoteGroup(host: String, session: String, window: String?) async -> ControlResponse
    /// The attach as a companion of `parent`, a remote row here of the same host, in its window over its transport.
    func attachRemoteSession(host: String, session: String, parent: String) async -> ControlResponse
    /// attachRemoteSession into `workspace` of the window rather than its current one; nil is the window form.
    func attachRemoteSession(host: String, session: String, window: String?, workspace: ControlAttachWorkspace?) async -> ControlResponse
    /// attachRemoteGroup with its parent row in `workspace`; nil is the window form.
    func attachRemoteGroup(host: String, session: String, window: String?, workspace: ControlAttachWorkspace?) async -> ControlResponse
    /// resolveMessagePane resolves a bus address to a live pane: a role picks the slot's pane now, a pane id
    /// must be a live pane of the named session. Never falls back to the active pane or another role.
    func resolveMessagePane(_ address: MessageAddress) -> Result<MessageRecipient, MessagePaneError>
    /// messagePanes lists every live local pane of every open window, or of `workspace` resolved in `window`.
    func messagePanes(workspace: String?, window: String?) -> Result<[MessageRecipient], MessagePaneError>
    /// messageQueued reports a queued message so each recipient's store emits its `message` event.
    func messageQueued(_ messageID: UUID, from: String?, to recipients: [MessageRecipient])
}

/// The parsed `session.pairing` update: which field to touch and what to set it to, or that it should be
/// cleared. Parsed host-free in the dispatcher (`dispatchSessionPairing`) from `mode`/`host`/`name`, so a
/// raw socket client's malformed pairing is rejected before any session is touched.
public enum ControlOverlayPairingUpdate: Equatable, Sendable {
    /// This row mirrors `OverlayMirrorSource`'s session on its host.
    case setMirrors(OverlayMirrorSource)
    /// This row mirrors nothing.
    case clearMirrors
    /// `host`/`row` is now watching this session; the host stamps the confirmation time on receipt.
    case setViewer(host: String, row: String)
    /// Nothing is watching this session.
    case clearViewer
}
