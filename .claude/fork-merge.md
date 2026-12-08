---
# The merge-danger lists the triage job and the fork-merge-triage skill both read at run time.
# They live here rather than in the skill so they are versioned with the code they describe.
# Kept out of .claude/rules/ on purpose: a rules file with no `paths:` loads into every session (about 4.5K tokens).
#
# flagged: a conflict here clears the stomach test only when its enclosing declaration is not one of
# the constructs below. Nothing about a flagged file is an automatic stop; it raises the bar.
flagged:
  - "agterm/Commands/CustomCommandRunner.swift"
  - "agtermCore/Sources/agtermCore/Keymap.swift"
  - "agtermCore/Sources/agtermCore/BuiltinAction.swift"
  - "agtermCore/Sources/agtermCore/NormalModeState.swift"
  - "agtermCore/Sources/agtermCore/KeybindMatcher.swift"
  - "agtermCore/Sources/agtermCore/LinkPolicy.swift"
  # its presenter-only receive arm keeps a mirror from answering a forwarded request
  - "agtermCore/Sources/agtermCore/PresentationHub.swift"
  # the "+" row button and New Session route to `newSessionFromButton`; upstream's local call there
  # drops the remote host, which only `NewSessionButtonTests` notices
  - "agterm/Views/WorkspaceSidebar+ContextMenu.swift"
  # Rebased overlay: a resolution dropping one of these lines silently loses part of it
  - "agtermCore/Sources/agtermCore/Session+HtmlOverlay.swift"
  - "agtermCore/Sources/agtermCore/ControlDispatcher+Overlay.swift"
  - "agtermCore/Sources/agtermCore/ForwardPolicy.swift"
  - "agterm/AppDelegate.swift"
  - "agterm/Views/WindowContentView.swift"
  - "agterm/Views/WindowContentView+Detail.swift"
  - "agterm/Control/ControlServer+SessionActions.swift"
  - "agterm/Views/SessionSwitcher.swift"
  - "agterm/Views/PaneShortcuts.swift"
  - "agterm/Views/UndoCloseShortcut.swift"
  - "agtermCore/Sources/agtermCore/Session.swift"
  - "agtermCore/Sources/agtermCore/AppStore+Panes.swift"
  - "agtermCore/Sources/agtermCore/TerminalZoom.swift"
  - "agtermCore/Sources/agtermCore/DashboardCover.swift"
  - "agterm/AppActions.swift"
  - "agterm/AppActions+Focus.swift"
  - "agtermCore/Sources/agtermCore/AppStore.swift"
  - "agterm/Control/ControlServer+SurfaceIO.swift"
  - "agterm/Control/ControlServer.swift"
  - "agtermCore/Sources/agtermCore/AppStore+RemoteOverlay.swift"
  - "agterm/agtermApp.swift"
  # sleeping remote rows: an asleep row's pane hosted by the deck mounts on a stale line or a local shell
  - "agterm/Views/WindowContentView+Zoom.swift"
  # added 2026-11-23 by Sasha from the candidate question: the 2026-11-23 merge broke the fork's sleep and lead
  # code in these through widened upstream signatures (`reconnect`'s reclaim, new `ControlActions` requirements)
  - "agterm/Ghostty/GhosttySurfaceView.swift"
  - "agterm/Ghostty/PaneLead.swift"
  - "agtermCore/Sources/agtermCore/ControlActions.swift"
# constructs: resolving a hunk whose enclosing declaration is one of these needs a person, whatever
# the hunk looks like. A file listed with no member means the whole file, because it is small enough
# that subdividing it buys nothing.
constructs:
  - "CustomCommandRunner.handleKeyDown"
  - "CustomCommandRunner.handleNormalModeKey"
  - "Keymap.parseKeymap"
  - "Keymap.resolveMapLines"
  - "Keymap.resolveBuiltinOverrides"
  - "Keymap.validateBindings"
  - "Keymap.unboundAfterRestoringStrandedDefaults"
  - "BuiltinAction"
  - "NormalModeState"
  - "KeybindMatcher"
  - "WindowContentView.deckHostsSurface"
