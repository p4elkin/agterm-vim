---
name: webrev
description: Review any text that is not a diff - a plan, a markdown or text document, or a draft such as a PR body, an issue comment or a commit message - as a rendered page in a chromeless agterm HTML overlay, with notes on blocks, code lines and the whole file handed back as annotation records (a JSON object instead when the agent pins its own notes with --notes). Use when the user says "webrev", "/webrev", "web review", "review this file", "review this plan", "review this doc", "let me annotate this", "webrev <file>", "review this draft before posting", "let me review the PR body first", or "let me review the commit message"; for an HTML page reviewed as it looks rather than as source ("review this html page", "annotate the rendered page", "webrev --render") it runs with --render. Also the way an agent asks questions the user cannot answer from the question alone, or wants the user's opinion on a line ("agent notes", "questions on the plan", "pin a question to a line"), and how it shows what it changed after a review. Not for diffs.
allowed-tools: Bash(${CLAUDE_SKILL_DIR}/scripts/webrev.py:*)
---

# webrev

Requires agterm (`AGTERM_SESSION_ID` set).

## Launch

Create a backup directory first, then run it as a foreground Bash call with `timeout: 600000`, so the session
shows blocked from the start. Past the cap Claude Code (observed in 2.1.332) moves the call to the background
and says so: do not relaunch or stop it, end the turn, and its completion brings the result. While a page waits,
the script sets the blocked status again when this pane's active one has not moved for 30 seconds. If the call
was killed instead, the page stays open: recover it from the backup file and `result`:

```bash
mktemp -d /tmp/webrev-XXXXXX
"${CLAUDE_SKILL_DIR}/scripts/webrev.py" review <file> --output <that dir>/result
```

The backup path must not exist beforehand: a missing file means no outcome was recorded, while an empty
one means a submit with no notes.

The page opens as a floating panel over this session and the script waits for it, at `--size N` percent
(default 95) for documents, plans and anything long. Pass `--fit` instead for a short draft such as a commit
message, a comment or a short PR body: the panel opens at a size estimated from the text.
The width follows the draft's longest line within 60..100 columns, plain text and markdown alike, and the
height follows the wrapped rows plus one spare, and any `--notes` cards. agterm limits each side to 80% of the session, and anything
taller, a wide table or an opened note scrolls. The estimate is for agterm's HTML page zoom of 1.0; agterm
reports the zoom only once a page is open, so at any other zoom the panel resizes once right after it
opens, to the estimate times the zoom. A zoom changed while the page is up does not resize it. `--pane left|right` puts the page over one
split pane, always at full size, so neither `--size` nor `--fit` applies.
An agterm before 0.40.0 refuses point sizes for a session shown on another Mac; `--fit` then opens the page
at 95% instead.

`WEBREV_STYLE=terminal` in the environment switches the page to a flat terminal-like look: body text at one
size, square chrome, a status bar at the bottom. Unset keeps the default look; any other value is an error.

When the file is a temp file holding generated content, pass `--title "<what it is>"`, for example
`--title "PR description: add retries"`: the header shows it in place of the temp file name. Annotation
records keep the real file path.

The call's exit status and stdout carry the result:

- exit 0: stdout is the annotations, or the JSON object described in Agent notes when the page opened with
  `--notes`. Empty stdout means the user submitted with no notes: the review is done. With `--notes` a submit
  with no notes and no replies is a JSON object whose lists are both empty.
- exit 2: the user cancelled. Stop, change nothing.
- exit 3: the user closed the page without Submit, and stdout is what was typed so far, in the exit 0 form. Act on
  it as a partial answer and ask about what it leaves open. An agterm without drafts closes such a page as exit 2.
- exit 1: report the stderr text verbatim.

Whenever the task ended without that result (killed, timed out, lost), read the backup file. It holds the
annotations once the waiter recorded the answer (empty for no notes, a JSON object with `--notes`), `dismissed` for a cancel, `partial` and the typed notes on the next lines for a close without Submit, or
`pending <page-id>`, the last state the waiter recorded. A pending line does not prove the page is still
open: run `"${CLAUDE_SKILL_DIR}/scripts/webrev.py" result <page-id>`, which may already return the final
answer, since agterm keeps the outcome after the page closes (same exit codes, 1 while still pending).
Still pending means the user has not answered: do not relaunch, since agterm refuses a second overlay in
the slot, and do not treat the review as finished. A missing file means no recovery record was written.
Report the task stderr; if it contains a page id, use result to recover that page.

