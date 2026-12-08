---
paths:
  - "agtermCore/Sources/agterm-headless/**"
  - "agtermCore/Sources/AgtermHeadlessKit/**"
  - "agtermCore/Tests/AgtermHeadlessKitTests/**"
  - "scripts/headless/**"
---

## Headless origin

The Linux server that acts as a remote origin: `docs/plans/20260929-headless-origin-spec.md` owns the design.

## Module boundary

`AgtermHeadlessKit` owns `HeadlessConfig`, `DaemonSurface`, the `Headless` model, `HeadlessActions`,
`HeadlessCatalog` and the zmx runner.
Its target and tests compile on both platforms; configuration takes an injected environment and uses
`ControlResolve.socketPath` for the control socket.
The Linux `agtermctl` defaults to that socket, `$HOME/.local/state/agterm-headless/agterm.sock`, so it needs no `--socket`.
The Linux executable owns `Socket.swift`, `Presentation.swift`, and `main.swift`.
`Headless` creates its stream adapter through a factory given its library and presentation hub.
`HeadlessStreams.adopt(session:fd:)` returns nil after taking ownership of the connection, including the
ok reply; a response leaves ownership with the control server.
`PresentationStreams` owns fd writes, active streams, hello deadlines, and heartbeats, and implements
`closeStreams(session:)` for session teardown.

## What the server serves

`ForwardPolicy.kind(of:)` in `agtermCore` is the one allowlist: every `Command` is served, forwarded to the
presenting Mac, routed per request (the overlay family, by `route(_:holdsJob:)`) or refused with a named reason.
Its switch has no `default`, so a new upstream command fails the build until it is classified.
`HeadlessCatalog.support(for:)` maps it, and `HeadlessCatalog.refusal` spells the one refusal text,
`<cmd> is not available on a headless origin: <reason>`.
`HeadlessActions` is the `ControlActions` conformer. Refused methods answer with the catalog's text, and
`respond(to:)` routes by the policy before the dispatcher and fills the dispatcher's nil answers
(`debug.appearance`) from the catalog.
`session.search` and `session.bookmark.go` share `searchSession`; only `respond(to:)` sees which one it was.
The socket server calls `HeadlessActions.serve` for every request. `serve` is the executable's only mode;
clients are the real `agtermctl`. `scripts/headless/smoke.sh` drives a throwaway server with it.
For an ok `zmx.present`, `serve` hands the connection to `adoptPresentation`, which revalidates the session;
nil means the stream adapter owns the connection and wrote the ok reply itself.
`version` and `tree` report `headless` plus the commit in a `BUILD` file next to the installed binary.
`version` also sets the result's `headless: true`: upstream's `agtermctl pick` binds an untargeted pick to
`$AGTERM_SESSION_ID` only when the server says so, and that target is what forwards it to the presenting Mac.

## Forwarding to the presenting Mac

`HeadlessForwarder` sends a forwarded request to the session's presenter as `control.forward` and waits 10 seconds
for `control.forwarded`; the frames are in [[control-api]]'s Remote sessions.
- It is refused, as `<cmd> cannot be forwarded: <reason>`, without a `--target` naming one of this origin's sessions by
  full id (`active` or a prefix does not count), with no presenter, with a presenter whose hello lacked `forward`, or
  over the frame limit. A command in `PresentationHub.forwardKinds` also needs its kind in the hello: an older Mac's
  closed `Command` cannot decode it and would drop the whole link, so it is refused as
  `the presenting Mac is too old for it`. The map starts with `session.overlay.send`;
  `session.overlay.draft` predates it and is forwarded on `forward` alone.
  The presenter leaving answers `the presenting Mac left`.
- A presenter silent past the deadline is dropped as stale (`PresentationHub.dropPresenter`), so the role passes to
  the next presenter-mode viewer, and a new request is sent once more to it. A pick or page poll is not resent: its
  Mac is gone. Without this a laptop that took the role in a dark wake held it until the 30-second stale timeout.
- It drops `window` and sends the full id; the Mac runs it on the one row bound to that session, so a flag or a
  focus lands on the presenting Mac's row only.
- A forwarded `pick.open` or `--url` open records its pick or page id with that presenter, and the polls go there.
  Once that presenter is gone a pick poll answers `cancelled` and a page poll `dismissed`. A pick id no Mac opened
  answers `unknown pick: <id>`. Closing the session forgets its ids.