# declined: files the candidate rule below offered and a human said no to. Only ever appended to by a
# merger session acting on an explicit answer, never on silence. See "Keeping the lists current".
declined:
  # Offered by the candidate rule on 2026-08-23 and declined, with the reason each time being that
  # the FORK owns no key-routing behaviour in the file — the rule matched them for naming `Chord`,
  # `BuiltinAction` or `NSEvent` in passing. GhosttySurfaceView+Input.swift was the near miss: it
  # really does hold `keyDown` and `isInterruptKeystroke`, but `git diff <merge-base> main` shows the
  # fork has changed neither, so a bad resolution there cannot kill fork behaviour.
  - "agterm/Ghostty/GhosttySurfaceView+Input.swift"
  - "agterm/Views/WindowContentView.swift"
  - "agterm/Views/WindowContentView+Titlebar.swift"
  - "agterm/Views/WorkspaceSidebar.swift"
  - "agterm/Views/SidebarRowViews.swift"
  - "agterm/Control/ControlServer+AppCommands.swift"
  - "agtermCore/Sources/agtermCore/ControlDispatcher.swift"
  - "agtermCore/Sources/agtermctlKit/MiscCommands.swift"
  # declined 2026-10-01: fork-only, so no merge can conflict in it
  - "agterm/Control/ControlServer+Forward.swift"
  # declined 2026-10-25 by Sasha: fork-only, so no merge can conflict in it
  - "agterm/Rebased/RebasedOnCloseRunner.swift"
  # declined 2026-10-26 by Sasha: fork-only, so no merge can conflict in it
  - "agterm/Rebased/RebasedHost.swift"
---

## Keeping the fork current with upstream

This fork sits on top of `umputun/agterm` and is kept current by MERGING `upstream/master` in, never by
rebasing onto it.
Was `fork-rebase.md`, and rebasing, until 2026-08-21.
A three-way merge diffs the merge base against each side and resolves once, so the fork's commit count
stops mattering, its history becomes permanent, and publishing is a plain fast-forward.

`origin` is the publishing remote (`p4elkin/agterm-vim`, branch `main`); `upstream` is `umputun/agterm`,
whose push URL is set to the literal `DISABLED_never_push_to_upstream` so a push there fails rather than
lands.
"Merge to main" always means this fork's own `main`, never anything toward upstream.

- Publishing is `git push origin HEAD:main`, and only after every gate below is green.
  That is the line `daily-rebase.sh` itself runs, so keep the two spelled the same.
- ⚠️ **There is no pre-merge tag, and nothing rolls back.** Under rebasing a tag was the way home; a
  merge commit is permanent, so a red gate leaves the merge on disk UNPUSHED and the fix goes on top of
  it. Do not try to restore a previous state — finish the merge instead.
- Never resolve a conflict by deleting fork behavior, and never drop an upstream fix. When both sides
  changed a line, keep upstream's change and re-apply the fork's intent on top of it.

### The gates, and why the obvious three are not enough

⚠️ `swift test`, `make lint` and `make release` do not compile `agtermTests`. A merge that breaks the
hosted test target passes all three. Run `make test-app` as well, every time.

After a merge that touches `agtermCore`, also run the Linux gate on p4linux, `swift test --no-parallel` plus
`swift build --product agterm-headless`: the headless origin is Linux-only, no Mac gate links its executable,
and an upstream file can compile on the Mac only (see [[headless-origin]] for the gate and its traps).
Run it in a fresh clone under `/tmp`, never in the clone a p4linux session is working in.

⚠️ **The conflict count predicts nothing.** The 2026-08-10 run shipped two defects. One came out of a
resolved conflict; the other came from a file with no conflict at all — upstream added `FullScreenChordTests`
against a three-argument `CustomCommandRunner` initializer while the fork's takes `performBuiltin` too, and
git had nothing to flag. So run the full gate set on a zero-conflict merge exactly as on a messy one.

⚠️ **A libghostty patch that still APPLIES may no longer COMPILE.** `scripts/setup.sh` only runs
`git apply`, so a `GHOSTTY_REV` bump that leaves the patches applying cleanly can still break the build,
and nothing says so until someone rebuilds from scratch. Measured 2026-08-21: the bump from `4dcb09ada`
to `0ba6250` (zig 0.15 to 0.16) left `0002-link-config.patch` applying with one rejected hunk and, once
that was fixed, failing to compile on `std.ArrayList` initialization — `= .{}` must now be `= .empty`.
⚠️ **So a `GHOSTTY_REV` bump is not done until `make prep` has rebuilt from a deleted
`GhosttyKit.xcframework`.** Bump the pin and carry every patch in the same change, never separately.

### Where upstream and the fork keep colliding

- `agterm/Commands/CustomCommandRunner.swift` — the highest-risk file by far. Both sides keep restructuring
  `handleKeyDown`, and the fork inserts normal mode as an early-returning branch in the middle of it.
  ⚠️ **Anything upstream adds AFTER that branch is dead while the mode is on.** That is exactly how
  `toggle_fullscreen` broke. After any merge touching this file, read the whole function top to bottom and
  ask, per dispatch below the normal-mode branch, whether it still needs to run with the mode on.
