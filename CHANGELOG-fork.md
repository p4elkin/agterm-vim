# Changelog — the agterm fork

Release notes for this fork only. `CHANGELOG.md` beside it belongs to upstream `umputun/agterm` and is
taken whole on every rebase, so nothing written there survives; fork notes live here. `scripts/release.sh`
publishes a section from this file as the GitHub release body through `--notes-file`.

Was `CHANGELOG-vim.md` until 2026-08-21. The fork started as vim keybindings and has not been only that
for a long time, so the name was doing the same thing the old `FORK-NOTES.md` was — describing a fork that
no longer existed.

`FORK-NOTES.md` is the other half: this file is ordered by release and describes deltas, that one is
ordered by feature and describes the current state. ⚠️ A feature landing needs a line in both.

Entries describe what a user of the fork gets that upstream does not. Upstream's own changes for a given
version are in `CHANGELOG.md`.

Release sections are headed `## vX.Y.Z - YYYY-MM-DD` and go below this preamble, newest first.
`release.sh` matches that heading exactly and reads to the next `## `, so a section titled anything else
publishes an empty body with only a warning on stderr.

## Unreleased

### Added

- The `annotate-document` (webrev) recipe draws a `mermaid` code block as a diagram in the theme's colors.
  A note on the diagram carries its source lines.
- webrev (`annotate-document`) shows the local images a markdown document or a `--render` page names, by relative or
  absolute path, and a click on one opens a note. Before, only web and `data:` images showed.
- A webrev page opened from a headless Linux session now submits and cancels: the server records the answer
  and the page closes itself. Before, its Submit and Cancel buttons did nothing there.
- `session overlay open COMMAND --respawn` on a headless Linux session opens the program again when the Mac showing
  it comes back after losing its link, for example after the laptop slept, and on the Mac that takes the session
  over. Before, the overlay was gone for good. `--respawn` with `--rebased` is refused by that name.
- Closing a webrev page without Submit keeps what you typed: the page saves a draft as you go, and webrev returns it
  as a partial answer (exit 3). Cancel still discards. `session overlay draft` keeps a draft by hand.
- `session overlay send` hands agterm an HTML page's notes while the page stays open, also from a page a headless
  Linux session serves. `session overlay result --page` then answers `pending` with `sends`, the count, and `sent`,
  the last notes; a page that never sent answers as before. A headless session whose presenting Mac predates the
  command refuses it by name instead of dropping that Mac's link.
- `session overlay push --page ID --value TEXT` queues a message for an open HTML page, and the page reads its messages
  with `session overlay pull` (or `GET /<token>/.agterm/pull` when a headless Linux session serves it). A pull removes
  nothing, so a reloaded page gets its history back. `pull --page ID` reads the same inbox from the command line.
- webrev (`annotate-document`) can run as a live review. `--note-kinds` lets you mark each note Ask or Comment and gives
  it an id such as `N3` in the records; `--on-send CMD` adds a Send button (`⇧⌘↵`) that hands over the notes written
  so far while the page stays open, and runs CMD with them. Send needs no answered questions; Submit still ends the
  review. On an agterm without `session overlay send` the first Send is refused, the page then hides Send and says so,
  and Submit works.
- webrev's `--inbox CMD` shows messages on the open review page: the script runs CMD every 2 seconds and pushes each
  JSON line it prints, and the page lists them in a room panel (`r`). A message that names one of your notes, such as
  `N3`, also shows in a box under that note. On an agterm without `session overlay push` and `pull` there is no panel,
  and the review works as before.

### Removed

- Remote attach over mosh is gone: every remote session attaches over ssh. `zmx attach` no longer takes
  `--transport`, `--mosh-server` or `--mosh`, and passing one is an unknown option. A remote session saved
  over mosh by an earlier build does not come back at launch; attach it again over ssh.
- The fork's own hidden-surface GPU release (`patches/ghostty/0001-surface-realize-api.patch`,
  `AGTERM_SURFACE_UNREALIZE`) is gone. At ghostty v1.4.0 upstream frees a hidden pane's swap chain on
  occlusion, and the patch no longer applied.

### Fixed

- A row attached to a headless server keeps a `completed --auto-reset` status when pane focus changes on the
  Mac; only selecting the row ends it, and only for the pane that reported it, as on a local row. Typing on
  the Mac now clears a headless row's status and badge; the status follows the Mac's own Status reset, which
  each typed clear carries, and the badge the server's `badgeReset`.