- `--html` never travels as is: the server serves the page and forwards a `--url` open (see `--html` pages).
- `zmx attach --beside ROW` is the one forwarded create: the Mac presenting ROW attaches the named origin session
  right after that row, unselected, from the row's own host, and answers with the origin's id.
  A plain `zmx.attach` stays refused. This is how a session made on p4linux (an offload) gets a Mac row with no
  call to the Mac; with no presenter it waits in the picker as before. `ControlServer.attachBeside` is the Mac half.

## `--html` pages

`HeadlessActions.respond(to:)` takes a `session.overlay.open --html` before routing: `Headless.servePage`
publishes the file's folder (or `--cwd`) in `HeadlessPages` under a random token, checked with the Mac's own
`HtmlOverlay.grantError`, and the request is forwarded with `url` set and `html`, `cwd` and `chromeless` cleared.
`ForwardPolicy` still refuses a raw `--html` open, which is the Mac's re-check of a forwarded request.
- `PageServer` binds `AGTERM_HEADLESS_PAGE_HOST`'s IPv4 address on `AGTERM_HEADLESS_PAGE_PORT` (19510), so a
  Tailscale name listens on the tailnet only. It starts on the first `--html` open and retries a failed bind on
  the next one, so a server started before Tailscale still serves.
- A request path resolves with symlinks and must stay inside the token's root by whole components;
  `Cache-Control: no-store` makes reload re-read the file.
- A failed forward and a closed session unpublish; at most 64 tokens, oldest dropped.
- No page host: refused as `an --html page needs AGTERM_HEADLESS_PAGE_HOST`. `install.sh` seeds it in
  `~/.config/agterm-headless/env`, the unit's `EnvironmentFile`, and never replaces a written value.
- A served page is a `--url` page on the Mac: no theme defaults, no `--chromeless`, and no `agterm` bridge.
- In place of the bridge's submit, the page posts to its own token: `POST /<token>/.agterm/submit` with the value as
  its body (`PageServer.post`). The forwarded open's `pageID` is bound to the token first; before that, or for an
  unknown token, the answer is 404, and a second submit 409.
  The body is at most 4 MiB (413); no `Content-Length` is an empty body, any `Transfer-Encoding` is 411, and one
  request has 30 s to arrive.
- The page then closes itself with `window.close()`, which ends a `--js` page's overlay on the Mac as `dismissed`;
  the origin never closes it, since a pane address can name another overlay after a swap or a presenter change.
  Cancel posts an empty draft, then `window.close()`; it stays open when that post fails while a draft may be kept
  (an earlier post landed, or the failure is not a 4xx). webrev's `shared.js` is the one client, and it always
  opens with `--js`.
- A submit is kept in `HeadlessPages` by page id, apart from the tokens: a closed session or an evicted token keeps
  it, at most 64 with the oldest dropped. It answers `overlay result --page` here before any forward, so the
  Mac's `dismissed` never reaches the caller. The token limit drops submitted pages before open ones.
- `POST /<token>/.agterm/draft` keeps what the page has typed so far, replaced by each post and dropped by an empty
  one or the submit (409 after it). The Mac never sees it, so a `dismissed` the forward answers for that page is
  given the draft as its `value` here (`HeadlessActions.withPageValues`). On a Mac row the same draft is
  `session.overlay.draft` (`HtmlPageOutcomes.draft`), which `settle` carries across Macs. A submit that lands while
  the poll is forwarded answers `submitted` there too.
- `POST /<token>/.agterm/send` keeps the page's last notes snapshot (an empty one counts) and counts the sends, with
  the draft's answers: 204, 404 unknown or unbound, 409 after the submit. They live on the token's entry, so the
  submit, `forget` and eviction drop them with the page, as does any result answer that is not `pending`. A `pending`
  the forward answers for that page gains `sent` and `sends` here (`withPageValues`), unless the Mac's answer already
  carries sends; a submit that lands while that poll is forwarded answers `submitted`. On a Mac row it is
  `session.overlay.send` (`HtmlPageOutcomes.send`).