A page in a session shared with another Mac can open on the other Mac. When the user cannot see a review,
ask him to check the other Mac and finish it there. Taking the lead back moves the page
here since agterm 0.43.0, but it reloads without its unsent notes.

## Annotation format

```
## docs/plan.md (file-level)
split this into two plans

## docs/plan.md:12-15 ( )
this paragraph contradicts task 3

## docs/plan.md:40 ( )
wrong flag name
```

A paragraph, heading, list item or table row reports its source line range; a line in a code block
reports itself. Paths are relative to the cwd the script ran in, absolute outside it.

With `--note-kinds` (see Live review flags) each record's first body line is a marker with the note's id and kind:

```
## docs/plan.md:12-15 ( )
<!-- webrev N3 ask -->
why not cache this?
```

`ask` means the user wants an answer; `comment` (the default) is to take into account. A reader that does not
know the marker keeps it as a line of the comment.

## Live review flags

These turn the page into a live review that a caller such as agterm-agents' `agterm-review-live` keeps open while
it talks to the user elsewhere. A plain `review` never needs them.

- `--note-kinds`: every note the user writes gets an id, `N1`, `N2`, ..., and a kind, Comment (the default) or
  Ask, picked in the note's editor; a saved Ask note shows an "Ask" tag. An id is never reused, not after a
  delete and not after a reload, and a note added above another never renumbers it. Agent cards keep `A1`,
  `A2`, .... The records carry the marker above; the `--notes` JSON gives each entry of `notes` an `id` and a
  `kind`.
- `--on-send CMD`: the page shows **Send** (`⇧⌘↵`) beside Submit. Send hands agterm the notes so far, the same text
  Submit would send, and the page stays open; it needs no answered cards, and an unchanged snapshot is "Nothing new".
  While it waits, the script runs `/bin/sh -c CMD` with that whole snapshot on stdin each time the page's send count
  grows (sends made between two polls, or while CMD is still running, are one run with the latest snapshot), with a
  60-second timeout. CMD's output is dropped; a failure is one `webrev: --on-send failed: ...` line on stderr, and the
  review goes on. Submit still ends the review and prints every note as usual, sent or not; a close without Submit
  still exits 3 with them. A Send pressed while one is on its way goes right after it with the notes as they are then.
  Send needs an agterm with `session overlay send`. On any other, or on a page that cannot send from where it is
  shown, Send still shows until its first press is refused; the page then hides Send, says "This agterm cannot send;
  Submit still sends everything", and Submit works as before. Any other failure shows its error and keeps Send.
- `--inbox CMD`: the page gets a room panel fed by CMD. While the page is open the script runs `/bin/sh -c CMD` at
  once and then every 2 seconds, with empty stdin, `WEBREV_INBOX_AFTER` in its environment and a 10-second timeout.
  Each line CMD prints is one message, a JSON object pushed to the page as printed (`session overlay push --page`),
  in order:

  ```json
  {"text": "re-checked: the cache stays", "id": "msg-41", "from": "claude", "at": "2026-12-08T10:00:00Z", "note": "N3"}
  ```

  `text` and `id` are required, and `text` shows as markdown. `id` is the cursor: once a message is pushed,
  `WEBREV_INBOX_AFTER` holds its id (a string, or an integer as its digits) for the next run, so CMD prints only
  what follows it; it is empty for the first run. A line without a usable id (none, empty, or holding a NUL) is
  dropped and the cursor stays; a line without non-empty `text` is dropped and the cursor moves past its id. `from`
  and `at` show above the text. `note` names one of the user's notes, `N3`: the message then shows in a box under
  that note too, while the note is on the page; a message naming no note, or one deleted, shows only in the panel.
  A run that exits non-zero or times out pushes nothing. A failed push ends the run, and the next run asks again from
  the cursor, so no message is lost and none that went is asked for again. A line that is not a JSON object is
  dropped, and so is one using `NaN` or `Infinity`, which the page cannot read. A line over 64 KiB measured
  JSON-escaped (a quote, backslash or slash 2 bytes, a control character 6, any other character its UTF-8 bytes) is
  never pushed: it is skipped and the cursor moves past its id. An agterm or `agtermctl` without
  `session overlay push` stops the inbox for the page. A page that ends while a run is pushing stops it quietly. Each
  distinct problem is one `webrev: --inbox ...` line on stderr; CMD's own stderr is read only for that line.
  The page pulls every 2 seconds. The Room button (`r`) appears with the first message and counts the unread ones;
  `r`, `Esc` or Close hides the panel again. Raw HTML and images in a message are not rendered, and a long message
  shows six lines and "more". A page that reloads (a theme change) gets the messages back. On an agterm without
  `session overlay pull`, or after three failed pulls in a row, the page stops pulling and the rest of the review
  works as before.