- The headless server's systemd numbers now describe the server. Each session it creates runs in a systemd
  scope of its own, so a restart no longer logs every row's agents as the service's memory (a 53 GB peak
  on 2026-11-20 for a 58 MB server). Sessions created before the update stay in the service until they end.
- A remote pane no longer stays covered on "Taking over…" for good. A fresh attach that sends no role
  report within 10 seconds is attached again, twice at most; after that the cover reads "No answer from
  the session" and the first key attaches with the claim. Before, such a pane swallowed every key and
  ignored `session lead`: on 2026-11-19 a reconnect wave left 67 panes without a role.
- A dropped link attaches a remote pane once, not twice. The reconnect probe and the row supervisor both
  reacted to the same loss, so each pane got a second attach about a second after the first.
- A pane whose ssh dropped is parked for reconnect even when the app holds no lead state for it. Such a
  pane used to sit on the `Connection lost` bar with no retry.
- A remote pane no longer stays frozen after a network outage when `~/.ssh/config` multiplexes the host
  (`ControlMaster auto`). The pane rode the shared connection, which stayed open on the dead link, so the
  pane never showed `Connection lost · reconnecting…` and was never attached again; some panes came back
  in seconds and others only after 40 minutes. A pane, a row's presentation stream and the reconnect probe
  no longer ride that shared connection: they use agterm's own (see Changed), whose keepalive ends a dead
  link within about 15 seconds.
- A first IntelliJ IDEA start no longer caps the embedded IDE at 1 GB of heap over a larger `-Xmx` in your
  own IntelliJ settings. The defaults it adds (`-Xms128m`, `-Xmx2048m`, a 240 MB code cache) now apply only
  where your settings set no value. An existing IDE root keeps its `config/idea.vmoptions`: check it for a
  trailing `-Xmx1g`.
- A first IntelliJ IDEA start also copies the One Dark and Solarized themes and loads the Properties, TOML,
  Shell Script and DFA Analysis plugins, so the embedded IDE's highlighting matches the standalone one.
- A remote row whose session ended on its origin now says "Ended on <host>. Close the row to remove it"
  even when none of its panes exits afterwards, and `tree` reads `remoteState: endedOnHost` for it. Such a
  row used to keep reading `attached`, with only "Lost the connection to <host> (exit 1), retrying" under it.
  A failed presentation stream now asks the origin whether the session still exists.