- `session.overlay.push --page` is served here (`ForwardPolicy` `.served`): it queues the message in the `PageInbox` on
  the page's `HeadlessPages` entry, with `HtmlPageOutcomes`' caps, and answers `pageID` and `seq`. A page this origin
  does not serve answers `no such page`; nothing is forwarded, since webrev on a headless row only pushes to a page
  it serves. The inbox goes with the entry on `forget(token:)`, `forget(session:)` and eviction, and with the submit.
  `HeadlessActions.respond` ends the page (`HeadlessPages.markEnded`) whenever a `result --page` answer is not
  `pending`, the one it answers from `submittedValue` and a forwarded one alike, which drops its sends and its inbox;
  a later push or pull answers `no such page`. `HeadlessForwarder` is not the place: its own `ended` flag never
  reaches the page table. The token limit drops submitted and ended pages before open ones.
- Gap: nothing else tells the origin that the Mac closed a served page. The Mac shows it as a local `--url` page:
  `overlayClosed` reports program overlay jobs only, and `pageClosed` (`replicaPageReleased`) only pages offered by
  `pageRequest`, which a headless origin never sends. So a page closed on the Mac takes pushes and answers its pull
  route until a `result --page` poll sees it end, its session closes, or eviction drops it.
- `GET /<token>/.agterm/pull?after=N` answers the page's inbox after N (0 when absent) with 200 and the
  `session.overlay.pull` JSON, `{"pageInbox": {...}}`; 400 for a bad `after`, 404 for an unknown, unbound or ended
  token. It is matched before `HeadlessPages.file(forPath:)`, so a file at `.agterm/pull` in the served folder is
  never served. `agtermctl session overlay pull --page <id>` is the read-back for a push on a headless row: `pull` is
  `.served`, and `HeadlessActions.pullHtmlPage` reads `HeadlessPages`. The origin records no pane for a served page,
  and the Mac shows it as a `--url` page, which has no bridge and so no inbox there, so a slot-addressed pull is
  neither forwarded nor guessed: it is refused as `session.overlay.pull on a headless row reads a served page by id: pull --page <id>`.
- The page is plain http, which ATS blocks for a Tailscale name or a `100.x` address: `NSAllowsLocalNetworking`
  covers only unqualified names, `.local` and private IP literals. `agterm/Info.plist` therefore exempts `ts.net`
  and its subdomains (`NSExceptionAllowsInsecureHTTPLoads`); a page host outside `ts.net` fails to load.
  Design: `docs/plans/20261004-headless-html-pages-spec.md`.

## Program overlays

A program overlay takes the Mac origin's job path ([[control-api]], Remote sessions) with this server as the origin.
- The open books a job through `openRemoteOverlay(requireFollower: false)`: no pane here ever reports a lead, so
  the follower check would refuse every open. With no presenter it is refused at once.
- The launch context is the session's environment with no pane, since the program covers no daemon, plus
  `AGTERM_STATE_DIR`, `SHELL` and the server's `LANG`/`LC_*`: the helper's ssh login has no locale, and without
  one revdiff draws its UTF-8 as raw bytes.
  The cwd is an absolute `--cwd`, else the session's `effectiveCwd`, else `$HOME`; a relative `--cwd` is refused,
  having nothing on this origin to resolve against.
- The presenter runs `ssh -tt <origin> agtermctl session overlay run-job <job>`. `RemoteSession.runJobCommand`
  passes `-o ControlMaster=no -o ControlPath=none`, one connection per job: a shared multiplexed connection was
  measured refusing new channels with `Session open refused by peer`.
- On p4linux that `agtermctl` is the server's own CLI (agterm-agents links it there), and with no socket named
  it talks to the local server.
- `serve` hands an ok claim's connection to `HeadlessStreams.adoptJob`, which writes the reply; `OverlayJobLink`
  sends the launch context first, then a cancel that arrived before the adoption (`pendingJobCancels`).
  The helper gives the program the ssh terminal with `posix_spawn_file_actions_addtcsetpgrp_np` (glibc 2.35+).
