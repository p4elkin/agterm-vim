# What this build adds over upstream agterm

This is a build of [umputun/agterm](https://github.com/umputun/agterm). Everything upstream does, it
still does, and every addition is opt-in — with an untouched `keymap.conf` the key path is byte-for-byte
what upstream ships, and a test pins that
(`ControlKeymapTests.untouchedKeymapProjectsExactlyTheShippedDefaultForEveryAction`).

Forked at `eb29d55`, and kept current by MERGING `upstream/master` in, never by rebasing onto it.
`git log` shows merge commits, so this file, not the log, is the answer to "what does the fork add".

This file is the CATALOG: what the fork has, and where each piece is written up properly. It is not a
changelog — `CHANGELOG-fork.md` holds the release notes, ordered by release and describing deltas. This one
is ordered by feature and describes the current state. ⚠️ When you add a feature to the fork, add a line
here as well as an entry there. The catalog went stale once already: the file said "two separable features"
long after there were nine.

## What's here

One or two lines per feature. Where a section below goes deeper, the entry says so; otherwise the pointer
is the `.claude/rules` file that owns the design.


**Keyboard**

- **Leader sequences for built-in actions** — `map ctrl+space>s toggle_split`. Upstream allows one chord
  per action; this allows a sequence. Detail below, design in `.claude/rules/keymap.md`.
- **A modal normal mode** — the `normal_mode` action and the `nmap` verb, with bare keys, a mode word per
  line, and a pill in the titlebar. Detail below. Ready-to-copy preset in `cookbook/vim-keys/`.
- **`new_session_in_workspace`** — a picker of the workspaces, creating the session in the one you choose,
  with a `Create workspace "<name>"` row for a name none of them has. Ships keyless.
  Section below; design in `.claude/rules/menu-actions.md`.

**Panes and sessions**

- **Rebased in an overlay** — the IntelliJ-platform git client runs inside agterm, docked to the window,
  session-wide or in one split pane, for a live review: commit-range or working-tree diffs, files, and
  `--on-close`. It hides through upstream's overlay hide (⇧⌘J, `session overlay hide|show|toggle`) as well as
  its own toggle; a hidden IDE, session-wide or in a pane, leaves its slot, so a picker or page opens meanwhile. A remote row's repository opens from an ssh-fetched mirror on the Mac.
  With mutagen on the Mac the mirror's working tree and the host's `~/.m2` are synced, so working-tree diffs,
  files and Maven resolution work on a remote row, and `--on-close` runs on the host. Unused remote mirrors are removed after `rebasedMirrorMaxAgeDays`, also on demand (`rebased mirror prune`).
  `.claude/rules/rebased-overlay.md`.
- **IntelliJ IDEA in the same overlay** — choose its bundle in Settings > General > IDE app, then restart.
  Separate product state, with approved standalone settings and plugins seeded once; `.claude/rules/rebased-overlay.md`.
- **"+" creates on a remote host** — Settings ▸ Sessions names a host, and the "+" new-session controls
  create the session there through `zmx new HOST`, in the clicked workspace, dimmed while it runs.
  `zmx new HOST --workspace` places a scripted one. `.claude/rules/settings.md`, `control-api.md`.
- **Overlay redirect** — an overlay opens on the machine you are actually watching from, so one fired on
  the workstation appears on the laptop mirroring it.
  Section below; design in `.claude/rules/overlay-redirect.md`.
- **A recency dwell threshold** — a session only joins the Ctrl-Tab order once you have stayed on it past
  the threshold, or typed in it, so walking past rows no longer buries the real work.
  Section below; design in `.claude/rules/settings.md`.
- **The chrome pills in the sidebar footer** rather than the title bar, staying visible while terminal
  zoom hides the sidebar. Section below.
- **An attention-counts pill** — how many sessions are blocked, working and finished, plus the current
  session's unread count, as one capsule beside the other pills. It answers what the title-bar bell
  cannot: how much, and of what kind. `.claude/rules/notifications.md`.
- **Conversation bookmarks** — mark a turn in an agent conversation and jump back to it. The agent prints
  a numbered mark at each turn start, on instruction from the hook; the bookmark stores the number and the
  prompt, and revisiting searches the pane for the mark. Detail below, `.claude/rules/control-api.md`.

**Remote origin**

- **A headless Linux origin** — `agterm-headless serve` keeps sessions in zmx daemons on a
  Linux host with no GUI and answers the real `agtermctl`: tree, status, notify, the session and split
  lifecycle, HUDs, terminal asks, `session type` (through `zmx type`) and the presentation stream are served, and UI
  mutations and the other terminal-surface actions are
  refused by name. What needs a window (flag, focus, search, `pick`, `--url` pages) is forwarded to the Mac
  presenting the session, by `ForwardPolicy`, and a program overlay runs there under that Mac's overlay.
  An `--html` page is served by the origin itself on its Tailscale name (`AGTERM_HEADLESS_PAGE_HOST`, port 19510)
  and reaches the Mac as a `--url` page (`HeadlessPages`, `PageServer`); `Info.plist` exempts `ts.net` from ATS for it.
  Such a page has no `agterm` bridge, so it submits by a POST to its own token and closes itself, which webrev does.
  `scripts/headless/install.sh` installs it as a systemd user service; each session it creates gets a systemd scope of its own.
  From a Mac, `agtermctl zmx new <host>` creates a session there and attaches it, a split made on the
  origin grows on the Mac once the origin shows it, and the presenter role follows the pane lead
  (`presenter.take`); open work follows upstream's per-pane lead, not the role. A presenter that leaves hands
  the role at once to the oldest Mac still asking for it (`PresentationHub.handOn`).
  On the origin, `agtermctl zmx attach <host> <id> --beside <row>` asks the Mac presenting that row to
  attach the session right after it, which is how a p4linux offload gets its Mac row.
  The origin owns a remote row's name: a rename on either side reaches the other over the stream
  through upstream's `name`, `rename` and `rename.result` frames.
  Remote rows are saved in `RemoteRowBook` (`remote-rows.json`) and come back at launch, with the name the
  row last showed; upstream's window snapshot keeps only the attached rows the book cannot record (pages),
  so no row comes back twice; a supervisor
  reattaches a dropped one and the row says Disconnected or Ended (`remoteState`); a failed presentation
  stream also asks the origin, so a row whose session ended reads Ended even when no pane exits
  ([[control-api]], `RemoteRowSupervisor`).
  `agtermctl zmx attach <host> <id> --parent <row>` attaches a session as a companion of a remote row here,
  which a headless origin's rows cannot get any other way; the parent is saved with the row
  (`.claude/rules/control-api.md`, Remote sessions).
  `session type` clears a status by the `statusReset` in the server's own `settings.json`, read on every call;
  typing on the Mac clears it by the Mac's own Status reset, which the typed `status.clear` carries.
  Since 2026-10-03 every p4linux session is one of these: the old pinned rows were moved in, p4linux's
  `agtermctl` is the server's own CLI, and agterm-agents' `agtermctl` shim is gone.
  Design in `docs/plans/20260929-headless-origin-spec.md`, rules in `.claude/rules/headless-origin.md`.
- **Sleeping remote rows** — a remote row off screen for `remoteSleepAfterMinutes` (30, 0 = never) frees its
  pane terminals and ssh and keeps its row and stream; showing it or a pty command wakes it, `session text` reads
  the host, restored rows start asleep, `session sleep|wake` by hand.
  `.claude/rules/control-api.md`, Sleeping remote rows.
- **Pooled ssh per host** — a remote row's pane attaches, stream, overlay jobs and reconnect probe share agterm's
  own masters, eight channels each (`SshHostPools`). `.claude/rules/control-api.md`, Remote sessions.
- **`--respawn` program overlays** — on the headless origin, `session overlay open COMMAND --respawn` opens again for
  the next presenter when the Mac showing it lost its link (a laptop that slept) or gave up the role; a close or its
  own exit ends it.
  `.claude/rules/headless-origin.md`, Program overlays.
- **Page drafts** — `session overlay draft` keeps what a page has typed so far, and its server's
  `/<token>/.agterm/draft` does the same for a served page; a close then ends the page `dismissed` with that value,
  which webrev hands back as a partial answer. `.claude/rules/headless-origin.md`, `--html` pages.
- **Page send** — `session overlay send` hands agterm a page's notes so far while it stays open, and a served page posts
  to `/<token>/.agterm/send`; `result --page` answers `pending` with `sends` and the last `sent` snapshot.
  `.claude/rules/control-api.md`, `HtmlPageOutcomes`; `.claude/rules/headless-origin.md`, `--html` pages.
- **Page inbox** — `session overlay push --page` queues messages for an open page and `session overlay pull` reads them
  after a seq, by the page's own bridge or `--page`; a served page reads `/<token>/.agterm/pull`. The newest 200 and
  2 MiB are kept until the page ends; sizes are measured JSON-escaped (`PageInbox.measure`). `.claude/rules/control-api.md`, `HtmlPageOutcomes`;
  `.claude/rules/headless-origin.md`, `--html` pages.

**libghostty**

These need `0002-link-config.patch` under `patches/ghostty/`, applied by `scripts/setup.sh` at `GHOSTTY_REV`.
Read `patches/ghostty/README.md` before touching either; when the pin moves, `git apply` fails loudly.

- **Clickable cross-agent message ids** — Shift+Cmd+click a `msg-…` id in any pane and the parked message
  opens in an overlay over it. Needs `0002-link-config.patch`, which implements the `link` config key
  upstream declares but cannot parse. ⚠️ Shift is required and not optional, for plain URLs too — the
  terminal links section of `.claude/rules/libghostty.md` says why.
- **Clickable file paths** — the same chord on a path opens it over the pane, markdown in a webrev page and
  code in revdiff, through `agterm-open-path`; a p4linux pane's path opens on p4linux. A bare name such as
  `links.conf` too, through an `agterm-path:` rule, found in the pane's repo, other rows' repos or zoxide's.
  Same terminal links section.
- **Clickable Jira keys and MR links** — the same chord on a Jira key or a GitLab merge request URL shows
  the item over the pane (a terminal view, a rendered page, or the browser, per kind), through
  `agterm-open-link`; `r` on a merge or pull request opens its diff in the IDE (a Rebased overlay on a local
  checkout, view only). Every other web link still opens the browser. Jira keys need a `link` rule in
  `ghostty.conf`. Same terminal links section.
- **Clickable forge references** — `!482`, `#12`, a commit hash, `group/proj!12` and GitLab issue, commit,
  pipeline and job or GitHub PR, issue and commit URLs open the same way, resolved against the pane's
  checkout; a commit opens its diff in the IDE (a Rebased overlay, against its first parent). Same terminal
  links section.

**Control API and tooling**

- **Diagrams in webrev** — `annotate-document` draws a `mermaid` fence as a diagram, inlining Mermaid only when
  one is present; an unparsable one shows source and error. Detail in `cookbook/annotate-document/README.md`.
- **Local images in webrev** — `webrev.py` embeds the local images a markdown or `--render` page names as `data:` URIs,
  32 MiB together. Limits in `cookbook/annotate-document/README.md`.
- **webrev live review** — `annotate-document`'s `--note-kinds` gives each note an id (`N1`, never reused) and a kind,
  Comment or Ask, as a `<!-- webrev N3 ask -->` first body line; `--on-send CMD` adds Send, which hands agterm the
  notes so far through `session overlay send` while the page stays open, and the waiter pipes each new send to CMD.
  `--inbox CMD` runs CMD every 2 s and pushes each JSON line it prints to the page (`session overlay push`), keeping
  the cursor in `WEBREV_INBOX_AFTER`; the page pulls them into a room panel (`r`) and shows a message naming a note
  (`"note": "N3"`) in a box under it.
  The page's decisions live in `assets/notes.js` (`node --test test_notes.mjs`). Detail in the recipe's `SKILL.md`,
  Live review flags.
- `tree` reports `appSessionRecency` beside `sessionRecency`: the sessions last visited in any open window,
  each with its window, for a recent-session picker that reaches across windows. The list lives in the
  fork-only `AppSessionRecency.swift` and `WindowLibrary+SessionRecency.swift`; no file joins the
  `.claude/fork-merge.md` lists. `.claude/rules/windows.md` and `control-api.md`.
- `tree` reports `sessionRecency`; `keymap list` reports the `nmap` binds in their own section;
  `agtermctl mode on|off|toggle`; `window.list` reports `normalMode`. `.claude/rules/control-api.md`.
- `zmx list` reports `socketDirectory`, the private `ZMX_DIR` the app's own client is using, so an
  outside script exports it instead of recomputing the state-directory hash.
  `.claude/rules/control-api.md`.
- `session split on --command <cmd> [--wait]` seeds a fresh split's command in one step.
  `.claude/rules/control-api.md`.
- `scripts/release.sh` builds on the fork, unsigned and without a Homebrew tap, and publishes a section of
  `CHANGELOG-fork.md` as the release body. `.claude/rules/release.md`.
- `make deploy` signs the app and its helpers with a local self-signed certificate and fixed identifiers,
  so macOS grants such as Local Network survive a rebuild. `.claude/rules/release.md`.

## Leader sequences for built-in actions

Upstream dispatches built-in actions as AppKit menu key equivalents, so each takes exactly one chord
and `map` rejects a sequence. Here `map` also accepts one:

```
map ctrl+space>s toggle_split
map ctrl+opt+a>n new_session
```

- The first chord of a sequence must carry a modifier — a bare first key would be swallowed in the
  terminal.
- A sequence **replaces** the action's menu key equivalent. The macOS menu item then shows no
  shortcut, because `NSMenuItem` holds a single key-equivalent character and cannot render a
  two-step sequence. The action palette and the toolbar tooltips show it as joined glyphs (`⌃␣ S`).
- Reserved monitor chords (`ctrl+tab`, `ctrl+1`, `ctrl+2`) are rejected anywhere in a sequence.
- A bare arrow is allowed after the first chord.

## A modal normal mode

A new keyless built-in action `normal_mode`, and a new verb `nmap` for binds that are live only
while the mode is on. Bare keys are legal there, because nothing reaches the terminal.

```
map ctrl+space normal_mode      # enter; i leaves into insert, Esc leaves into the pane's own normal mode

nmap j next_session
nmap k previous_session
nmap h focus_left_pane
nmap l focus_right_pane
nmap g>g first_session
nmap shift+g last_session
nmap s toggle_scratch insert     # a trailing insert leaves the mode as the bind fires
nmap t quick_terminal insert
nmap space>s toggle_split
nmap space>p>a command_palette

nmap e "Annotate last response"  # a quoted target is a custom command, not a built-in
```

A pill in the titlebar shows the mode is on and the armed prefix while a sequence is half-typed.

A quoted `nmap` target names a `command` line by its name. Resolution runs after the whole file is
read, so the `command` may sit above or below the `nmap` that names it, and a name matching nothing is
a parse diagnostic (`unknown command '<name>'`) on the `nmap` line rather than a key that does nothing.

The mode passes OS key repeats through, so holding `k` skims sessions. A command target does not
inherit that: holding `e` spawns one process and the key stays swallowed.

**A bare Esc never enters the mode, deliberately.** Esc has to keep reaching vim, less, fzf and
shell vi-mode, so entry is an explicit chord. Arming a leader requires consuming the key, and a
consumed Esc could not be un-sent to the pty.

**The two ways out differ.** `i` leaves into insert, and sends nothing. Esc leaves and also sends an
Escape keypress to the focused pane, so vim, shell vi-mode and Claude Code's vim mode land in their own
normal mode from the same press — `i` means insert at both layers, Esc means normal at both. Esc that only
abandons a half-typed sequence keeps the mode and sends nothing, and neither does `agtermctl mode off`.

**A third way out fires by itself.** `new_session`, `new_window`, `new_workspace` and `duplicate_session`
each hand over a brand-new pane, so they take the mode off with them and the new shell is typed into
straight away. Vim's `o` is the same bargain: it opens the line and enters insert. Every other action stays
in the mode, and so does a custom command, which has never had a hand-over of its own. The toggles that
also show a pane — `toggle_split`, `toggle_scratch`, `quick_terminal` — stay, so the second bare press that
closes them again still works.

**A mode word overrides that per line, in either direction.** One optional word at the end of an `nmap`
line, `nmap <chord-or-sequence> <action|"<command name>"> [insert|normal]`. `insert` leaves the mode as the
bind fires and, like the bare exit key it is named after, sends no Escape to the pane. `normal` keeps the
mode on. Say nothing and the action decides, so no keymap written before this had to change. The word works
after both target forms, and an unrecognised one is a diagnostic naming it (`unknown mode '<word>'`) that
skips the line. `map` takes no word: a global chord fires outside the mode, where there is no mode to leave.

That word is what the toggles need. Bound to a bare key alone, `s` wants the second press that closes the
scratch; with a global chord for it as well, `nmap s toggle_scratch insert` hands the keys over instead, and
the choice belongs to the keymap rather than to the action.

`map` and `nmap` are independent namespaces — the same chord may appear in both. Bare `s` and the
sequence `space>s` do not conflict, because they differ on their first chord.

### How it owns the keyboard

Normal mode filters keys in the app-wide `keyDown` monitor that already implements leader chords for
custom commands. It does **not** take first responder. An earlier design that did produced three
consecutive bugs — clicking a pane left the mode stuck on, then session navigation killed the mode,
then opening a palette left its text field unable to type — and was deleted.

Consequences worth knowing:

- A Command chord goes to the global matcher, so ⌘⌃F and a Command-bound custom command still fire; one
  that matches nothing passes through, so ⌘Q can never be swallowed and you cannot be trapped.
- A focused text field passes keys through and ends the mode.
- The mode ends on a click in a pane, on a modal taking the keyboard, and on the window resigning key.
- A program overlay (an editor, vifm, `session.overlay.open`) that APPEARS where you already were yields
  the keyboard instead of ending the mode — keys pass to the overlay and the mode is still on when it
  closes — while walking onto an overlay already running, or entering the mode over one, keeps the keys,
  and a yielded key still reaches `map` binds, ⌘⌃F and `ctrl+space`. A HUD is passive and yields nothing.

## Overlays open on the machine you are watching from

Every overlay goes through one choke point, `agtermctl session overlay open`. When a laptop is
mirroring a workstation session (or the other way round), that choke point now decides which machine
the overlay draws on, instead of always opening wherever the triggering `agtermctl` happened to run.

- Two optional `Session` fields carry the pairing: `mirrorsSession` (which host and session this one
  mirrors) and its counterpart on the other side. Both are absent on every session that predates this.
- `agtermctl session pairing` sets or clears them; `agtermctl overlay-redirect toggle [on|off|toggle]`
  turns the whole behaviour on and off.
- A redirected open answers with `overlayRedirect` in the response and opens nothing locally, so the
  caller knows the overlay went elsewhere.
- The status HUD is a separate command family and deliberately does NOT redirect.

`overlay_redirect_toggle` is a keyless built-in for the same switch. `.claude/rules/overlay-redirect.md`
owns the design.

## The window's jump-back order, readable

`tree --json` gained `sessionRecency`: the window's jump-back targets, session ids most recent first,
with the active session dropped and the visible navigation scope applied. Before this a script had to
infer the order from what it had itself selected.

⚠️ It is NOT the Ctrl-Tab switcher's list and not `dashboard --mru`. The switcher keeps the active
session at index 0; `dashboard --mru` reads the raw list, every workspace and the active session
included. Do not cite the three as matching.

## A dwell before a session joins the recency order

A session used to enter the recency order the moment it was selected, so walking `j`/`k` through the
sidebar reordered the jump-back list into the order you had just walked. A new **Recency dwell**
setting makes a session wait before it counts: `immediate`, 5, 10, 20, 30 or 60 seconds, defaulting to
20 — not to the zero-wait case, because an existing `settings.json` has no key and a threshold that
only worked once configured would never reach anyone.
It has no Settings control: the Agent Status tab is sized to upstream's rows, so set `recencyDwell`
in `settings.json`.

- Typing into a session promotes it immediately, without waiting the dwell out.
- ⚠️ `session select` also records immediately, and it is the ONLY command that does. It names one
  session, which is the request to visit it. Everything that STEPS (`session go`, `workspace select`)
  or moves the selection as a side effect stays dwell-gated.
- Read it back as `recencyDwellMs` on the tree and on each `window list` node, omitted when the
  setting is Immediately. Like `autoFollowMs` it is settings-only: no command sets it, deliberately.

## The mode pills moved to the sidebar footer

NORMAL and OVERLAY left the title bar. They render at the leading edge of the sidebar footer, and float
in the bottom right corner over the terminal whenever the sidebar is not on screen — including while
terminal zoom is hiding it.

No new setting: the pills moved, they were not made configurable. NORMAL shows the armed leader glyphs
while a sequence is half typed; OVERLAY says which machine the next `session overlay open` targets and
appears only while the overlay redirect is on.

## Open a new session in a chosen workspace

A new keyless built-in `new_session_in_workspace` opens a workspace picker and puts the new session in
whichever workspace you choose, instead of always in the current one.

- The picker is a palette mode of its own, listing workspaces in sidebar order.
- Its free-text row creates a workspace and opens the session in it, so a name that matches nothing is
  a create rather than a dead end. The row is offered even when a title matches partially.
- Bound as a single chord, and reachable from `nmap` like any other built-in.

## Move a workspace or sessions to another window

`workspace move --to-window <new|name|id>` and `session move --to-window …` move rows to another window, both
panes still running. Details and limits: `.claude/rules/windows.md`, "Transfer between windows".
Moving a window's last workspace deletes the emptied window, and the destination becomes frontmost.

## An attention-counts pill

The title-bar bell says something needs you, never how much or of what kind — and it is opt-in and off by
default, which is why it is easy to have never seen. The pill carries the counts instead: blocked, active
and completed across the window, plus the current session's unread count, each a distinct glyph tinted by
the configured status colour.

- A category with a count of zero draws nothing, and an entirely quiet window draws no pill at all.
- It rides `chromePills`, so it inherits both render sites and appears bottom-right over the terminal
  exactly when the sidebar is not on screen. Despite how the idea started, nothing goes in the top bar.
- A distinct glyph per category, NOT the sidebar's one configurable `StatusShape`: a lone number has to
  say which category it is without depending on colour.
- Informational, never clickable. `floatingPillsLayer` fills the window and relies on
  `allowsHitTesting(false)`; anything interactive there swallows every click in the window.
- ⚠️ The unseen segment is gated on the notification-badge setting, like the sidebar and Dock badges. The
  three status segments are not, exactly as the sidebar's status glyph is not.
- The bell is untouched, including its default-off setting.

## Conversation bookmarks

Mark a turn in an agent conversation and come back to it later without scrolling.

- `session.search` is the ONLY thing that moves a pane's viewport, and it matches visible text. Nothing
  can read where the viewport sits or scroll to a coordinate, so a bookmark can never store a position —
  only something findable. A number is unique by construction; a prompt-text search is not.
- ⚠️ The AGENT prints the mark. Nothing outside it can: every layer that owns a screen repaints it from
  its own buffer, so bytes injected into a pty are wiped before the next frame and never enter scrollback.
  Measured in a live pane — agterm's surface pty and the inner pty of the zmx wrapper were both invisible.
  The agent's own reply is the only thing here that IS scrollback, which is the trick the `context-canary`
  skill uses too.
- So the hook does the counting and the agent does the writing. `session mark` answers the new number and
  the hook prints `Begin your reply with this line ...` on stdout, which Claude Code injects into the
  prompt context. One turn counter still lives in one place instead of two that have to agree.
- ⚠️ The mark therefore depends on the agent complying each turn. A skipped one costs that turn its jump
  target and nothing else. A deterministic mark would need the app to capture and restore a scrollback
  offset, which no agterm command can do yet.
- A hook cannot write `/dev/tty` at all: it fails with ENXIO, since Claude Code detaches its children from
  the pty. An absolute pty path does work, which is why the app-side write looked right until the repaint
  problem showed up. That write is still there and still lands in a pane with no TUI in it, so it carries
  `AGTERM_PANE_ID` to stay out of the other pane of a split.
- `TurnMark` owns the written line and the search needle together, so the jump cannot break by their
  drifting apart.
- Browsing is deliberately not in the app: `bookmark list --all` emits JSON for an overlay running fzf.
- A bookmark whose mark has left scrollback still lists and still shows its stored prompt. Only the jump
  is lost, and after a restart that is the normal case.

## Control API

- `agtermctl session status <state> --note TEXT` — a one-line reason on the agent status, read back as
  `statusNote` on `tree` and `note` on the `status` event, far rows included. `control-api.md` has the rules.
- A `completed` written without `--auto-reset` is held by its pane like a `blocked`: another pane's
  non-`blocked` write is accepted and counted, and the row keeps the owner's status. `control-api.md` has the rules.
- `agtermctl session mark` and `session bookmark add|list|go|remove` — the bookmarks above.
- `agtermctl mode on|off|toggle` — errors when there is no key window, since a mode no keystroke can
  reach would be a lie.
- `window.list` reports `normalMode` on the window holding it, true-only.
- `tree` reports `named` on every session: whether the row has a custom name. `control-api.md` has the rule.
- `agtermctl keymap list` gained a `normal mode` section listing `nmap` binds. Each row carries `bind`
  plus exactly one of `action` and `command`, and prints a command target as `command "<name>"`.
- A row also carries `mode` when the line's word CHANGES the outcome, and omits it otherwise. So
  `nmap space>n new_session insert` prints no word, `insert` already being that action's default, and a row
  with no word is a bind running on its default rather than a line that got dropped.

## Also here

- `cookbook/vim-keys/` and `cookbook/vim-keys-cheatsheet/` — ready-to-copy presets.
- `patches/ghostty/` — the fork's own libghostty patches, applied by `scripts/setup.sh` on top of the
  pinned upstream rev.
- `CHANGELOG-fork.md` — the fork's release notes. `CHANGELOG.md` stays upstream's, taken whole on merge.
- `ZmxClient.run` drains the child's pipes while waiting for it. Upstream reads only after exit, which
  deadlocks `zmx list` from four daemons on (a 512-byte pipe) and stalls every `tree` call for the 3 s
  timeout. Proposed upstream as umputun/agterm#624; drop once it lands. Tests:
  `testRunDrainsOutputLargerThanThePipeBufferBeforeTheProcessExits`, `testRunGivesUpOnAWriteEndHeldPastTheChildsExit`.
- `.claude/rules/keymap.md`, `control-api.md`, `notifications.md`, `overlay-redirect.md` and
  `.claude/fork-merge.md` document the design and how the fork is kept current.

## Not done

- README and `site/` upstream docs are not updated. They churn hard upstream, and touching them makes
  every merge a conflict.
- Nothing here has gone upstream. The two keyboard features would be two pull requests if they ever did:
  leader sequences alone are a small, self-contained diff, and the mode roughly doubles it. The two
  libghostty patches are additive and upstreamable on their own terms — `patches/ghostty/README.md`
  records the status of each, including why 0001 was never submitted.

Running the UI tests has a constraint of its own; `.claude/rules/ui-tests.md` owns it.