- Hiding the IDE overlay no longer leaves an IDE tooltip, hint or popup floating over the terminal. A
  tooltip shown at that moment (a tab's file name, say) stayed on screen until the IDE came back.
- A live review in the IDE no longer fails with `the overlay was closed before the IDE was ready` when the
  project last saved a review diff tab. The review's own tab opened while IntelliJ was still restoring that
  tab, IntelliJ dropped the project mid-load, and the overlay closed with it. The review tab now waits for
  the project to finish opening, and closing a project drops its review diff tabs first.
- The IDE toggle on a remote row with no IDE open reopens the last folder that row opened, instead of
  failing on this Mac's home directory (`found no repository at /Users/...`). It remembers the folder until
  agterm quits; before the first open the row's cwd is used as before.
- Closing the IDE overlay in the last row that shows a project now closes that project in the IDE as well,
  saving its editors first, so its memory is freed. Opening it again loads it anew instead of showing it at
  once. ⌘W over a pane IDE (when agterm, not the IDE, holds the keys) now closes the IDE after the same
  confirm a session-wide one shows, instead of offering to close the whole session.
- The embedded IntelliJ IDEA loads the platform's Recent Files, Navbar, Services and Bookmarks plugins, so
  ⌘E, the navigation bar popup and their actions (IdeaVim mappings included) work in the overlay. An IDE
  folder seeded before this keeps its old list: delete
  `<stateDir>/rebased/ide/<dataDirectoryName>` to seed it again, or add the four ids to its `config/idea.vmoptions`.
- The embedded IntelliJ IDEA's Markdown preview renders in its browser form again, so Mermaid diagrams
  draw and claude-remarks' preview notes work there. An IDE folder seeded before this needs
  `com.intellij.modules.jcef,com.intellij.modules.json,org.jetbrains.plugins.yaml,com.intellij.mermaid` added to
  the `idea.load.plugins.id` line of its `config/idea.vmoptions`.
- A remote row keeps its name across a relaunch, and the name is shared with the origin: renaming the row
  on the Mac renames the session on the origin, and a rename on the origin (for example by a script that
  names a new session) reaches every Mac attached to it. A rename needs a connected stream and this
  Mac presenting the session; else it is refused with the reason. A row the origin never named no longer keeps the origin's cwd basename as a fixed name.
  Both the Mac and the origin need this build. A name set only on the Mac before the upgrade is not carried
  over: the older build never saved it, so rename such rows on the origin before upgrading.

### Changed

- A remote row's ssh is pooled per host: its panes, its presentation stream, overlay jobs and the reconnect
  probe share agterm's own connections to the host, up to eight sessions on each, instead of one connection
  apiece. After an outage or a Mac wake a host reconnects with one handshake per eight sessions, so an origin
  with many rows needs sshd's `MaxStartups` (default `10:30:100`) raised far less than before. Stock sshd
  (`MaxSessions 10`) works. A `--transport mosh` row is unchanged.
- Another pane's status write over a `blocked`, or a `completed` without `--auto-reset`, is accepted now
  instead of refused: it plays its sound, its `active` reads back in `activePanes`, and the row keeps showing
  the owner's status. The `status owned by pane <pane>` error is gone (upstream #1016 made the block a hold;
  the fork's sticky completed holds the same way).
- An ask, pick or overlay open on an attached row follows the Mac that leads its pane (upstream #1023).
  Taking the presenter role (`presenter.take`) no longer moves it; typing in that pane does.
- A split the origin adds after the attach attaches on the Mac through upstream's path, still only once the
  origin shows it, and keeps the row's mosh transport.
- Fork releases ship without upstream's Sparkle updater: `release.sh` builds no feed and no appcast, so a
  fork build never offers umputun/agterm's DMG as an update.

- The recency dwell picker left Settings ▸ Agent Status, so the tab fits the window again with upstream's
  new Navigation toggle. The 20-second default is unchanged; set `recencyDwell` in `settings.json` to change it.

- Hide Overlays (⇧⌘J, View ▸ Hide Overlays, `session overlay hide|show|toggle`) hides and shows a Rebased or
  IntelliJ overlay too, and takes its window off the screen. The Rebased toggle and the overlay hide now
  share one hidden state, so `tree` reports a hidden IDE in `hiddenOverlays`.
- A hidden session-wide Rebased or IntelliJ overlay no longer blocks other overlays: a picker, page or HUD
  opens while it is hidden. Showing it again answers `overlay already open` until that overlay closes, and
  the chord beeps. `tree` reads `overlay: false` for it, with `session` still in `hiddenOverlays`.
- A hidden pane IDE (the live review's, over the left pane) frees its pane the same way, so plannotator,
  a page or a program opens there while the IDE is hidden and the review stays alive. Showing it again is
  refused until that overlay closes. `tree` keeps its `pane` and names the pane in `hiddenOverlays`.

### Added

- A remote row you have not looked at for 30 minutes goes to sleep: its terminals and their ssh connections
  close on this Mac, while the session keeps running on its host and the row keeps its status, name and
  notifications. Selecting it, zooming it or showing it on the dashboard wakes it, and zmx replays its screen;
  the Mac-side scrollback from before the sleep is gone. A relaunch brings remote rows back asleep, except
  the selected one, so it no longer opens every row's ssh at once. Set the delay in Settings ▸ General ▸
  Sessions (`remoteSleepAfterMinutes`, 0 = never). A row showing a scratch, an overlay or a question never
  sleeps, and neither does a remote window's row.
  `session sleep` and `session wake` do it by hand, and `tree` reads `asleep`. `session sleep` refuses a row
  on screen, the active one included, so name the row with `--target`. A command that needs the live
  terminal (`session type`, `paste`, `copy`, `search`, `lead`, `font`, `surface cursor`) wakes the row first
  and waits up to 20 seconds for it to attach; `session text` reads the screen from the host and leaves the
  row asleep.
- `tree` reports `named` on every session, true when the row has a custom name. Tools that label
  Claude sessions after their rows can now tell a name given on purpose from one derived from a folder.
- `zmx attach HOST SESSION --parent ROW` attaches a remote session as a companion of a remote row here, so rows
  from a headless origin can be grouped under a parent. The group survives a relaunch.
- `workspace move --to-window <new|name|id>` and `session move --to-window <new|name|id>` move a workspace or
  sessions to another window, or to a new one, keeping both panes of each row running through zmx.
- `workspace move --to-window` also moves a window's last workspace: the emptied window is deleted and the
  destination comes to the front.
- `tree` reports `appSessionRecency`, the sessions you last visited in any open window, each with its window,
  so a recent-session picker can offer rows from other windows and raise the right one. A visit is a session
  you stayed on for the Recency dwell, or typed into, while its window was in front; a script's select in a
  background window does not count. The order is kept in `session-recency.json` and survives a relaunch. The first launch builds
  it from each open window's own recent sessions, frontmost window first.
- A live review in the IDE now works for an agent on a remote row. With mutagen installed on the Mac
  (`brew install mutagen`, then `mutagen daemon register` once), the mirror keeps the host's working tree in
  sync, read-only on the Mac, so `--working-tree` diffs and `--file PATH[:LINE]` (a host path) work there. The
  host's `~/.m2/repository` is synced too, and IntelliJ IDEA's Maven uses that copy, so a Maven project
  resolves the same jars as on the host. `--on-close` on a remote row runs on the host, in `--cwd`.
  `rebased mirror list` shows each mirror's `sync` state; a prune ends the mirror's sync session and keeps the
  `~/.m2` copy. Without mutagen a remote row works as before, and those flags say mutagen is needed.
- Rebased can cover one split pane for a live review, leaving the other terminal usable.
  Open commit or tracked working-tree diffs, files at a line, or an exact project folder.
  `session rebased show` updates the view; close-by-overlay-id protects another review from a stale close.
  `--on-close COMMAND` runs once when the holder is released, including after a failed start or confirmed quit.

### Changed

- Toggle Rebased and `session rebased toggle` now hide and show the same IDE, keeping the view and callback.
  On an IDE that failed to start, they close it, so the next press retries.
  Close the overlay explicitly to end the review. Command-W confirms before ending a held Rebased review.
- A `--diff` in the session-wide Rebased overlay opens as an editor tab with side-by-side diffs, as in a pane,
  instead of the changes dialog.
- Upstream's `Open links in` setting decides who opens a web link clicked in a pane. `Browser`, the default,
  keeps `agterm-open-link` and its Jira and merge request views; `Session overlay` shows every web link as a
  page over the session instead. File paths, forge refs and xchat links work the same under both.

### Fixed

- On a split row, an open question (`completed` without `--auto-reset`) is no longer replaced by the other
  pane's `active`, `completed` or `idle`; only its `blocked` or the owning pane changes it. The refusal now reads
  `status owned by pane <pane>`, without the word `blocked`.
- `zmx new HOST` with an empty `--command`, `--name` or `--cwd` leaves that option out on the far side instead of
  failing there with `Missing value for '--command <command>'`.
- A Mac that wakes in the background no longer takes a headless row's presenter role from the Mac in use, and the
  origin drops a presenter that leaves a forwarded request unanswered, so opens and other forwarded commands stop
  failing with `the presenting Mac left` after the other laptop sleeps again.
- Text typed into a headless origin's pane (`agtermctl session type`) clears a blocked or completed status by the
  Status reset mode in `settings.json` in the server's state directory, read on every call. It always used
  `first key` before, so an arrow key sent to a question picker cleared the pending question even with Return set
  on the Mac. Only `statusReset` is read; without the file the mode stays `first key`.

### Added

- IntelliJ IDEA can run in the Rebased overlay. Set Settings > General > IDE app to its bundle and restart
  agterm. Each product has separate state. On the first IDEA start, agterm copies selected standalone settings,
  licence and IDE Services state, plus IdeaVim and claude-remarks. Its isolated `config/idea.vmoptions` can be
  edited for later starts; deleting the product root repeats the seed.
- Rebased removes the mirrors of remote repositories that nobody has used for 14 days, with the IDE's data for
  them, when the IDE starts. A mirror counts as used whenever its overlay is shown, not only when it is opened,
  and one in use is never removed. `rebasedMirrorMaxAgeDays` in `settings.json` sets the days, 0 for never; a
  hand edit applies at the next launch. `agtermctl rebased mirror list` shows each mirror's age and size, and
  `agtermctl rebased mirror prune [--older-than DAYS] [--dry-run]` removes them on demand. Mirror fetches now
  run one at a time, so a second remote row's open, or a prune, waits behind a running fetch, minutes at worst.
- Rebased opens on a remote row too, from a p4linux shell or the Mac: the Mac fetches the host's commits,
  branches and `origin/*` branches over ssh into a local mirror, then shows it, so `--diff main...HEAD` or
  `--diff origin/main...origin/feature` works on a repository that
  lives on the other machine. Uncommitted work there is not shown. `tree` reports `rebasedOverlay.state`
  `fetching` meanwhile and `rebasedOverlay.source` as `host:path`.
- `session overlay open --rebased --diff RANGE` opens the changes of a commit range in Rebased: `A..B`,
  `A...B` from the merge base, or `A` for `A..HEAD`. With Rebased already open on that repository, the
  range goes to it. `tree` reports the range as `rebasedOverlay.diff`.
- Rebased, the IntelliJ-platform git client, opens in a session's overlay slot for that session's
  repository: `agtermctl session overlay open --rebased`, the `rebased_toggle` keymap action, or Toggle
  Rebased in the action palette. The IDE runs inside agterm and stays docked to the window; switching
  sessions, the dashboard and the palette hide it. Needs Rebased in `/Applications` (Settings > General
  names another path). `tree` reports `rebasedOverlay` per session and `rebased` for the IDE itself.
- `tree` reports each held remote overlay's `job` and `command` in `remoteOverlays`, the command exactly as the
  open received it, so a launcher can find the overlay it started on a headless row.
- the "+" new-session buttons can create the session on another machine. Set Settings ▸ Sessions ▸ "New
  sessions are created on" to a host such as `p4linux`, and the sidebar workspace "+", its "New Session"
  item and the footer "New Session" create there and attach the row in the clicked workspace. The buttons
  dim while it runs, and a failure shows an alert instead of quietly opening a local session. The footer
  menu gains "New Local Session", and ⌘N stays local. `agtermctl zmx new HOST --workspace <id>` places a
  scripted session the same way.
- `agtermctl session overlay open --html <file>` works from a session on the headless origin. The
  server serves the file's folder (or `--cwd`) over HTTP on its Tailscale name, under a random token, and
  the presenting Mac loads it as a `--url` page, CSS and images included; reload re-reads the file.
  `install.sh` seeds `AGTERM_HEADLESS_PAGE_HOST` in `~/.config/agterm-headless/env` from Tailscale. The
  tailnet must reach port 19510. Unlike a local file page, a served page gets no theme defaults and no
  `--chromeless`.
- `--url` pages load plain http from `*.ts.net` hosts: agterm exempts the tailnet from App Transport
  Security, so a page served by a machine on the tailnet (plannotator, `--html` pages) loads away from the LAN.
- an agent offloaded on p4linux gets its Mac row again, right after the row that started it. On the
  headless origin `agtermctl zmx attach <host> <id> --beside <row>` asks the Mac presenting that row to
  attach the session, over the presentation stream that Mac already holds, so nothing calls the Mac.
  With no presenter the session waits in the picker, as before.

### Changed

- every agent on p4linux now runs in a session of its headless server. The old rows, a mosh attach of a
  zmx daemon on p4linux, were moved in with their conversations (agterm-agents `agterm-zmx-park migrate`
  and `agterm-headless-switch-rows`), and agterm-agents' `agtermctl` shim is removed: on the Linux host
  `agtermctl` is the server's own CLI. A new agent there is made with `agtermctl zmx new <host>`.
- the fork's own zmx pane wrapping is gone; upstream's is used instead. Upstream shipped native zmx
  wrapping of its own between `82d6f17` and `c8860a9`, and carrying both was not possible — the two
  implementations own the same seam in the surface factory and collide on three file names. Upstream's
  is the larger feature: it bundles and signs a pinned `zmx`, adds a Restore mode setting
  (`Fresh shells` / `Re-run commands` / `Live sessions`), replays commands into daemons recreated after a
  reboot, and exposes `agtermctl zmx list|prune|kill` plus `restore.mode` over the control socket.
  ⚠️ Three things change for anyone who used the fork's version. Wrapping now happens only in
  `Live sessions` restore mode, not for every pane. Daemons are named `agterm-<hex12>` from a per-pane
  identity, not `<session-uuid>-left|right`, so daemons detached under the old build are orphaned once.
  They live in a private `ZMX_DIR` (`/tmp/agterm-zmx-<hash of the state directory>`), so a plain shell,
  a mosh session or `agterm-zmx pick` reaches them only after exporting that directory —
  `agtermctl zmx list --json` names every daemon with its window, workspace, session and pane.
- `session new --keep-shell-open` is removed with the wrapper that implemented it. In `Live sessions`
  mode a fresh pane's command is typed into the daemon's login shell already, which is what the flag
  asked for; in the other two modes there is no shell to keep open.

### New Features

- `agtermctl session status <state> --note "<text>"` attaches a one-line reason to an agent status, so a
  row can say why it is blocked. It reads back as `statusNote` in `tree --json` and as `note` on the
  `status` event, on local rows and on rows mirrored from a headless origin. The next status set without
  it clears it; a change of the note alone does not move `statusChangedAt`.
- a bare file name printed in any pane is clickable: Shift+Cmd+click `links.conf` or `README.md:12` and it
  opens like a path with a directory. It is looked up in the pane's directory and repository first, then in
  the repositories open in other agterm rows, then in zoxide's most-used ones; several matches in one place
  open a chooser. Needs the same `links.conf` include as forge references.
- forge references printed in any pane are clickable. Shift+Cmd+click `!482`, `#12`, a commit hash such as
  `c865bc6c`, or `group/proj!12`, `group/proj#34` and `owner/repo@c865bc6c`: the MR, PR or issue opens over
  that pane, resolved against the pane's checkout and its `origin` on GitLab or GitHub. A commit always opens
  a plannotator review of its diff, from the local clone or fetched from the forge. GitLab issue, commit,
  pipeline and job URLs and GitHub pull request, issue and commit URLs open too: a pipeline as a job table per
  stage, a job as its log tail. A short ref in a remote pane is not resolved and says so in a HUD. Needs
  `agterm-open-link` from agterm-agents, `glab` and `gh` (logged in), `agterm-plannotate`, and one line in
  `ghostty.conf`: `config-file = ~/dev/agterm-agents/share/agterm-open-link/links.conf`
- a Jira key or a GitLab merge request URL printed in any pane is clickable. Shift+Cmd+click `MGNLPN-823` or
  an MR link and the issue or MR opens over that pane: summary, status, description and comments, in a
  terminal view by default, or as a rendered page or in the browser, chosen per kind in
  `~/.config/agterm/open-link.conf`. Every other web link opens the browser as before. Needs
  `agterm-open-link` from agterm-agents on `~/.local/bin`, `acli` and `glab` (logged in), `revdiffm` or
  `glow` for the terminal view, `cmark-gfm` for the page view, and a `link` rule in `ghostty.conf` for Jira keys
- a file path printed in any pane is clickable. Shift+Cmd+click `docs/plans/x.md` or `src/a.swift:12` and
  the file opens over that pane, markdown in plannotator and code in revdiff. The path is found even when
  it is relative to another directory: the pane's, the git root, the main checkout of a worktree, a
  matching suffix in the repo, then Spotlight. Several candidates open a picker; none shows a HUD that
  hides itself. A path in a pane running on p4linux opens the p4linux file, with the viewer running
  there. Needs `agterm-open-path` from agterm-agents on `~/.local/bin` on both machines
- `agterm-headless`, a server for a Linux host with no GUI, answers the real `agtermctl` over its own
  control socket. It serves `tree`, `window list`, `events read`, `version`, `zmx tree`, `zmx list`,
  `zmx present`, `zmx kill`, `notify`, `session new`, `session close`, `session rename`, `session split`,
  `session split close`, `session swap`, `session text`, `session hud open|update|close`, `ask`,
  `ask result`, `ask cancel`, `session status`, `context`, `seen` and `mark`,
  and refuses every other command with a reason that names it (no windows or UI, no terminal surface, a
  Mac feature, or a later phase). Each pane it creates, split panes included, runs in its own zmx daemon
  under the user's login shell, with its own `AGTERM_*` environment. Closing a session kills its daemons,
  and a pane whose daemon ends from outside closes within seconds. Every zmx call has a 5-second deadline,
  so a hung zmx no longer hangs the server. `scripts/headless/install.sh` builds and installs it with its
  own zmx and runs it as a systemd user service that restarts without ending any session;
  `scripts/headless/check-version.sh` says whether each Mac can follow it. A HUD or a terminal ask opened
  there appears on the Mac viewing that session; an ask opened with no Mac viewing waits and appears when
  one connects. In progress; Linux only.
- `agtermctl session type` works in a session on the Linux origin, written into its zmx daemon with `zmx type`, so room
  delivery and the compact tools reach it even when no Mac is attached.
- in a session on the Linux origin, `agtermctl pick`, `session flag`, `session focus`, `session search`,
  bookmarks, `session overlay open --url` and the other commands that need a window now run on the Mac
  presenting that session instead of being refused. They name the session with
  `--target "$AGTERM_SESSION_ID"`, which `pick` does by itself, and fail with `no Mac is presenting this
  session` when no Mac is.
- a program overlay opened in a session on the Linux origin (`session overlay open <command>`, so revdiff and
  `agterm-open-at` too) shows on the Mac presenting that session while the program runs on Linux, in the
  session's directory and environment; `result` and `--block` report its exit code. The Linux host's
  `agtermctl` must reach the server: its own CLI, which agterm-agents links in.
- when the Mac presenting a remote session disconnects, another Mac viewing it now takes over as
  presenter, and an ask shown on the first moves to it with its id and pane.
- `agtermctl zmx new <host> [--name] [--command] [--cwd] [--window]` creates a session on another
  machine's origin and attaches it here in one step. A split opened on the origin while you watch now
  appears on the Mac instead of needing the row closed and attached again. The Mac whose pane takes the
  lead also takes the presenter role, so asks, HUDs and overlays follow the Mac you are typing on.
- opening a remote row on the Mac now clears its unseen count and an auto-reset status on the origin
  too, so a reattach, a second Mac or a server restart no longer shows them again.
- remote rows survive a relaunch: each comes back in its window, workspace and place, in every restore
  mode. A row whose connection dropped says "Disconnected from <host>, retrying" and reattaches by itself
  within 30 seconds of the host answering; one whose session ended there says "Ended on <host>. Close the
  row to remove it". `tree` reads this back as `remoteState`.

- a pane pinned with `--keep-shell-open` now starts ONE login shell instead of two. The command is typed
  into the login shell zmx spawns for the session rather than wrapped in another `zsh -lc` that has to
  `exec` a third. Nothing is resident either way, but the saved profile load is paid per pane at surface
  creation, and after a reboot every parked row pays it at once. A bare command name also resolves now,
  because it runs on the login PATH. ⚠️ Behaviour change: a RESTORED keep-shell-open row no longer re-runs
  its command — it comes back at a prompt. That is deliberate. Its zmx session is normally still holding
  what was running, and typing there would run the command a second time inside the live program; when the
  session is gone, after a reboot, the row comes back empty instead of spawning a fresh agent. The previous
  form did spawn one: measured on 2026-08-30, 41 of 88 parked rows came back with a new Claude in them,
  7.9 GB resident
- bookmark a turn in an agent conversation and jump back to it. The agent prints a numbered mark at the
  start of each turn, `session bookmark add` records that number plus the prompt text, and
  `session bookmark go` searches the pane for the mark. `session.search` is the only thing that moves a
  pane's viewport and it matches visible text, so a bookmark stores something findable rather than a
  position — a number being unique where a prompt-text search is not. The agent has to be the one printing
  it: every layer that owns a screen repaints it from its own buffer, so a mark injected into a pty from
  outside is wiped before the next frame and never reaches scrollback. `session mark` therefore just
  counts, and the hook hands the number to the agent to echo. Browsing is an overlay running fzf over
  `bookmark list --all`, not app UI. A bookmark whose mark has left scrollback still lists and shows its
  prompt; only the jump is lost
- an attention-counts pill beside the other chrome pills: how many sessions are blocked, working and
  finished, plus the current session's unread count, each a distinct glyph in its configured status
  colour. It answers what the title-bar bell cannot — how much, and of what kind — and appears
  bottom-right over the terminal exactly when the sidebar is not on screen. A zero category draws nothing
  and a quiet window draws no pill. The unseen segment is gated on the notification-badge setting, like
  the sidebar and Dock badges; the status segments are not. Informational, never clickable
- a cross-agent message id printed in any pane is clickable. Shift+Cmd+click a `msg-…` id and the parked
  message opens in an overlay over that pane. It rests on a new `link = <action>,<regex>` config key, which
  upstream ghostty declares but cannot parse, so the fork carries its own parser plus an `open:<template>`
  action that turns a match into a URL. The id resolves through agterm's own `agterm-xchat:` scheme, which
  is answered in-process and never handed to the system opener. ⚠️ Shift is required, not optional:
  ghostty disables link hovering while an application has mouse reporting on, and shift is the one escape
  it leaves — this applies to plain URLs in agterm too
- a modal vim-style normal mode with its own `nmap` keybind namespace, entered from a `map <chord>
  normal_mode` line the user writes. Built-in actions fire from keymap leader sequences, an `nmap` target
  may name a custom command, and a line may end in an optional `insert` or `normal` mode word that decides
  whether firing it leaves the mode. Esc leaves the mode and hands an Escape keypress down to the pane, so
  vim or a shell in vi-mode enters its own normal mode from the same press
- the mode yields the keyboard to a program overlay that appears under the user and takes it back when the
  overlay quits, while walking onto a session whose overlay is already running keeps the keys, so `j`/`k`
  carry past it
- `new_session_in_workspace` opens a picker of the workspaces and creates the new session in the one you
  choose, selected and focused. Typing a name no workspace has offers a `Create workspace "<name>"` row
  below any workspaces still matching. It ships keyless: bind it with `nmap space>n>w
  new_session_in_workspace` or a `map` line
- panes are wrapped through zmx, so a pane's shell survives the app and can be reattached. Session keys are
  derived per pane, orphaned daemons are reaped at launch, a wrapped pane's foreground process resolves
  past the zmx client, and `session new --keep-shell-open` leaves the row at a prompt after its command
  exits instead of losing its only process
- an overlay opens on the machine the user is actually watching from, so an overlay fired on the
  workstation appears on the laptop that is mirroring it
- a recency dwell threshold: a session joins the Ctrl-Tab jump-back order only once you have stayed on it
  past the threshold, or typed in it, so walking through the sidebar no longer buries the session you were
  actually working in. An absent setting means 20 seconds, not zero, and `immediate` restores the old
  behaviour for anyone who dislikes it
- hidden surfaces release their GPU resources, opt-in, with unrealize debounced and surfaces born hidden
  covered
- `zmx attach` takes `--transport ssh|mosh`, `--mosh-server PATH` and `--mosh PATH`, so a remote
  session can attach over mosh and survive laptop sleep and roaming while ssh stays the default.
  `--mosh-server` names the far-side `mosh-server`; it is optional, and omitted the far side uses its own
  lookup, but a Homebrew one needs it, because mosh's ssh bootstrap is a non-login shell and
  `/opt/homebrew/bin` is off its PATH. `--mosh` names the local mosh binary for an install outside
  `/opt/homebrew/bin`, `/usr/local/bin` and `/usr/bin`; agterm probes those three itself, so the attach
  works in a GUI-launched pane whose PATH lacks `/opt/homebrew/bin` too. Both are refused without
  `--transport mosh` rather than silently ignored. ⚠️ Under mosh the exit line's status is mosh-client's,
  not the guard's, so `disconnected, exit 0` after a vanished daemon is expected there
- `session split on --command <cmd> [--wait]` runs a command in a fresh split in the same step, as
  `session new --command` does, so a scripted remote row needs no second type call. `on` must be spelled
  out, because the mode default is `toggle`. An existing split, hidden or shown, is refused with
  `split already running; session split close first`, and the command persists in the snapshot and
  re-runs on restore in Re-run commands mode. ⚠️ `--wait` adds no hold on a local row in Live sessions
  mode: the zmx-wrapped split runs the command and falls through to a login shell; only
  ordinary/fallback and remote-host sessions hold

### Improved

- `zmx list` names the socket directory the daemons live in, both in the plain listing's header and as
  `socketDirectory` in `--json`. A script attaching from outside the app exports that value as `ZMX_DIR`
  instead of reimplementing the hash of the state directory, and it reads the directory the app is
  actually using rather than one it guessed
- `tree` reports `sessionRecency`, the window's jump-back list with the active session dropped and the
  visible navigation scope applied
- `keymap list` reports the `nmap` binds in their own section, each carrying the mode word only when that
  word changes the outcome, and the cheat sheet shows it too
- the chrome pills moved from the title bar to the sidebar footer, and stay visible while terminal zoom
  hides the sidebar

### Fixed

- normal mode yields the keyboard to an HTML or URL overlay the way it does to a program overlay, so its
  bare-key binds no longer take keys meant for the page. Upstream's new page overlays stopped counting as
  a program overlay, which the yield asked.
- `session overlay open --pane` no longer loses runs to an empty command (3 of 10 measured). A pane
  overlay host SwiftUI mounted after the previous overlay closed built a surface running `""`, which exited
  0 and closed the next overlay on that pane before its program started, so `overlay result --pane`
  reported `exit 0` for a command that never ran. Each open now gets its own host generation, a pane with
  no overlay builds no program, and a surface left in an empty slot is freed on the next open or close.
- shells in agterm can reach the local network again after a rebuild. `make deploy` now signs the app,
  `agterm-session-host`, `agtermctl` and `zmx` with a local self-signed certificate and fixed identifiers,
  so the Local Network permission is not lost on every build. Without the certificate the build is
  ad-hoc signed as before; `.claude/rules/release.md` has the one-time setup.
- `tree` and `window list` no longer stall the app for 3 seconds per call once four Live daemons exist.
  `ZmxClient.run` read the child's output only after it exited; zmx writes the listing row by row, so the
  pipe never grows past its initial 512 bytes, zmx blocked on write, the app blocked on exit, and every call
  ended in the timeout with the Live leader snapshot dropped. Each pipe is now drained on its own thread
  while waiting, the fds are close-on-exec so a surface command libghostty spawns meanwhile cannot inherit
  a pipe end and hold EOF back for its lifetime (which hung the same call forever), and a listing whose EOF
  still never comes fails instead of coming back short. Upstream code since `d01a774`, on every `tree`
  since `4ec4d4b` (#574); reported as umputun/agterm#623, fix proposed in umputun/agterm#624