- 30 seconds from open to claim and 10 from claim to `started`; a miss ends the job and frees the slot (a claimed
  job's helper is also sent a cancel), as do a rejection and a helper leaving without an outcome.
  A lost or changed presenter cancels an unclaimed job only: a claimed or running one keeps its slot until its
  helper reports, as [[control-api]]'s Remote sessions specifies. `result`, `close` and `resize`
  are answered here, `result` by the Mac's remote-branch rules.
- `--respawn` (`OverlayRespawns`, `HeadlessRespawns.swift`): a job that ends `canceled` or `unknown` opens again with
  the same options for the next presenter, unless the presenter it was handed to reported `overlayClosed` for it,
  in either order. That report is the only thing telling a close on the Mac from a lost link: a sleeping Mac's
  generation goes stale and its reconnect gets a new one, so its surface's late close never matches the owner.
  While the owner still presents, a cancelled job waits for a presenter change (`onPresenterChanged`), since that
  owner's close may still be on its way. A job ending under a newer presenter opens again on its own slot only.
  A presenter change closes every slot on the departing presenter (`onPresenterWillChange`), each close sent to it
  by generation, since one that stalls hands the role on before the loop ends. Every slot, not only its own: a slot
  keeps the generation it was handed to, and a Mac that reconnected under a new one still shows that job and closes
  it by job id. The jobs of the departing generation or of one no longer connected are marked handed on, so on a
  `presenter.take` the old Mac's echoed `overlayClosed` is ignored and the job reopens on the new presenter in either
  frame order. A handed-on job also reopens when its cancel arrives after
  the old presenter took the role back (the taker stalled, left or was taken from), since no close of its own is on
  the way.
  A waiting job counts as held on its slot (`Headless.holdsOverlayJob`): a close or resize there is served, not
  forwarded, and `result` answers `overlay still running`, so `--block` keeps waiting.
  A close on the origin forgets the slot, a waiting job included. Any later open there replaces the waiting job: it
  is taken out before the request goes out, since a presenter that request stalls hands the role on and the next one
  would reopen it, and put back only when the open fails. A program open does this in `openProgramOverlay`; an
  `--html`, `--url` or `--rebased` open in `Headless.replacingWaitingJob`, around the forward. A pane swap or close
  during that forward does not move the taken job, so a failed open parks it under its old pane (rare;
  `docs/backlog/waiting-respawn-job-parks-under-stale-pane-after-forward.md`).
  A program's own exit or a launch failure ends it.
  A job's ssh killed under a live stream reports its close, so it does not reopen.
  Pane changes follow `remoteOverlays`: a split close forgets the right pane's job, a primary close forgets the left
  one and moves the right one left, a swap swaps them, and a session closing (`Headless.dropSession`) drops all.
  An open whose request drops a stalled presenter ends the job before it is armed, so the arm re-reads it. A reopen
  that finds no presenter waits again (`park`): this origin's store is not `headless`, so `openRemoteOverlay`
  answers `.notPresented` with no viewer instead of holding an unpresented job; an earlier reopen in the same pass
  that stalls the only presenter gets there.
  Read-back: the tree's `remoteOverlays` node shows a respawned job like any other, with a new `job`; a job waiting
  for a presenter shows no node, and nothing marks an open as `--respawn`, since it changes only what a lost link
  does later.

## The zmx runner

`ProcessZmxRunner` spawns zmx with `posix_spawn` and reaps it with `waitpid` on a background thread.
corelibs `Process` on Linux reports termination only once every descendant holding its inherited
descriptors has exited, and `zmx run` leaves a daemon behind, so no deadline could hold with it.
The core is synchronous (a semaphore deadline, SIGTERM, SIGKILL after 0.25 s) and never awaits a task, so it
is safe from the main actor. Reaping, the output drain and `runInBackground` each use a dedicated `Thread`, never the global pool
(`DispatchQueue.global()`, `DispatchIO`): it does not grow while its workers block, and under the Mac's parallel
`swift test` a starved reaper or read handler turned every call into a timeout.
Every call has a 5-second deadline. Output drains on one thread per call polling both pipes, with a cancel
flag checked every 50 ms, so a descendant holding a pipe cannot hold the call either.
The child gets an empty signal mask and default dispositions: the caller may be a dispatch worker, which
blocks most signals, and a daemon inheriting that mask survives `zmx kill`.
⚠️ A served command whose `ControlActions` method is synchronous runs zmx on the main actor: a hung zmx
delays every other request through its timeout and, for a failed create, the cleanup kill.
Only `zmx.tree` (async), `session.type` and `DaemonWatcher`'s listing run zmx off it.

`session.type` writes into the pane's daemon with `zmx type` on stdin, paced like the Mac's `coveredType`, one
lane per daemon, and is never retried: the daemon may have queued input before failing. It is served, not
forwarded to a Mac, because a session viewed only on a closed laptop, or made on p4linux and not attached yet,
has no presenter while room delivery and the compact tools still type into it.
Typed text clears a pane's `blocked` or `completed` status by `statusReset` in `<state dir>/settings.json`
(`Headless.settings`), read on every call so an edit applies to the next one. A presenter's `status.clear` and
`status.seen` frames follow the same `statusReset` and `badgeReset`, as agterm-server's do, except that a typed
`status.clear` carrying `reset` (the presenting Mac's own Status reset) is applied by that instead
(`applyPresenterClear`). Those are the only keys the server reads there, and a missing or unreadable file means
`firstKey`. No other Mac setting reaches this server.

## The pane environment

`session.new` builds the daemon's environment with `SurfaceEnvironment.session` for the new session, plus
`AGTERM_STATE_DIR` and `SHELL` from the password database (`/bin/sh` when absent or empty).
zmx starts `$SHELL` as a login shell and types `sh -c <command>` into it, so no `-lc` wrapper is needed.
An omitted `--cwd` defaults to home; a relative path resolves against the server's working directory.
An explicit cwd must be an existing directory and contain no terminal controls; refusal precedes model creation.
The resolved path is both the stored cwd and the runner's working directory.
Without `--command`, send `run <daemon> -d sh -c true`: the patched zmx leaves its login shell at a prompt.
The list's `ended`/`exit_code` fields describe the typed task, not the daemon's lifetime.
The runner drops every inherited `AGTERM_*` key and `AGTERMCTL` before adding the call's own: the server may
itself run inside a remote pane, and a daemon carrying that pane's `AGTERM_SESSION_ID` reports to the
wrong session.

## Session lifecycle

Every pane is one zmx daemon, named `ZmxSupport.daemonName(for:)` from its pane identity.
`session.close` kills every pane's daemon, then closes the session whatever the kills answered, persists,
and ends its presentation streams (`closeStreams(session:)`).
`zmx.kill` kills one pane's daemon and closes that pane through `paneExited`; a failed kill changes nothing.
A viewer's `rename` frame reaches `hub.onRename`, which runs `AppStore.renameFromViewer` and persists on a
change; an unchanged name is still published, since the sender waits for that echo.
`Headless.paneExited` is the one path for a pane whose daemon ended: the split closes, a primary with a
split promotes the split, a lone primary closes the session.

`DaemonWatcher` runs `zmx list` every 5 seconds on a background thread and calls `paneExited`.
A pane counts as gone only once the watcher has listed its daemon and then stops listing it.
A daemon never listed may still be coming (a park replay restores after the server starts, and `zmx run`
returns before the listing shows it), so an unlisted pane waits `startupGrace` (10 minutes) from the
server's start, or from when the watcher first saw a pane created later.
The split is checked first, so a session losing both panes in one listing closes instead of promoting a
dead split. A failed or unparsable listing changes nothing.

## Split panes

A new split daemon is spawned before its layout is published; its preassigned identity must survive
`setSplitVisibility`, or the viewer would attach to a different daemon.
Left and right spawns share `Headless.paneEnvironment`; right uses its own stable pane token.
`session.split off` hides the split without killing its daemon; showing or transposing it reuses the pane.
A command requires mode `on` and an absent split, including when an existing split is hidden.
`session.split.close` reuses `killPane(.right)` and the watcher's `paneExited` path; a failed kill keeps the pane.
`session.swap` delegates to the store so identities, pane metadata, and the published layout move together.

## Pane text

`session.text` returns `zmx history <daemon>` for the addressed pane: there is no viewport, so the default
and `--all` read the same history. zmx has already dropped escapes and trailing blank rows.
`--lines N` keeps the last N content lines, the Mac surface reader's rule.

## Pane foreground

`tree` and `zmx.tree` report each pane's `foreground`/`foregroundShell`, as the Mac does, from procfs: the
daemon's login shell (its pid from `DaemonWatcher`'s last listing, `Headless.daemonLeaders`), the terminal's
foreground group in its `stat`, that group leader's `cmdline`, or once the leader is gone a member that
`CommandRestore.groupDescentCandidates` picks from a procfs scan.
A tree read never runs zmx itself, so a pane reports nothing until the watcher's first listing after it starts.

## HUDs and asks

A HUD is store state published as `hud` frames: `openHud` gets an empty helper command and file, so nothing
paints or writes a body on the server. `HeadlessActions` owns the auto-hide deadline, as the Mac's
`ControlServer+Hud.swift` does, and `onHudDiscarded` cancels it on every teardown.
The server calls `presentAsk`, never `presentAskRemotely`: it has no local surface, so the lead book's
follower check has nothing to fall back to.
With no presenter, an ask waits in the session slot with no remote owner, registered as a session ask, so
every existing end path (cancel, `session.close`, split close) ends it. It is never drawn on the server.
`Headless.attachAskPresentation` wires the hub:
- `onPresenterChanged` re-offers a waiting or presented ask with `includeWaiting: true`;
- `onPresenterWillChange` dismisses to the old holder, which reaches a live stream only on a take (Phase 6);
- `onPresenterLost` calls `takeAskBack`, never `takeBackRemoteAsk`, so the ask waits again;
- an `ask.rejected` that `isPresentingRemotely` confirms ends it `cancelled` with `presentation-lost`.
`gui` asks are refused: a Mac rejects a GUI replica whenever the row is not on screen, and with one Mac the
ask would wait for a presenter change that never comes. The spec records the decision.

## Mac side: create and follow

`zmx.new` (contract in [[control-api]], "Remote sessions") has 12 consumers:
- core: `Command.zmxNew`, the zmx dispatch group, `dispatchZmxCommand`'s arm with its host and name checks,
  and `ControlActions.createAttachableSession` and `createRemoteSession`, each with a refusing default;
- CLI: `Zmx.New`;
- server: `HeadlessActions.createAttachableSession`, which is `session.new`'s path, and the catalog;
- Mac: `ControlServer.createRemoteSession`, `RemoteSession.newCommand`, the app's fallback switch and
  `waitsOnNetwork`.

`presenter.take` has 11: the frame case, its kind name, decode and encode; `PresenterGrant.transfer`; the
hub's take arm; the client's `takePresenter` and ignore arm; the client's hello arm reading its lead query;
the Mac's `roleChanged` hook (`ControlServer.paneLeadChanged`); the server's will-change dismiss; and the
Mac origin's two callbacks. The hub fires `onPresenterWillChange` while the old holder still holds, so the
dismiss reaches a live stream, which a release never can.

## Mac side: saved rows and row states

The row book, its write rule, the launch and reopen restore and the supervisor are specified in
[[control-api]], "Remote sessions". `remoteState` has 7 consumers: `RemoteRowState` and
`RemotePresentationState.rowState`, `ControlSessionNode.remoteState` and its producer beside `remoteHost`,
the sidebar notice through `RemotePresentationState.rowNotice(host:)`, the supervisor through
`AppStore.setRemoteRowState`, the tree read-back tests, and the bundled skill's session-node list.

## Install, service and versions

`scripts/headless/install.sh` builds both products in release mode and zmx at `setup.sh`'s `ZMX_REV` with every
`scripts/zmx-patches/*.patch`, plus `ghostty/*.patch` on its private ghostty checkout as `setup.sh` does,
for the host's Linux target, and installs them with `BUILD` into
`~/.local/opt/agterm-headless/`. A stamp of revision, target and patch digest skips an unchanged zmx build.
Files land by atomic rename, so a running server never sees a half-written binary.
It installs `agterm-headless.service` as a user unit (the user has `Linger=yes`), starts it when stopped, and
restarts it only when the server binary changed. A server running outside systemd is left alone with a hint.
A daemon the server creates (`createDaemon`, the two `zmx run` sites) starts in a transient scope of its own
through `systemd-run --user --scope --collect` when `main.swift`'s `DaemonPlacement.detect` finds the user manager,
a copy of upstream's `ServerPlacement`. Before 2026-11-20 they stayed in the service's cgroup, so systemd's
memory peak (53 GB) and CPU total were every row's agents, and `memory.peak` never reset while the cgroup never emptied.
The unit still sets `KillMode=process` for daemons from before that and for a `.direct` placement:
the default mode would end those sessions on a restart. A restart loses only presentation streams, which the
Mac reconnects. `Headless.init`'s default runner stays `.direct`, so tests never create a scope on the host.
Park and replay (`agterm-zmx-park --zmx <bin> --zmx-dir <dir>`, in agterm-agents) carry the server's daemons
across a reboot under their original names, keyed to a separate park state per zmx directory.
The replay unit is ordered `Before=agterm-headless.service`: a restored pane whose daemon is not listed within
`DaemonWatcher.startupGrace` (10 minutes) of the server's start closes, and a slow replay (60 seconds per
`zmx run` at worst) could outrun that. The server therefore starts late at boot, never early.
`scripts/headless/check-version.sh <mac>...` fails when a Mac speaks another presentation version, and only
warns on a different or missing commit: the presentation version is what a stream must agree on.

