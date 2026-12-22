---
worth: later
where: agtermCore/Sources/agtermCore/AppStore+ParkedHiding.swift
added: 2026-12-22
---
# Parked sessions overlap upstream's snooze

The fork's parked mark hides a session's sidebar entry until it is revealed or selected.
Upstream #1274 ships snooze: it hides an entry until a time or until the agent waits, holds its notifications, and lists
the hidden entries in a palette and a title bar button.

After the merge both filters run at the same places (`navigableSessions`, `drawnFilter`, the drop slot mapping), so every
upstream change to snooze can collide with the parked code.
The one thing parked does that snooze does not is hide with no end time.

Open: does anyone still park a session once snooze is there, and would a snooze with no end time replace it?