- `--fit` refuses `--on-send` and `--inbox`.

## Images

To have screenshots or mockups reviewed, name them in a markdown document (`![login](shots/login.png)`) or in a
`--render` page (`<img src="shots/login.png">`), by a path relative to the document or an absolute one; the script
embeds png, jpg, gif, webp, avif and svg files, 32 MiB together. In markdown write a path with spaces as
`![login](<my shots/login.png>)`, and never as an `<img>` tag or a `file:` address. Put each image in a paragraph of its
own, so a note on it carries that line alone. An image that cannot be shown is named on stderr: fix its path and reopen
the page, unless it is only an example in a code block. A note is about the whole image; the text says which part.

## Rendered HTML review

`--render` reviews an `.html` or `.htm` file as it looks: a mockup, a generated report. Without it an HTML file
is shown as source text.

```bash
"${CLAUDE_SKILL_DIR}/scripts/webrev.py" review page.html --render --output <that dir>/result [--notes NOTES]
```

Launch, backup, exit codes, `--pane`, `--size`, `--title` and `--notes` work as in any review; `--fit` is refused.
The page shows in a sandboxed frame as a static preview: its scripts do not run and no connection is made for it,
so web images, images named by a stylesheet or a `srcset`, fonts, stylesheets and frames are missing, and a page built by script shows only its static
markup. Inline CSS, local `<img>` files and `data:` images and fonts render. Text cannot be selected, hover effects do not show,
and every `<details>` is opened. A ⌘-click on a link with an absolute http or https address opens it in the
browser after agterm asks; any other ⌘-click does nothing. Tags that could load past the preview (`base`, `model`, a meta refresh,
`link` hints such as `preload`) are removed, also where the page only shows them as text, and an embedded
`srcdoc` frame shows as an empty box. A page that still forms such a tag after a few passes exits 1 before anything opens.

A click notes the innermost element under the pointer. Its record covers the source lines from its start tag to
its end tag (`## page.html:12-18 ( )`), or the start tag's lines alone when the browser closed the element
somewhere else. Elements with the same lines share a note. A card pins to the most specific visible element
covering its lines, or goes to the top with its line when none does. Notes, cards and the editor float under
their element, or above it when the page has no room left below; an editor that would open out of view sits at
the bottom of the view instead. A box shows one line per card until a click, focus or jump opens it, and the first
click only opens it when it hid something; a box with an open editor stays whole. A bar in the left gutter marks each noted element, and a click on it hides or
shows that note. A note covers what lies under it, so `s` (or Hide notes) hides the notes and cards, outlining
the noted elements in amber, and shows them again; the box with an open editor stays visible. A jump or a refused
Submit reveals only the destination box. Other keys are those in Page controls; Space and Shift-Space scroll by a
page too.

## Agent notes

The agent pins its own notes to lines of the document under review with `--notes <file.json>`, on `review`
(and `render`). Use it for questions the user cannot answer from the small context they carry, for remarks the
user's opinion would help with ("not sure about this, did it because ..."), and for the follow-up after a
review (see Process). A question he can answer from the question alone stays in the chat or in Claude Code's own
question dialog. Questions about code elsewhere go in a context document the agent writes under a `mktemp -d`
directory (the excerpts, each labelled with its path and line range), with the notes pinned to it. When reviewing a
draft before posting, omit `--notes` so empty stdout still means a clean draft.

A ```` ```mermaid ```` block renders as its diagram, so a context document can show a flow instead of describing it.

A context document is laid out per question: a heading, then a short context of two to four lines that is enough
to understand what is being asked, then the question, then the detailed context. The details say in prose what
changes and why, and quote only the lines needed to decide, never a diff. Pin the card to the short context's last
block, so it shows right after it and before the details. With several questions, a `---` line with blank lines
around it goes between them.

The file is a non-empty JSON array; each note has only these keys:

| key | rule |
|---|---|
| `kind` | `question` (must be answered before the page submits, unless the user saved a file note), `remark` or `change` (an optional reply) |
| `text` | non-blank; shown as plain text |
| `lines` | required: `"N"` or `"N-M"` in the document, or `null` for the whole file |
| `options` | questions only, non-empty: objects with `label` (non-blank, distinct), optional `description`, optional `recommended: true` on at most one, and optional `checked: true` (with `multi` only) to preselect it |
| `multi` | `true` or `false`, only with `options`: checkboxes instead of radio buttons |

```json
[{"kind": "question", "lines": "12-15", "text": "cache in memory or in sqlite?",
  "options": [{"label": "sqlite", "description": "survives restarts", "recommended": true}, {"label": "memory"}]},
 {"kind": "remark", "lines": "40", "text": "not sure about the 5s timeout, picked it because the API p99 is 3s"},
 {"kind": "change", "lines": null, "text": "removed the eviction section, as asked"}]