## Linux test gate

`swift test --no-parallel` from `agtermCore/`, with swiftly's `swift` (Swift 6.2.4).
The Phase 0 baseline passed 4193 tests in 175 suites.

- Over a non-interactive ssh, source `~/.local/share/swiftly/env.sh` and put a real node first on PATH
  (`~/.local/share/mise/installs/node/26/bin`): the mise shim answers `node is not a valid shim` there,
  and every `OpenCodeStatusHookTests` case fails on it (measured 2026-10-03).
- Upstream builds `agtermCore` on Linux itself since #949 (2026-11-09): markdown parses with swift-markdown,
  declared in `Package.swift` under `#if os(Linux)`, and its tests carry their own platform guards. Where a
  fork guard and an upstream one met in the 2026-11-12 merge, upstream's was taken whole.
- An upstream file using `@Observable` or `withObservationTracking` with only `import Foundation` compiles
  on the Mac and fails here: swift-corelibs does not re-export `Observation` (`RemoteReconnect.swift`,
  2026-10-03; `AppStoreAutoFollowTests`, 2026-11-03). Neither does it have `Darwin.exit`; use `Foundation.exit`.
- util-linux `script(1)` takes the command as one `-c` string, not BSD's trailing argv
  (`ZmxReplayScriptTests.runZshInTerminal`).

