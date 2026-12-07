---
worth: later
where: agtermCore/Sources/AgtermHeadlessKit/HeadlessRespawns.swift:replacingWaitingJob
added: 2026-12-07
---
# a waiting respawn job parks under a stale pane after a failed forwarded open

Rare. `Headless.replacingWaitingJob` takes the `--respawn` entry waiting on a slot out of `respawns.lost`, then
awaits the forwarded `--html`, `--url` or `--rebased` open. While the entry is out of the book,
`respawns.swapPanes` (`HeadlessActions.swapSessionPanes`), `promoteRight` and `forget(session:pane:)`
(`Headless.paneExited`) cannot move or drop it. When the open fails, the only guard is the session check, and
`park(entry, session:)` files the entry under `entry.options.pane`, which may now be stale. The take-then-park
pattern comes from `openProgramOverlay`, which is synchronous; here an `await` sits between the two.

## What happened

Not reproduced; derived from reading `replacingWaitingJob` and `OverlayRespawns.movePanes`. Surfaced by revmux
round 4 on the `fix/overlay-job-respawn` branch.

- A reader opened with `--respawn` runs over the right pane of session S. The Mac presenting S goes to sleep. The
  job's ssh hangs up first and the helper cancels, while the hub has not yet dropped the Mac's generation. The
  presenter is still the job's owner, so the job waits in `respawns.lost` under `(S, .right)` for a presenter change.
- `agtermctl session overlay open --html page.html --pane right` arrives. `replacingWaitingJob` takes the entry
  out and forwards the open to the sleeping Mac, which does not answer within the 10 s forwarder deadline.
- During the forward, `agtermctl session swap` runs. `swapPanes` finds nothing for S in `lost`.
- The forward fails. `park` puts the entry back under `.right`, the pane that is now the old left terminal.
- At the next presenter change the reader reopens over the wrong terminal.

The same window gives two other wrong outcomes:

- A primary close promotes right to left. The entry stays on `.right`, the reopen gets `.paneMissing`, and
  `reopen` parks again only on `.notPresented`, so the reader is dropped instead of reopening on the left pane.
  A job from the closed left pane can also land over the promoted pane, which `promoteRight` should have forgotten.
- A split close. The entry is parked on a pane that no longer exists, `holdsOverlayJob` answers
  `overlay still running` for it, and a `--block` result caller keeps waiting. If a new split opens before the
  next presenter change, the old reader reopens on it.

This contradicts `.claude/rules/headless-origin.md`, Program overlays: waiting jobs follow pane changes.

## Why it is rare

All three must line up in one window:

- a forwarded `--html`, `--url` or `--rebased` open on a slot whose `--respawn` job waits for a presenter;
- a presenter that does not answer, so the forward fails, and fails only after a delay;
- a pane swap, a primary close or a split close inside that forward, at most about 10 s.

## What would fix it

Before `await open()`, capture the addressed pane's identity (`paneIdentity` / `splitPaneIdentity`) or a
split/swap generation of the store. After a failed open, remap `entry.options.pane` to wherever that identity
now sits, or drop the entry when it is gone. A wider option keeps the entry in the book with a `suspended` flag:
`reopen` and `take` skip it, while `movePanes` and `forget` still update it.