```

A bad file exits 1 before anything opens; an error in one note names its id (`A3: ...`). Notes are numbered
A1, A2, ... in array order. Each shows as a card under the first block its lines touch, or at the top with its
line when no block covers that line. Color marks the kind (question red, remark blue, change green). A
question takes one of its choices or the user's own answer (with `multi`, any choices plus an answer, a "none
of these" box the page adds itself, so never list one as an option, and a "select all" link that toggles every
option); a remark or a change takes an optional reply; the user's own notes work as usual around the cards.
Mark the agent's pick with `recommended`, list it first and give the reason in its description: `recommended`
only adds a tag and ticks nothing. A `checked` option starts ticked on a first load, which makes it the answer if
the user submits without touching the card; a box he cleared stays cleared over a reload only while the page keeps
its storage, so a reload after taking the lead back ticks the defaults again.

The result is JSON:

```json
{"path": "docs/plan.md",
 "notes": [{"lines": null, "text": "split this plan"}, {"lines": "41", "text": "rename this flag"}],
 "replies": [{"id": "A1", "lines": "12-15", "picks": ["sqlite"], "text": ""}]}
```

`notes` are the user's own notes (the file note first, then by line); `replies` hold one entry per answered
or deferred question and per replied remark or change, in id order. `lines` is `null` for a file-level note or
reply. An ignored remark or change adds nothing. A `multi` question answered "none of these" has `"none": true`
and empty `picks`: the user declined every option, and `text` may say why. A question left unanswered under a
file note has `"deferred": true`, empty `picks` and the text "no choice yet, see the file note": the user left
it open, and the file note may say what he needs to decide. Give that context and ask the question again in the
next round; when the note says nothing about it, ask it again unchanged.

## Process

A cancel (exit 2) ends the loop at once, whatever is still open.

1. Split the user's notes (the annotation records, or `notes` in a JSON result) into questions and directives.
   A question contains `??` or opens with `explain`, `remind`, `describe`, `what is`, `what are`, `how does`,
   `how do` or `clarify` (case-insensitive): answer it in chat, change nothing for it. `replies` answer the
   agent's own notes: act on them as answers, never through this split; an edit a reply asks for goes
   through steps 2 and 3 like one asked in a note. A `deferred` reply keeps its question open (see the result
   format above).
2. Make the edits that are clear, from directives and from replies that ask for one. An edit request too
   ambiguous to make safely gets a `question` card on its line instead; one declined for another reason gets
   a `remark`; neither gets a `change` card.
3. When there are edits made, clarifying questions, declined edit requests or deferred questions to show,
   relaunch with `--notes` holding one `change` card per addressed edit request ("updated to ..."), plus those
   questions and remarks and each deferred question asked again with any context the file note asked for,
   anchored in the edited document. A deletion says what was removed and sits on a surviving block in the same
   section when that gives useful context, file-level otherwise. Quote the user's note only when it helps
   identify the request.
4. Otherwise stop: questions answered in chat, replies that need no edit (a pick that settles a decision, an
   acknowledgement, a request for an explanation, answered in chat) and an empty review all end the loop; a
   `deferred` reply never does.
   Never launch `--notes` with an empty array: with nothing to pin there is no follow-up page.

## Review a draft before posting

Use this when the user asks to review a draft before it goes out: a PR or issue body, a comment, release
notes, or a commit message.

1. Create a directory with `mktemp -d /tmp/webrev-draft-XXXXXX` and write the draft into it as `draft.md`
   for forge text or `draft.txt` for a commit message. The extension decides whether the page renders
   markdown.
2. Create a separate backup directory as in Launch, then run `review` on the draft with `--title` naming
   what it is and where it goes, for example `--title "PR comment: owner/repo#42"`. Add `--fit` for a commit
   message, a comment or a short body; leave it out for a long description or release notes.
3. On exit 0 with notes, answer the questions in chat and apply the directives to the draft file, then
   review it again. A question never authorizes an edit.
4. On exit 2, stop: the draft is not approved, and nothing is posted or committed. Ask the user what to do
   with it. On exit 1 or a lost result, follow Launch; a review that cannot be read is not a clean one.
5. On exit 0 with empty stdout, the review is clean:
   - A commit message is approved by the clean review, since the user already asked for the commit. Commit
     with that file (`git commit -F <draft.txt>`). The review approves the message only, never changes
     staged beyond what the user asked to commit.
   - Anything posted to a forge needs an explicit go-ahead. Show the final text, name the action and the
     destination ("post this comment on owner/repo#42"), and wait for the user to confirm. Post from the
     same file (`--body-file`, `-F`), so the text that goes out is the text that was reviewed.
6. Any edit after the clean review, the user's or yours, sends the draft back to step 2.

## Page controls

The left rail shows each block's first source line; hovering a block shows a `+` there, and an
annotated block keeps an amber `✎`. An answered or replied agent card marks the block it is pinned to with
a `✎` in the card's color, and the amber one wins on a shared block; file-level notes and cards have no
block to mark. Click a block, code line or its `+` to annotate it; click a note
to edit or delete it. `j`/`k` move, Page Up/Down and Home/End scroll and move with the view,
Left/Right scroll a wide table that holds the current row (a table too wide for the page scrolls in its own box),
`Enter` or `a` annotates the current block, `f` or `A` opens the file note,
`t` (or Contents) opens a heading list for markdown with fuzzy search (arrows or Ctrl-n/p move, Enter jumps, Esc closes), `m` (or the Notes button)
opens the same list for the notes, `n`/`p` jump to the next and previous note, `⌘↵` saves a note, `Esc`
closes the editor. `s` (or the Hide notes button, left out of a narrow panel) hides the notes and cards, all but
one with an open editor, leaving the `✎` marks. The same key or button, a jump to a note or card, or a refused
Submit shows them again. An open editor keeps its text and the keyboard until saved or closed: a click elsewhere
and keys typed after selecting page text go back to it, while `⌘C` copies the selection. Outside an editor
`⌘↵` submits at once when there are no saved notes; with notes it needs a second press within 3 seconds, so
a habitual extra press after saving cannot send the review; the Submit button sends at once. `Esc` outside
an editor or list cancels the review, the same as the Cancel button: with notes it asks for a second `Esc`
or click within 3 seconds before discarding them. `q` submits at once, like the Submit button, and `Q`
cancels the same way `Esc` does. Changing the theme reloads the review. Submit first to keep your notes.
With `--inbox`, `r` (or the Room button, once the first message came) opens and closes the room panel, and `Esc`
closes it before it cancels anything; "re N3" on a message jumps to that note.

On a phone (600 px wide or less with a touch pointer) the header buttons become icon buttons spread evenly across
the bar, with tap targets at least 44 px square, their names kept as accessible labels, the key hints and the
header path go, and while Cancel asks "Discard N notes?" or Submit shows "N unanswered" only those two buttons
show. Submit keeps its place while Cancel asks, so a second tap on Cancel discards. The document rail keeps the
`+`/`✎` marker without line numbers, and the rendered page scrolls by swipe. A card's option shows its description
under the label, and the page drops the tint that matches agterm's sidebar. A narrow Mac panel keeps the desktop
layout.

With agent notes, a click on a card outside its choices (or `Enter` on its focused text) opens the same editor
as a note (Save, Cancel, Delete, `⌘↵` saves, `Esc` cancels) for a reply or the user's own answer, and a saved
reply shows in the card; click it to edit. `Enter` on a focused choice opens it too, and `Space` picks; a picked
choice keeps the focus, so `Enter` works right after a mouse pick. A click that ends a text selection opens
nothing. On a single-choice question a saved answer replaces the pick and a pick replaces the answer, a pick made
while typing drops the draft, and Cancel restores the pick. A focused choice keeps Space, `Enter`, the arrows and
Tab, while a plain letter key still reaches the page as its shortcut when no editor is open: `Esc` hands the
keyboard back to the page without cancelling, and `⌘↵` is the submit chord. Using a card saves the user's open
note editor first. The Inbox button (`i`) counts the open questions and lists every card in its kind's color for
search by text, open questions first, then answered ones (dimmed), remarks and changes, and choosing one opens
its editor; `u` jumps to the next open question. While a question has no saved answer and no file note is saved,
Submit is dimmed and carries a red count of the open questions in place of its `⌘↵` hint. The button saves any
open editor first. A submit attempt (the button, `q` or `⌘↵`) that still finds questions unanswered and no saved
file note is refused: the page stays open, outlines the unanswered cards, and focuses the first. A saved
file note lets the page submit with questions open, each returned as a `deferred` reply. Answered cards count as notes for
the second-press `⌘↵` and the discard confirm, except a card the user has not changed since it opened with its
`checked` options, and a theme change discards them like notes.