- `agtermCore/Sources/agtermCore/{Keymap,BuiltinAction,NormalModeState}.swift` — the fork widens the keymap
  grammar (`nmap`, leader sequences, `KeybindTarget`), so an upstream keymap fix usually needs re-applying
  onto a wider type rather than taking one side.
- `agtermCore/Sources/AgtermHeadlessKit/HeadlessCatalog.swift` — never conflicts, but a new upstream `Command`
  fails the Mac `swift test` build there and in `ForwardPolicy.kind(of:)`, and a new `ControlActions` requirement without a default fails
  `HeadlessActions`. Classify the command in the catalog and its test, and add the method. A requirement that
  arrives with a default compiles silently: check that its answer is the catalog's refusal. [[headless-origin]].
- The remote and presentation code (`RemoteSession`, `PresentationHub`, `RemotePresentationClient`,
  `AppStore+RemoteAsk`, `AppStore+RemoteOverlay`, `ControlProjection`) — upstream's agterm-server (#949) and the
  fork's headless origin grew the same features there; the 2026-11-12 merge kept both. After any merge, check that
  a new `ControlActions` requirement with a default is implemented by `HeadlessActions` when its command is
  served: `claimOverlayJob(_:token:)` fell to its refusing default and broke tokened job claims until fixed.
  See `docs/backlog/upstream-agterm-server-duplicates-the-headless-origin.md`.
- The Rebased overlay's hooks into upstream files ([[rebased-overlay]]) need these paths preserved:
  - `PaneOverlay.swift`: `PaneOverlay.rebased`, `init(rebased:)` and `OverlayPane.generationSlot`.
  - `Session.swift`: pane release, unrealized-program cleanup, and the IDE in
    `topmostSurface` and `programOverlayOwnsKeyboard` (which reads `coverOverlayVisible`).
  - `Session+HtmlOverlay.swift`: placement/update by id, the IDE in `coverOverlayActive`, `rebasedHidden`
    and session release.
  - `AppStore+OverlayVisibility.swift`: `setSlotHidden` parks and unparks an IDE from any slot and reports
    each IDE hide to `RebasedOverlayReleases.onHiddenChange`; every hide route must go through it.
    `setOverlaysHidden` returns a refused unpark last.
  - `Session+OverlayVisibility.swift`: `slotEffectivelyHidden` in `hideableOverlaySlots`, `anyOverlayShown`
    and `hiddenOverlayNames`, and `OverlayVisibilityFailure.rebased`. Opens keep reading the raw bit.
  - `AppActions+Overlay.swift`, `SocketClient.swift`: `toggleOverlays` beeps on a refused unpark; the
    `tree` tag reads `hiddenOverlays` even with `overlay` false.
  - `AppStore+Panes.swift`: pane close release; swap and promotion move the whole value.
  - `TerminalZoom.swift`, `DashboardCover.swift`: IDEs have no terminal target; hidden holders uncover panes.
  - `AppActions.swift`: ⌘W skips hidden holders and confirms a shown IDE's close through `closeConfirmer`;
    `init` connects `RebasedOverlayReleases.onHiddenChange`.
  - `AppActions+Focus.swift`: pane IDE focus calls `RebasedHost.focus`; hidden holders route to
    their terminal.
  - `AppStore.swift`: project a held overlay through `rebasedPlacement`, even hidden or in a pane.
  - `ControlServer+SurfaceIO.swift`: font refusal on the IDE's own pane; overlay reads keep
    held-slot occupancy.
  - `ControlServer+SessionActions.swift`: the Rebased adapter route and program-only pane result predicate.
  - `ControlServer.swift`: both Rebased commands stay in the dispatcher-handled switch row; status
    retains the port.
  - `ControlDispatcher+Overlay.swift`, `ForwardPolicy.swift`: Rebased flags, forwarding `--on-close`
    and id-targeted close routing.
  - `WindowContentView+Detail.swift`: held-slot IDE branches and the `RebasedSlot` visibility inputs.
  - `WindowContentView.swift`: `rebasedCovered` keeps in-window covers above the child frame.
  - `AppStore+RemoteOverlay.swift`: a parked IDE holds no slot, so a remote job opens over it.
  - `AppStore+Panes.swift`: split close, promotion and swap move or release a parked pane IDE.
  - `AppDelegate.swift`: `saveBeforeQuit` and `releaseAllBeforeQuit` in `applicationWillTerminate`.
  - `agtermApp.swift`, `CustomCommandRunner.swift`: configure the Mac-built callback environment.
  - `SessionSwitcher.swift`, `PaneShortcuts.swift`, `UndoCloseShortcut.swift`: keep the
    IDE-key-window early return.
