---
worth: later
where: agterm/Control/ControlServer+Forward.swift:runForwarded
added: 2026-12-23
---
# a forwarded --file-drops page keeps the flag on the Mac's own loopback

Upstream's `--file-drops` lets a loopback `--url` page read the contents of files dropped on it. When another Mac
shows such a page without a port forward, `ControlServer+RemotePage` clears the flag, because the address then names
the viewing Mac's own server. The fork's `runForwarded` sends a headless origin's `session.overlay.open --url`
through the ordinary local open and has no such step.

## What happened

Not reproduced; derived from reading `runForwarded`, `ForwardPolicy.route` and `openHtmlOverlay` in the 2026-12-23
upstream merge. On a p4linux row, `session overlay open --url http://localhost:5173/ --js --chromeless --file-drops`
is routed as forwarded, and the Mac opens its own `localhost:5173` with file drops on. It needs a server on that
Mac port and a user who drops a file there.

Likely fix: clear `args.fileDrops` where `runForwarded` sets `resolved`.
