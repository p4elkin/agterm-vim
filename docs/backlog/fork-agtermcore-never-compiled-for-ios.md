---
worth: later
where: agtermCore/Sources/agtermCore/AppStore+Snapshot.swift
added: 2026-12-08
---
# The fork's agtermCore code is never compiled for iOS

Upstream's iPhone app (#1179) builds `agtermCore` for iOS and fences Mac-only code with `#if !os(iOS)`.
`CLAUDE.md` now says a change touching `agtermCore` also passes `make test-ios`, but the daily merge job runs
only `swift test`, `make lint`, `make release` and `make test-app`, and this Mac has no iOS 26.2 platform
installed (`xcodebuild` answers "iOS 26.2 is not installed"). So fork code in `agtermCore` that only builds on
macOS is invisible until someone builds the phone app.

## What happened

In the 2026-12-08 merge upstream wrapped `AppStore+AttachedRestore.swift` in `#if !os(iOS)`, which put the
fork's `wakeRestoredAttachedRow` inside the fence, while the fork's call at the end of `restore(from:)` in
`AppStore+Snapshot.swift` stayed outside it. Git merged both silently; every Mac gate passed. The triage guarded
the call by reading, not by compiling: not reproduced, derived from reading the two files. Other fork
additions to `agtermCore` (sleeping rows, ssh host pools, the Rebased overlay, the headless origin's hooks) were
not checked at all.

To close it: install the iOS platform, run `make test-ios` once on `main`, fix what fails, and decide whether
the merge job runs it as a fifth gate.