- Serial, not parallel: `SocketClientTests` captures the process-global `STDOUT_FILENO`, and a test in
  another suite writing to stdout meanwhile lands in its pipe (`runEchoesNewIdForCreateCommand` reads
  `ok\n` extra). `.serialized` orders only its own suite.
- Darwin-only, guarded with `#if canImport(Darwin)`:
  - whole files: `CodexStatusHookTests` (imports Darwin), `SessionInfoMarkupTests` (the session info line
    takes markdown source as literal text on Linux), and `HudHelperTests`, a fork guard upstream does not carry:
    the headless origin has no surface to paint, and on p4linux the spawned `hud.sh` inherits SIGTERM blocked,
    so all 30 tests fail `hud.sh ignored SIGTERM` and the run then hangs (2026-11-20; `49fd0c11` had dropped it);
    `QuitReasonTests` and `HudMarkdownTests` carry upstream's own guards;
  - single tests: the `TerminfoInstallTests` that spawn ssh, infocmp or a login shell (`posix_spawn` is
    `ENOSYS` on Linux by design), `ControlDispatcherHudTests.markdownThatRendersNothingIsNoMessage` and
    four `HudTests` markdown bodies plus the bullet check in `aFramelessPanelIsAsTallAsItsText`
    (the markdown fallback), the `MarkdownPageTests` image-reference tests (`imageReferences` lists
    none on Linux), `StateDirectoryLockTests`' child-descriptor test (`F_GETPATH`), `RemotePresentationStateTests`' two mirrored-info tests (markdown info) and the two markdown cases of
    `ControlDispatcherSessionMetadataTests.sessionInfoRejectionNeverReachesTheHost`,
    `OverlayRedirectSshTests`' abandoned-directory
    sweep (its fixture sets a creation date, which Linux cannot), `SocketClientTests`' two
    held-ownership-lock tests (the `F_GETLK` probe is Darwin-only and answers nil elsewhere), and the two
    `RebasedMirrorCleanupTests` that spell a path through `/private` (a Darwin symlink).
- Sockets on Linux: Glibc has no `SO_NOSIGPIPE`, so every write to the app's socket goes through
  `send(..., MSG_NOSIGNAL)` (`SocketClient.writeAll`, `StreamBridge.sendAll`). A plain `write` there kills
  the CLI with SIGPIPE when the app closes first.
- `RemoteSessionTests`' non-POSIX login shell test runs only where `/bin/tcsh` exists.
