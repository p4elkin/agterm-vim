---
worth: later
where: agterm/Views/WindowContentView.swift:observedWindowLayers
added: 2026-12-23
---
# the fork's WindowContentView body split duplicates upstream's

The fork splits `body` into `windowLayers` and `observedWindowLayers` to stay inside the type-checker's budget.
Upstream now splits its own `body` with `let layers` and `let observedLayers` (f8398ca0, #1345). Taking upstream's
form would delete the fork's two properties and end this conflict. The fork's `body` carries more modifiers, so
build it with `-Xfrontend -warn-long-function-bodies=500` before choosing.

## What happened

In the 2026-12-23 merge both splits met: two conflict hunks, and git also merged upstream's `let observedLayers =
layers` into `observedWindowLayers` outside any conflict marker, where it would not have compiled.