- Sleeping remote rows and the host ssh pools ([[control-api]], Sleeping remote rows) hook into these upstream files:
  - `WindowContentView+Zoom.swift`: `deckHostsSurface` hosts no pane of an asleep row; without that line the
    pane mounts on a stale attach line, or on none, which is a local shell.
  - `Session.swift`: `asleep`, `sleepRefusal`, and `rightPaneExists` in `activeSurface`, `focusedPane`,
    `focusedCwd` and the focused title; its other readers are in `AppStore+Panes`, `AppStore+RemoteLayout`,
    `agtermApp+RemoteLayout`, `AppActions+Focus`, `CustomCommandRunner` and `WindowContentView+Detail`.
  - `AppStore.swift`: the `selectedSessionID` wake, the `sshHostPools` / `onRowWake` parameters and the
    `controlTree` fields; `AppStore+SidebarSelection.swift`: the `preservingSelection` wake.
  - `AppStore+AttachedRestore.swift`, `AppStore+Snapshot.swift`: `placingAttached` restores asleep, `attachLine`
    leases, and `restore(from:)` ends with `wakeRestoredAttachedRow`.
  - `WindowLibrary.swift`, `agtermApp.swift`: the registry built before `restoredRuntime`, and `onRowWake`.
  - `ControlServer.swift`: `asleepRowResponse` in `dispatch`, `waitsOnNetwork`, the switch row and the
    `setDashboard` wake; the zoom and dashboard wakes in `ControlServer+SessionActions.swift`, `AppActions.swift`
    and `WindowContentView+Dashboard.swift`.
  - `ControlServer+Zmx.swift` (`insertRemoteRow(asleep:)`), `ControlServer+AttachedForward.swift`,
    `ControlServer+RemotePresentation.swift`, `ControlServer+RemoteReconnect.swift` and `PaneLead.catalogChannel`
    take `sshPool(forSession:)`, and the reconnect tick runs `tickRemoteSleep` and `retainHostPoolLeases`.
    ⚠️ A new upstream call to `catalogPool(forSession:)` compiles and leaves a host row on its own connection.
  - `TerminalSurface.swift`, `GhosttySurfaceView.swift`: `releaseForSleep`.
- `.claude/rules/keymap.md`, `README.md`, `cookbook/` — text conflicts, keep both sides.
- `cookbook/annotate-document/{scripts/webrev.py,assets/shared.js,assets/page.html,assets/render.html}` — @umputun's
  webrev recipe, which the fork changes deeply: drafts, Send (`--on-send`), note ids and kinds (`--note-kinds`),
  and `assets/notes.js`, inlined ahead of `shared.js`. An upstream edit to the note Map, `output()`, `result()`,
  `openTarget` or the `⌘↵` handling in `noteKeyDown` lands on fork code: notes are `{text, kind, id}` read through
  `noteText`, and `⇧⌘↵` is Send. Run `python3 test_webrev.py` and `node --test test_notes.mjs` after the merge.
- `plugins/agterm/skills/agterm/{reference,SKILL}.md` and the `zmx attach` help in `ZmxCommands.swift` — upstream
  still says a remote row is never saved or restored; the fork says it is (`RemoteRowBook`). Keep the fork's
  sentence when upstream edits around it.
- `agtermTests/AppDelegateCaptureTests.swift` — the fork runs the slow fake zmx once before the timed read:
  a freshly written script's first exec took 0.25–0.31 s here against the 0.3 s budget (2026-11-10).
  Upstream's backlog note `exit-capture-test-misses-a-120-ms-listing-in-full-runs.md` tracks the flake;
  take upstream's version whole once it fixes the fixture.
- `CHANGELOG.md` — upstream release notes only. Take upstream's version whole. Fork release notes go in
  `CHANGELOG-fork.md`, which upstream does not have and which therefore never conflicts; see [[release]].

### Keeping the lists current

The frontmatter at the top of this file holds three lists, and the triage job and the
`fork-merge-triage` skill both read them at run time rather than carrying their own copies.

`flagged` and `constructs` are the stomach test's inputs. A flagged file raises the bar for a hunk
and stops nothing by itself; a hunk whose enclosing declaration is one of the constructs needs a
person whatever it looks like. `BuiltinAction`, `NormalModeState` and `KeybindMatcher` are named
whole, at 94, 101 and 76 lines, because subdividing a file that small buys nothing.

