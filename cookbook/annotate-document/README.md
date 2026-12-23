# Annotate document

Review a plan, a document or a draft as a rendered page over the session, and hand your notes back to Claude Code.

Author: [@umputun](https://github.com/umputun)

## What it does

`/webrev docs/plan.md` opens the file as a rendered page in a floating panel over the session. Markdown is rendered with headings, tables and highlighted code, and a `mermaid` code block as its diagram; any other file is shown as plain text, and an HTML file can be shown as it looks instead. Click a paragraph, a table row or a code line to attach a note to it, or use the File note button for the whole file, then press Submit. Claude Code gets the notes as annotation records, each block note with its source line range. It answers questions in chat and applies clear edit requests. It reopens the page with cards when there are edits to check, questions to clarify, or declined requests to explain. A cancel or a review with nothing further to show ends the loop.

The page has two looks, both using monospace type and terminal-theme colors. The default has larger headings, rounded buttons and a header bar at the top. `WEBREV_STYLE=terminal` switches to tighter spacing, flat buttons and a status bar at the bottom.

`/webrev page.html --render` shows an `.html` or `.htm` file as the page it makes, and a click notes the element under the pointer. Notes float next to their elements, with a bar in the left gutter for each, and the records carry the element's source lines. It is a static preview: the page's scripts do not run, and nothing loads over the network.

The same page reviews a draft before it leaves the machine. Ask "review this draft before posting" while Claude Code is writing a PR body, an issue comment, release notes or a commit message, and it writes the draft to a temp file, opens it at a size fitted to the text, and applies your notes until a review comes back clean. A commit message is committed after the clean review; anything posted to a forge still waits for your explicit go-ahead, and is posted from the reviewed file.

Claude Code can also ask you things on the page. It pins three kinds of cards to lines of the document:

- A question has options to pick from or takes your own answer. A multi-choice question lets you select several options or "none of these", and can arrive with some options already ticked, so submitting it untouched accepts them.
- A remark is a doubt or a reason Claude Code wants you to see. You can reply to it.
- A change says what Claude Code edited after your last review. You can reply to it too.

While a question has no saved answer and no file note is saved, Submit is dimmed with a red count of the open questions. Submit saves any open editor first. If questions are still unanswered and there is still no saved file note, the page stays open, outlines the unanswered cards, and moves to the first. With a file note saved, the page submits and each open question comes back as deferred, and the agent asks it again with any context the note asks for. `i` lists every card and `u` jumps to the next open question. In a rendered review, an element's box shows one line per card until you click it or jump to it; when the box hides something, the first click only opens it. Your answers and notes come back together as one JSON object; a page without cards returns the records below.

Notes come back in this shape, one record per note:

```
## docs/plan.md (file-level)
split this into two plans

## docs/plan.md:12-15 ( )
this paragraph contradicts task 3
```

It is the record format [revdiff](https://github.com/umputun/revdiff) prints, so anything that already reads revdiff output reads these. revdiff itself is not needed.

## Requirements

- agterm 0.38.1 or later. `--fit` sizes the panel with `session overlay open --width/--height` and `session overlay resize`, which shipped in 0.38.1. The rest needs 0.35.0, which added `--chromeless` file pages, and 0.34.0, which added the page bridge with `session.overlay.submit` and `session overlay result --page`.
- Send (`--on-send`) needs a build of the agterm fork with `session overlay send`. On any other agterm the first Send is refused, and the page then hides Send and says so; Submit works as before.
- The room panel (`--inbox`) needs a build of the agterm fork with `session overlay push` and `session overlay pull`. On any other agterm the first push is refused, the script stops feeding the page with one line on stderr, and the page shows no panel; the rest of the review works as before.
- Python 3.9 or later, standard library only. The recipe works with Apple's `/usr/bin/python3` from Xcode or the Command Line Tools.
- Claude Code for the skill. It uses Claude Code's `allowed-tools` and `CLAUDE_SKILL_DIR`, so it does not load in other agents as written. The script itself works from any agent or shell inside agterm; see Usage.

## Setup

From `cookbook/annotate-document` in a checkout of this repository, copy the skill, its script and its page assets into one directory under Claude Code's skills:

```sh
mkdir -p ~/.claude/skills/webrev
cp -R SKILL.md scripts assets ~/.claude/skills/webrev/
```

The script finds `assets/` relative to its own directory, so the three must stay together. `scripts/webrev.py` is committed executable and `cp -R` keeps the bit.

Set `AGTERMCTL` in the environment Claude Code starts from if your `agtermctl` is not on its `PATH`.

To review every draft before it goes out, not only when you ask, add a line like this to your `~/.claude/CLAUDE.md`:

```markdown
- Before posting text with gh, glab or tea, and before every git commit, review the draft with /webrev.
```

Optional: set `WEBREV_STYLE=terminal` in the same environment to make the terminal look the default for every review. Any value other than `terminal` or empty is an error.

## Usage

Inside an agterm session, ask Claude Code:

```
/webrev docs/plan.md
review this plan
review this html page as rendered
review this draft before posting
```

On the page, `j`/`k` move between blocks, `a` or Enter annotates the current one, `A` opens the note for the whole file, `t` lists headings, `m` lists notes, `n`/`p` jump between notes, and `s` (or the Hide notes button, left out of a narrow panel) hides the notes and cards and shows them again. `⌘↵` saves a note. `q` or the Submit button sends the review; `Esc`, `Q` or Cancel discards it, asking for a second press when notes would be lost. The skill file lists every key.

On a phone-sized touch screen the header buttons become icons spread evenly across the bar, with large tap targets, and the key hints go; while Cancel asks to discard notes or Submit lists what is unanswered, only those two show. Submit keeps its place while Cancel asks, so a second tap on Cancel discards. The margin keeps its note markers without line numbers, and a rendered page scrolls by swipe. A question's options show their descriptions under the labels. A narrow Mac panel keeps the desktop layout.

The script runs without the skill too, from any shell or agent in an agterm session:

```sh
~/.claude/skills/webrev/scripts/webrev.py review notes.md
~/.claude/skills/webrev/scripts/webrev.py review draft.txt --fit --title "commit message"
~/.claude/skills/webrev/scripts/webrev.py review plan.md --notes questions.json
~/.claude/skills/webrev/scripts/webrev.py review page.html --render
WEBREV_STYLE=terminal ~/.claude/skills/webrev/scripts/webrev.py review notes.md
```

`questions.json` is an array of cards; the skill file lists the keys. A bad file exits 1 before anything opens, and an error in one card names its ID.

It blocks until you answer. A submitted review exits 0 with the records on stdout, empty when you sent no notes, or the JSON object with `--notes`; a page closed without Submit exits 3 with what you typed so far on stdout, in the same form; a cancelled one exits 2; a failure exits 1 with the reason on stderr. A malformed command line exits 1 too, so 2 always means the user cancelled; Ctrl-C exits 130. `--output PATH` writes the outcome to a file as well, for a caller that can lose the process: the same submitted text as stdout, JSON with `--notes` included, or `partial` and the typed notes on the next lines, or `dismissed`, or `pending <page-id>`. `webrev.py result <page-id>` reads the outcome of a page later, with the same exit codes and 1 while it is still open.

## How it works

`webrev.py` builds one self-contained HTML file per review from `assets/page.html`, or `assets/render.html` with `--render`; both take their styles and the note, card and list code from `assets/webrev.css` and `assets/shared.js`, and the decisions about note ids, kinds, Send and the room panel from `assets/notes.js`, which touches no DOM and has its own tests (`node --test test_notes.mjs`). markdown-it 14.1.0 and highlight.js 11.11.1 are inlined into the first from `assets/`, and Mermaid 12.4.1 (about 5.7 MB) only into a markdown page with a `mermaid` fence, with their license texts beside them, so the page loads no script from the network; a CDN would run remote code in a page that can drive agterm. The document and the cards go into the page as JSON with every `<` escaped, so a `</script>` in either stays text, and card text, option labels and descriptions are set as text content. markdown-it runs with raw HTML off, and Mermaid with `securityLevel: 'strict'`, because the page has the agterm bridge and markup from the document must never become live. A diagram is one block over its source lines, so a note on it carries that range; one Mermaid cannot parse shows its source with the error.

With `--render` the HTML file goes into a sandboxed frame through `srcdoc`, so its scripts, forms and popups are off and the agterm bridge is not in it. A content security policy placed before any of the page's own markup allows inline styles and `data:` images and fonts and nothing else. Tags that could load or navigate past that policy are taken out first: `base`, a meta refresh and `link` hints are removed, and an `iframe` with `srcdoc` becomes an empty one, since its document is escaped text the scan cannot read. A page that still forms such a tag is refused. `webrev.py` adds source-line anchors to the preview, and the page keeps an end line only when the browser closed the element at that end tag. A transparent layer over the frame takes every click and scroll.

It opens the page with `session overlay open --html FILE --chromeless --js` on the session in `AGTERM_SESSION_ID`, marks the session's status as blocked and blinking, and polls `session overlay result --page` once a second. Submit calls `agterm.request('session.overlay.submit')` with the records as the value, or the JSON object when the page has cards; Cancel calls `session.overlay.close`, which reads back as dismissed. Half a second after each saved note or answer the page sends `session.overlay.draft` with the result so far, one post at a time, so a close without Submit reads back as dismissed with that value; Cancel sends an empty draft first and stays open if that fails, unless this agterm keeps no drafts (it refuses the command, or a served page's origin refuses the post); after a reload the page posts its restored notes at once, so a draft kept before the reload is cleared too. When the outcome arrives, the script clears its status to idle, deletes the page file and prints the result. It does not restore the status it found: the session has one status, and replaying a block another pane set would claim it for this pane. An agent's own status hooks set its next state after the call returns. Both status writes pass `--pane` from `AGTERM_PANE` and `--pane-id` from `AGTERM_PANE_ID`, so they land on the pane that opened the review even after a split pane was swapped or promoted. Changing the theme reloads the review. Submit first to keep your notes and answers.

With `--on-send` the page's Send calls `agterm.request('session.overlay.send')` with the same value Submit would send, or posts it to its token's `/.agterm/send` on a page a headless origin serves (a first 404 is tried again after 2 seconds, because the token is unbound for the first seconds). The page stays open. `session overlay result --page` then answers `pending` with `sends`, the count, and `sent`, the last snapshot; the script's poll runs the command each time the count grows. Send first posts a pending draft at once, so a close right after it still hands back the note just sent. A bridge refusal that means the page cannot send (an app without the command, a presenting Mac too old for it, a page shown for another Mac), a second 404 or a 405 hides Send for the page; any other failure shows its error and keeps Send. The command runs in a session of its own; a timeout, or the script ending on Ctrl-C, SIGTERM or SIGHUP while it runs, kills it and what it started (a SIGKILL cannot).

With `--inbox` the script runs its command every 2 seconds while the page is pending, the same way, and hands each JSON object line it prints to `agtermctl session overlay push --page <id> --value <line>`; it keeps the cursor, the `id` every line must carry, and passes it to the next run as `WEBREV_INBOX_AFTER`, so a failed push is asked for again and a pushed one is not. A line without an id, or one using `NaN` or `Infinity`, is dropped with one stderr line. A line is measured as agterm measures a pushed value before it goes on a command line, so one over 64 KiB is skipped without a call. The page calls `agterm.request('session.overlay.pull', {args: {after: '<seq>'}})` every 2 seconds (`after` as a string, the bridge's cursor form), or reads `/<token>/.agterm/pull?after=<seq>` on a page a headless origin serves, and pulls again at once when an answer stops below the newest message. A bridge refusal that means the page cannot pull (an app without the command, a presenting Mac too old for it, a page shown for another Mac) stops pulling at once; any other failure, a 404 included, is tried again, and three in a row stop it. Messages are rendered by a markdown-it instance of their own with raw HTML and images off, and every other field is set as text, because the page has the agterm bridge. The rendered-HTML page inlines markdown-it only with `--inbox`.

Every `agtermctl` call passes `--socket "$AGTERM_SOCKET"` when that variable is set. `agtermctl` never reads it, so without the flag a session running on a custom control socket would send its commands to the default one and fail to find its own session.

`--fit` estimates the panel from the text: the longest line within 60 to 100 columns for plain text and markdown alike, one row per wrapped line, and one spare row. With `--notes` it adds each card's height, counting its text and option rows at about 80% of the draft's width. The numbers are measured at an HTML page zoom of 1.0. agterm reports the zoom only for an open page, in `tree --json`'s `htmlOverlays[].zoom`, so after opening the script reads it with `tree --window "$AGTERM_WINDOW_ID"` and resizes the panel once when it is not 1.0. Without `--window`, `tree` reports only the frontmost window, and a review opened in a background window would miss its page and keep the unscaled size.

The page takes its colors from the `--agterm-*` variables agterm gives every page, so it follows the terminal theme. It also reads `sidebarBackgroundShift` from agterm's `settings.json`, under `AGTERM_STATE_DIR` or `~/Library/Application Support/agterm`, to match the sidebar's tint.

The skill runs the script as a foreground call with Claude Code's 600-second tool timeout. Past the timeout Claude Code (observed in 2.1.332) moves the call to the background, and its completion brings the result back to the session. Its status hooks then set the session active, so every 10 seconds the script reads the session from `tree`, and it sets the blocked status again once this pane's active mark has not been rewritten for 30 seconds. A tool call longer than that in the same pane can show blocked until it ends. It leaves the status alone when the tree has no change time or no surface for this pane's id.

Only an active status is replaced. Claude status hooks installed from agterm 0.43.0 or later count background shells at Stop and post active. Hooks from 0.45.0 or later skip shells when `AGTERM_CLAUDE_IGNORE_SHELLS=1` is set. Older hooks stay installed after an agterm upgrade until they are reinstalled. Where Stop does not count the waiting call, the session normally shows completed until the review is answered.

A review whose call was killed is recovered from the `--output` file and `webrev.py result`, which the skill describes step by step.

## Limits

Opening a review replaces a HUD panel shown in the session's overlay slot. It refuses to open while another HTML page or a program overlay is in that slot; close it first.

Closing the panel with ⌘W or `agtermctl session overlay close` reads as a cancel and drops any note still open in an editor, since it bypasses the page's own Cancel handling. Saved notes and answers are dropped with it.

A waiter that is killed leaves its page file in `$TMPDIR/webrev`, because the open page still reads it on a theme change. These files are not cleaned up. `webrev.py result` works only while the same agterm instance runs, and agterm keeps only the last 32 finished page outcomes; a completed `--output` file survives either, while one still reading `pending` needs `webrev.py result`.

The draft review is instructions to Claude Code, nothing more. Nothing stops a post or a commit when the skill is not invoked, and the CLAUDE.md line above only asks the agent to invoke it.

An agterm before 0.40.0 refuses point sizes for a session shown on another Mac; `--fit` then opens the panel at 95% of the session instead of fitting it to the text.

A page in a session shared with another Mac can open on the other Mac. If the review is not visible here, check the other Mac and finish it there. Taking the lead back moves the page here since agterm 0.43.0, but it reloads without its unsent notes, and a multi-choice question that arrived with options ticked has them ticked again.

When `AGTERM_WINDOW_ID` is missing or stale, `tree` can miss the session, and then `--fit` does not correct its size for the zoom and a lost blocked status is not restored. The review itself works.

A local image in a markdown document or a `--render` page is embedded when the page is built, from a path relative to the document or an absolute one: png, jpg, gif, webp, avif and svg, 32 MiB together, each copy counted. One that cannot be shown is named on stderr. A click on an image opens a note for its line in markdown, for the image itself with `--render`; a note cannot mark part of an image. `--fit` counts an image as one line of text.

Web images in a markdown document load from the network. An `<img>` tag in markdown stays text, and a markdown image with a `file:` address is not shown.

`--render` leaves out web images, images a stylesheet or a `srcset` names, fonts, stylesheets and frames, and anything a script would have built. It can drop a tag that looks like a load hint even where the page shows it as text, for example inside a `textarea`. A page where dropping one would take other parts of the page with it is refused; reopen it without `--render`. A frame embedded with `srcdoc` shows as an empty box of the default size. Text in the page cannot be selected. A ⌘-click on a link with an absolute http or https address opens it in your browser after agterm asks. Any other ⌘-click does nothing. Page Up/Down, Space, Home and End scroll the window only: on a page whose content scrolls in a box of its own, use the wheel or `j`/`k`.

In a rendered review, making the panel smaller can clip an open editor, and scrolling with the wheel can carry one out of view. Elements a narrow panel hides keep their notes and cards in boxes at the top left, where they can cover each other; `n`, `m`, `u` and `i` bring one to the front.