**The lists cannot be derived, and three attempts to derive them were measured failing on
2026-08-23.** The `paths:` frontmatter across `.claude/rules/*.md` declares 127 paths while leaving
117 fork-modified Swift files undeclared, `NormalModeState.swift` among them. Fork commit density
ranks the five flagged files 10th, 25th, 28th, 47th and 48th, well below `ControlProtocol.swift`,
`Session.swift` and `AppStore.swift`, none of which are dangerous — density measures churn. A
key-path grep is the narrowest of the three and still catches `SidebarRowViews.swift` for naming
`BuiltinAction` in passing. The property being looked for is "a plausible resolution here silently
kills behaviour", and git history does not record it.

So a new entry arrives one of two ways, and the second exists because the first has already failed.

**When a feature lands.** That is the only moment anyone knows whether new behaviour is invisible to
the gates, and the author is already editing `FORK-NOTES.md` — see "The two fork docs" in
[[release]], which now carries the clause.

**When the job asks.** Every run computes candidates: files the FORK changed since the last merge
that sit on the key path and exist upstream, minus `flagged`, minus `declined`. A run with an empty remainder says
nothing.

⚠️ **A candidate has nothing to do with whether anything conflicted.** It asks whether the fork grew
something that would be dangerous the NEXT time upstream touched it. So the two are independent in
both directions: a clean merge can carry new candidates, and an ugly merge can carry none.
A fork-only file is never a candidate: upstream has no version of it, so no merge can put a hunk in it
and a flag would gate nothing (Sasha, 2026-10-30, on `RebasedHost.swift`).

⚠️ **`declined` is only ever appended to on an explicit answer, never on silence.** A merger session
writes it when a person says which candidates matter and which do not, and commits that edit with
the merge. Nothing may treat an unanswered question as a no: a candidate dismissed by silence is
the failure this whole mechanism exists to remove.

Because the question rides the report rather than a failure, a green run notifies without stopping.
The floor is the backstop: once five candidates are unanswered, or one has been waiting three weeks,
a green run exits 2 instead of pushing, purely to make somebody look. Without it the asking degrades
into "the job asks when upstream happens to be awkward", which is unrelated to whether the fork grew
anything dangerous — and the better the triage gets at merging cleanly, the more runs exit 0 and the
less often the question would ever be seen.

### Delegating it

A subagent can do the mechanical merge, but its report is not evidence: the 2026-08-10 agent traced the
merged control flow correctly, then recorded the full screen dispatch sitting behind the normal-mode filter
as matching the fork's intent. Verify the result yourself — `git merge-base --is-ancestor upstream/master HEAD`,
the fork commit count, and the gates, including `make test-app`.

### The daily job, and the paused merge you may find

A scheduled job merges upstream into a dedicated clone at `~/dev/oss/agterm-vim` and pushes when every gate
is green. The scripts live in `~/dev/n8n/scripts/agterm-vim-rebase/`, symlinked into
`~/.local/bin/agterm-vim-rebase/` — outside any repo, because an early version got committed into the
branch it was operating on. n8n triggers it over ssh. `DRY_RUN=1` does everything except push and notify.

Exit codes: **0** finished · **1** stopped, nothing pushed · **2** paused for a human, the merge is on disk.

⚠️ **A merge left in progress in that clone is deliberate, not wreckage.** A conflict is never resolved
unattended: the job leaves the merge exactly where it stopped and exits 2. Resolve it, `git commit`, and
let the next run gate and push it — there is no `--resume` step any more. The flag is still accepted and
ignored, because the n8n paused-run message still names it.

⚠️ **Local `main` in that clone can legitimately be AHEAD of `origin/main`** — a merge a human resolved
yesterday, or one whose gates were red. The job fast-forwards when it is behind and gives up when the two
have diverged. It does NOT `reset --hard origin/main`; that was safe only while the job force-pushed.

`make test-app` is delegated back into agterm on purpose. An AppKit test host needs a window server, and
over ssh the job is in a Background launchd session with none, so the host CRASHES while every suite still
reports 0 failures (measured 2026-08-10). The job spawns `session new --command` so the gate runs in the
app's own Aqua session, and reads the exit code back through a file.

⚠️ **Never resolve an agterm session by name.** The agent integration rewrites a session's name to whatever
the agent inside it is doing and prefixes a live status glyph, so a pane created as `agterm-vim-rebase`
reads as `⠂ agterm-vim` in `tree --json` seconds later. Record the id at creation and match on that.
Matching on name silently created a fresh pane per call.
