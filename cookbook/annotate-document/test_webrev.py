#!/usr/bin/env python3
"""Regression checks for webrev.py."""

from __future__ import annotations

import argparse
import importlib.util
import io
import json
import os
import re
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

SPEC = importlib.util.spec_from_file_location("webrev", Path(__file__).parent / "scripts" / "webrev.py")
webrev = importlib.util.module_from_spec(SPEC)
# dataclasses resolves deferred annotations through sys.modules on 3.9
sys.modules["webrev"] = webrev
SPEC.loader.exec_module(webrev)
Anchor = webrev.Anchor
CSP_META = webrev.CSP_META
HtmlAnchors = webrev.HtmlAnchors
PageData = webrev.PageData
ReviewOptions = webrev.ReviewOptions


def done(rc: int = 0, out: str = "", err: str = "") -> subprocess.CompletedProcess[str]:
    return subprocess.CompletedProcess([], rc, out, err)


def doc_data(page: str) -> dict:
    return json.loads(page.split('id="doc-data">', 1)[1].split("</script>", 1)[0])


class TestPage(unittest.TestCase):
    def test_build_page_keeps_script_close_inert(self) -> None:
        page = webrev.build_page(PageData("doc.md", "markdown", "a </script><script>alert(1)</script>\n", "n1"))
        data = page.split('id="doc-data">', 1)[1].split("</script>", 1)[0]
        self.assertNotIn("<", data)
        self.assertEqual(json.loads(data)["source"], "a </script><script>alert(1)</script>\n")

    def test_build_page_keeps_placeholder_text_in_document(self) -> None:
        # regression: a document holding a library placeholder had library code spliced into its json
        src = "a /*__WEBREV_HIGHLIGHT__*/ b /*__WEBREV_MARKDOWN_IT__*/ c __WEBREV_TITLE__"
        self.assertEqual(doc_data(webrev.build_page(PageData("page.html", "text", src, "n1")))["source"], src)

    def test_build_page_uses_given_title(self) -> None:
        page = webrev.build_page(PageData("/tmp/x/pr.md", "markdown", "x", "n1", title="PR #12 <draft>"))
        self.assertIn("<title>PR #12 &lt;draft&gt;</title>", page)
        self.assertEqual(doc_data(page)["path"], "/tmp/x/pr.md")

    def test_build_page_escapes_title(self) -> None:
        self.assertIn("<title>&lt;b&gt;.md</title>", webrev.build_page(PageData("dir/<b>.md", "text", "x", "n1")))

    def test_build_page_inlines_library(self) -> None:
        page = webrev.build_page(PageData("a.md", "markdown", "x", "n1"))
        self.assertNotIn("__WEBREV_", page)
        self.assertIn("markdown-it 14.1.0", page)
        self.assertIn("Highlight.js v11.11.1", page)

    def test_build_page_inlines_mermaid_only_for_a_diagram(self) -> None:
        lib = 'globalThis["mermaid"]'
        for src in ("```mermaid\nflowchart LR\n  a --> b\n```\n", "text\n\n   ~~~ mermaid\ngraph TD\n~~~\n",
                    "> ```mermaid\n> graph TD\n> ```\n", "- ```mermaid\n  graph TD\n  ```\n",
                    "1. ```mermaid\n   graph TD\n   ```\n", "```mermaid {x}\ngraph TD\n```\n",
                    "- - ```mermaid\n    graph TD\n    ```\n", "- > ```mermaid\n  > graph TD\n  > ```\n",
                    "> - > ```mermaid\n>   > graph TD\n>   > ```\n", "1. - ```mermaid\n     graph TD\n     ```\n",
                    "```mermaid\u00a0x\ngraph TD\n```\n"):
            page = webrev.build_page(PageData("a.md", "markdown", src, "n1"))
            self.assertIn(lib, page, src)
            self.assertNotIn("__WEBREV_", page)
        for kind, src in (("markdown", "```python\nmermaid = 1\n```\n"), ("markdown", "say ```mermaid inline\n"),
                          ("markdown", "```mermaid-js\ngraph TD\n```\n"),
                          ("text", "```mermaid\ngraph TD\n```\n")):
            page = webrev.build_page(PageData("a.md", kind, src, "n1"))
            self.assertNotIn(lib, page, src)
            self.assertNotIn("/*__WEBREV_MERMAID__*/", page)

    def test_build_page_inlines_styles_and_shared_script(self) -> None:
        page = webrev.build_page(PageData("a.md", "markdown", "x", "n1"))
        self.assertEqual(page.count(webrev.STYLESHEET.read_text(encoding="utf-8")), 1)
        self.assertEqual(page.count(webrev.SHARED.read_text(encoding="utf-8")), 1)

    def test_build_page_refuses_assets_that_close_their_element(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            for name, attr, texts in (("shared.js", "SHARED", ("a </script> b", "a </SCRIPT> b", "a </Script\n> b")),
                                      ("webrev.css", "STYLESHEET", ("a </style> b", "a </STYLE> b"))):
                bad = Path(d) / name
                for text in texts:
                    bad.write_text(text, encoding="utf-8")
                    with mock.patch.object(webrev, attr, bad), self.assertRaisesRegex(ValueError, f"{name} contains </"):
                        webrev.build_page(PageData("a.md", "markdown", "x", "n1"))

    def test_build_page_keeps_asset_markers_in_title_and_document(self) -> None:
        text = "/*__WEBREV_CSS__*/ /*__WEBREV_SHARED__*/ /*__WEBREV_HIGHLIGHT__*/ /*__WEBREV_MARKDOWN_IT__*/"
        page = webrev.build_page(PageData("a.md", "markdown", text, "n1", title=text))
        self.assertIn(f"<title>{text}</title>", page)
        self.assertEqual(doc_data(page)["source"], text)

    def test_build_page_sets_style(self) -> None:
        page = webrev.build_page(PageData("a.md", "markdown", "x", "n1", style="terminal"))
        self.assertIn('<html data-style="terminal">', page)
        self.assertIn('<html data-style="">', webrev.build_page(PageData("a.md", "markdown", "x", "n1")))

    def test_page_style(self) -> None:
        for env, want in (({}, ""), ({"WEBREV_STYLE": ""}, ""), ({"WEBREV_STYLE": "terminal"}, "terminal")):
            with mock.patch.dict(os.environ, env, clear=True):
                self.assertEqual(webrev.page_style(), want)
        with mock.patch.dict(os.environ, {"WEBREV_STYLE": "Terminal"}), self.assertRaises(ValueError):
            webrev.page_style()

    def test_display_path(self) -> None:
        self.assertEqual(webrev.display_path(Path.cwd() / "docs" / "a.md"), "docs/a.md")
        self.assertEqual(webrev.display_path(Path("/nonexistent-webrev/a.md")), "/nonexistent-webrev/a.md")

    def test_sidebar_shift(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "settings.json"
            cases = [('{"sidebarBackgroundShift": 7}', 0.12), ('{"sidebarBackgroundShift": 2}', -0.18),
                     ('{"sidebarBackgroundShift": 40}', 0.30), ("{}", 0.0), ("not json", 0.0), ("[1]", 0.0)]
            for body, want in cases:
                f.write_text(body)
                self.assertAlmostEqual(webrev.sidebar_shift(f), want)
            self.assertEqual(webrev.sidebar_shift(Path(d) / "missing.json"), 0.0)


class TestOutcome(unittest.TestCase):
    def test_write_backup(self) -> None:
        cases = [("pending", "ABC-1", "pending ABC-1\n"), ("dismissed", "", "dismissed\n"),
                 ("dismissed", '{"notes": []}', 'partial\n{"notes": []}'),
                 ("submitted", "## a.md:1 ( )\nfix\n", "## a.md:1 ( )\nfix\n"), ("submitted", "", "")]
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "out.md"
            for state, text, want in cases:
                webrev.write_backup(f, state, text)
                self.assertEqual(f.read_text(), want)
            self.assertEqual(sorted(x.name for x in Path(d).iterdir()), ["out.md"])

    def test_read_outcome(self) -> None:
        cases = [
            (0, '{"outcome":"submitted","value":"## a.md:1 ( )\\nx\\n"}', "", ("submitted", "## a.md:1 ( )\nx\n")),
            (0, '{"outcome":"submitted","value":""}', "", ("submitted", "")),
            (2, '{"outcome":"dismissed"}', "", ("dismissed", "")),
            (2, '{"outcome":"dismissed","value":"## a.md:1 ( )\\nx\\n"}', "", ("dismissed", "## a.md:1 ( )\nx\n")),
            (1, '{"outcome":"pending"}', "", ("pending", "")),
            (1, "", "error: no such page", ("error", "error: no such page")),
            (0, '{"outcome":"weird"}', "", ("error", 'unexpected outcome: {"outcome":"weird"}')),
        ]
        for rc, out, err, want in cases:
            with mock.patch.object(webrev, "agtermctl", return_value=done(rc, out, err)):
                self.assertEqual(webrev.read_outcome("id"), want)

    def test_exit_for_prints_a_closed_pages_draft(self) -> None:
        out, err = io.StringIO(), io.StringIO()
        with mock.patch("sys.stdout", out), mock.patch("sys.stderr", err):
            self.assertEqual(webrev.exit_for("dismissed", "## a.md:1 ( )\nx\n"), 3)
            self.assertEqual(webrev.exit_for("dismissed", ""), 2)
        self.assertEqual(out.getvalue(), "## a.md:1 ( )\nx\n")
        self.assertEqual(err.getvalue(), "webrev: closed with a draft\nwebrev: dismissed\n")

    def test_wait_outcome_blinks_then_restores(self) -> None:
        pending = done(1, '{"outcome":"pending"}')
        submitted = done(0, '{"outcome":"submitted","value":""}')
        cases = (("right", {}, ["--pane", "right"]), ("", {}, []), ("bogus", {}, []),
                 ("right", {"AGTERM_PANE_ID": "P1"}, ["--pane", "right", "--pane-id", "P1"]),
                 ("", {"AGTERM_PANE_ID": "P1"}, ["--pane-id", "P1"]), ("", {"AGTERM_PANE_ID": ""}, []))
        for pane, env, want in cases:
            with mock.patch.dict(os.environ, env, clear=True), \
                    mock.patch.object(webrev, "agtermctl", side_effect=[done(), pending, submitted, done()]) as m, \
                    mock.patch("time.sleep"):
                self.assertEqual(webrev.wait_outcome("id", "S", pane), ("submitted", ""))
            calls = [c.args for c in m.call_args_list]
            self.assertEqual(calls[0], ("session", "status", "blocked", "--blink", "--target", "S", *want))
            self.assertEqual(calls[-1], ("session", "status", "idle", "--target", "S", *want))

    def marks(self, rows: list, pane: str, token: str) -> list:
        """Wait 60 polls while tree returns rows in turn, the last one repeating; return every agtermctl call."""
        clock = {"now": 100.0}
        trees = iter(rows)
        last = {"node": rows[0]}
        results = iter(range(61))

        def ctl(*args: str) -> subprocess.CompletedProcess[str]:
            if args[0] == "tree":
                last["node"] = next(trees, last["node"])
                return done(0, "nope" if last["node"] is None else json.dumps({"windows": [{"sessions": [last["node"]]}]}))
            if args[1] == "overlay":
                if next(results) == 60:
                    return done(0, '{"outcome":"submitted","value":""}')
                return done(1, '{"outcome":"pending"}')
            return done()

        env = {"AGTERM_WINDOW_ID": "W1", **({"AGTERM_PANE_ID": token} if token else {})}
        with mock.patch.dict(os.environ, env, clear=True), \
                mock.patch.object(webrev, "agtermctl", side_effect=ctl) as m, \
                mock.patch.object(webrev.time, "monotonic", side_effect=lambda: clock["now"]), \
                mock.patch.object(webrev.time, "sleep", side_effect=lambda n: clock.update(now=clock["now"] + n)):
            self.assertEqual(webrev.wait_outcome("id", "S", pane), ("submitted", ""))
        return [c.args for c in m.call_args_list]

    def test_wait_outcome_keeps_its_mark(self) -> None:
        row = {"id": "S", "status": "active", "statusChangedAt": 1.0, "statusPane": "left"}
        right = {**row, "statusPane": "right"}
        unnamed = {k: v for k, v in row.items() if k != "statusPane"}
        # P1 was spawned on the left and now sits on the right
        surfaces = [{"paneID": "P2", "kind": "left"}, {"paneID": "P1", "kind": "right"}]
        cases = (
            ("active and still", "left", "", [row], True),
            ("another pane's active", "left", "", [right], False),
            ("the requested pane's active", "right", "", [right], True),
            ("no pane in the row means left", "", "", [unnamed], True),
            ("already blocked", "left", "", [{**row, "status": "blocked"}], False),
            ("cleared by a visit", "left", "", [{**row, "status": "idle"}], False),
            ("refreshed by a working turn", "left", "", [{**row, "statusChangedAt": float(i)} for i in range(50)], False),
            ("no change time", "left", "", [{**row, "statusChangedAt": None}], False),
            ("unreadable tree", "left", "", [None], False),
            ("no such row", "left", "", [{**row, "id": "other"}], False),
            ("a row that is not an object", "left", "", ["row"], False),
            ("swapped: its own mark is on the right now", "left", "P1", [{**right, "surfaces": surfaces}], True),
            ("swapped: the other pane's active is on the left now", "left", "P1", [{**row, "surfaces": surfaces}], False),
            ("a token of a pane that is gone", "left", "P9", [{**row, "surfaces": surfaces}], False),
        )
        for name, pane, token, rows, remarked in cases:
            with self.subTest(name):
                calls = self.marks(rows, pane, token)
                blocked = [c for c in calls if c[:3] == ("session", "status", "blocked")]
                self.assertEqual(len(blocked) > 1, remarked)
                self.assertEqual(set(blocked), {blocked[0]})
                self.assertIn(("tree", "--json", "--window", "W1"), calls)

    def test_wait_outcome_restores_on_interrupt(self) -> None:
        with mock.patch.dict(os.environ, {}, clear=True), \
                mock.patch.object(webrev, "agtermctl", side_effect=[done(), KeyboardInterrupt, done()]) as m, \
                self.assertRaises(KeyboardInterrupt):
            webrev.wait_outcome("id", "S", "")
        self.assertEqual(m.call_args_list[-1].args, ("session", "status", "idle", "--target", "S"))

    def test_wait_outcome_restores_on_sigterm(self) -> None:
        before = signal.getsignal(signal.SIGTERM)

        def ctl(*args: str) -> subprocess.CompletedProcess[str]:
            if args[1] == "overlay":
                os.kill(os.getpid(), signal.SIGTERM)
                return done(1, '{"outcome":"pending"}')
            return done()

        with mock.patch.dict(os.environ, {}, clear=True), mock.patch.object(webrev, "agtermctl", side_effect=ctl) as m, \
                mock.patch("time.sleep"), self.assertRaises(SystemExit) as e:
            webrev.wait_outcome("id", "S", "left")
        self.assertEqual(e.exception.code, 143)
        self.assertEqual(m.call_args_list[-1].args, ("session", "status", "idle", "--target", "S", "--pane", "left"))
        self.assertIs(signal.getsignal(signal.SIGTERM), before)

    def test_wait_outcome_restores_on_sighup(self) -> None:
        # a hangup unwinds like SIGTERM, so a running --on-send hook is killed by its finally too
        before = signal.getsignal(signal.SIGHUP)

        def ctl(*args: str) -> subprocess.CompletedProcess[str]:
            if args[1] == "overlay":
                os.kill(os.getpid(), signal.SIGHUP)
                return done(1, '{"outcome":"pending"}')
            return done()

        with mock.patch.dict(os.environ, {}, clear=True), mock.patch.object(webrev, "agtermctl", side_effect=ctl) as m, \
                mock.patch("time.sleep"), self.assertRaises(SystemExit) as e:
            webrev.wait_outcome("id", "S", "left")
        self.assertEqual(e.exception.code, 129)
        self.assertEqual(m.call_args_list[-1].args, ("session", "status", "idle", "--target", "S", "--pane", "left"))
        self.assertIs(signal.getsignal(signal.SIGHUP), before)

    def test_wait_outcome_keeps_an_inherited_ignore(self) -> None:
        # a waiter started under nohup (or with SIGTERM ignored) keeps waiting through the signal it was told to ignore
        for sig in (signal.SIGHUP, signal.SIGTERM):
            with self.subTest(sig=sig.name):
                before = signal.signal(sig, signal.SIG_IGN)
                replies = iter([done(1, '{"outcome":"pending"}'), done(0, '{"outcome":"submitted","value":""}')])

                def ctl(*args: str, sig: signal.Signals = sig, replies: object = replies) -> subprocess.CompletedProcess[str]:
                    if args[1] == "overlay":
                        os.kill(os.getpid(), sig)
                        return next(replies)
                    return done()

                try:
                    with mock.patch.dict(os.environ, {}, clear=True), mock.patch.object(webrev, "agtermctl", side_effect=ctl), \
                            mock.patch("time.sleep"):
                        self.assertEqual(webrev.wait_outcome("id", "S", "left"), ("submitted", ""))
                    self.assertIs(signal.getsignal(sig), signal.SIG_IGN)
                finally:
                    signal.signal(sig, before)


class TestControl(unittest.TestCase):
    def test_agtermctl_command(self) -> None:
        cases = [
            ({}, ["agtermctl", "tree", "--json"]),
            ({"AGTERMCTL": "", "AGTERM_SOCKET": ""}, ["agtermctl", "tree", "--json"]),
            ({"AGTERMCTL": "/opt/bin/agtermctl"}, ["/opt/bin/agtermctl", "tree", "--json"]),
            ({"AGTERM_SOCKET": "/tmp/a.sock"}, ["agtermctl", "tree", "--json", "--socket", "/tmp/a.sock"]),
        ]
        for env, want in cases:
            with mock.patch.dict(os.environ, env, clear=True), \
                    mock.patch("subprocess.run", return_value=done()) as run:
                webrev.agtermctl("tree", "--json")
            self.assertEqual(run.call_args.args[0], want, env)

    def test_page_zoom(self) -> None:
        tree = {"windows": [{"sessions": [{"htmlOverlays": [{"id": "other", "zoom": 2}, {"id": "P", "zoom": 1.25}]}]}]}
        cases = ((json.dumps(tree), 1.25), (json.dumps({"windows": []}), 1.0), ("not json", 1.0),
                 (json.dumps({"htmlOverlays": [{"id": "P"}]}), 1.0), (json.dumps({"htmlOverlays": [{"id": "P", "zoom": "2"}]}), 1.0))
        for out, want in cases:
            with mock.patch.object(webrev, "agtermctl", return_value=done(0, out)):
                self.assertEqual(webrev.page_zoom("P"), want, out)

    def test_page_zoom_scopes_tree_to_window(self) -> None:
        for env, want in (({"AGTERM_WINDOW_ID": "W1"}, ("tree", "--json", "--window", "W1")),
                          ({"AGTERM_WINDOW_ID": ""}, ("tree", "--json")), ({}, ("tree", "--json"))):
            with mock.patch.dict(os.environ, env, clear=True), \
                    mock.patch.object(webrev, "agtermctl", return_value=done(0, "{}")) as m:
                webrev.page_zoom("P")
            self.assertEqual(m.call_args.args, want, env)

    def test_zoom_fit(self) -> None:
        cases = ((1.0, None), (0.0, None), (1.5, ["--width", "1263", "--height", "255"]), (0.8, ["--width", "674", "--height", "136"]))
        for zoom, want in cases:
            with mock.patch.object(webrev, "page_zoom", return_value=zoom), \
                    mock.patch.object(webrev, "agtermctl", return_value=done()) as m:
                webrev.zoom_fit("P", "S", 842, 170)
            if want is None:
                m.assert_not_called()
                continue
            args = list(m.call_args.args)
            self.assertEqual(args[:5], ["session", "overlay", "resize", "--size-percent", "95"])
            self.assertEqual(args[5:9], want)
            self.assertEqual(args[9:], ["--target", "S"])


class TestReview(unittest.TestCase):
    def test_size_percent(self) -> None:
        self.assertEqual(webrev.size_percent("60"), 60)
        self.assertEqual(webrev.size_percent("1"), 1)
        for bad in ("0", "101"):
            with self.assertRaises(argparse.ArgumentTypeError):
                webrev.size_percent(bad)
        with self.assertRaises(ValueError):
            webrev.size_percent("big")

    def test_review_open_args(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            doc = Path(d) / "a.md"
            doc.write_text("x\n", encoding="utf-8")
            for pane, has, lacks in (("right", ["--pane", "right"], "--size-percent"), (None, ["--size-percent", "60"], "--pane")):
                with mock.patch.dict(os.environ, {"AGTERM_SESSION_ID": "S"}), \
                        mock.patch.object(webrev, "agtermctl", return_value=done(1, "", "boom")) as m:
                    self.assertEqual(webrev.review(doc, ReviewOptions(pane, None, "", 60)), 1)
                args = list(m.call_args.args)
                i = args.index(has[0])
                self.assertEqual(args[i:i + 2], has)
                self.assertNotIn(lacks, args)

    def test_review_open_args_fit(self) -> None:
        cases = (("draft.txt", "fix(x): subject\n\nbody line\n", ["--width", "674", "--height", "189"]),
                 ("draft.txt", "fix(x): subject\n\n" + "x" * 91 + "\n", ["--width", "935", "--height", "189"]),
                 ("comment.md", "short note\n", ["--width", "674", "--height", "151"]))
        with tempfile.TemporaryDirectory() as d:
            for name, body, want in cases:
                doc = Path(d) / name
                doc.write_text(body, encoding="utf-8")
                with mock.patch.dict(os.environ, {"AGTERM_SESSION_ID": "S"}), \
                        mock.patch.object(webrev, "agtermctl", return_value=done(1, "", "boom")) as m:
                    self.assertEqual(webrev.review(doc, ReviewOptions(fit=True)), 1)
                args = list(m.call_args.args)
                i = args.index("--size-percent")
                self.assertEqual(args[i:i + 6], ["--size-percent", "95", *want])
                self.assertNotIn("--pane", args)

    def test_fit_rows(self) -> None:
        cases = [("", 80, 1), ("a", 80, 1), ("a\n", 80, 1), ("a\n\n", 80, 2), ("a\n\nb\n", 80, 3),
                 ("x" * 80 + "\n", 80, 1), ("x" * 81 + "\n", 80, 2), ("x" * 161, 80, 3), ("a\r\nb\r\n", 80, 2),
                 ("x" * 150, 100, 2), ("x" * 150, 60, 3), ("\t" + "x" * 55, 60, 2)]
        for src, cols, want in cases:
            self.assertEqual(webrev.fit_rows(src, cols), want, repr((src, cols)))

    def test_fit_columns(self) -> None:
        cases = [("short\n", 60), ("x" * 72 + "\nshort\n", 72), ("subject\n\n" + "x" * 91 + "\n", 91),
                 ("x" * 400 + "\n", 100), ("", 60), ("\t\t" + "x" * 58 + "\n", 74)]
        for src, want in cases:
            self.assertEqual(webrev.fit_columns(src), want, repr(src[:10]))

    def test_fit_size(self) -> None:
        self.assertEqual(webrev.fit_size("a\n"), (674, 151))
        self.assertEqual(webrev.fit_size("a\n\nb\n"), (674, 189))
        self.assertEqual(webrev.fit_size("x" * 91 + "\n"), (935, 151))
        self.assertEqual(webrev.fit_size("x" * 250 + "\n\nend\n"), (1010, 227))
        self.assertEqual(webrev.fit_size("a\n", []), (674, 151))
        self.assertEqual(webrev.fit_size("a\n", [{"kind": "remark", "text": "ok"}]), (674, 211))

    def test_fit_cards_cover_measured_heights(self) -> None:
        measured = [
            ({"kind": "remark", "text": "what a save publishes: the commit and a push"}, 51),
            ({"kind": "question", "text": "Post this review as", "options": [{"label": "Approve"}, {"label": "Comment"}]}, 107),
            ({"kind": "question", "text": "Post this review as", "options": [
                {"label": "Approve"}, {"label": "Comment"}, {"label": "Request changes"},
                {"label": "Keep as a draft, do not post"}]}, 158),
            ({"kind": "question", "text": "Push branch x (3 commits) and open the PR?", "multi": True, "options": [
                {"label": "Push and open the PR", "description": "publishes the branch"},
                {"label": "Merge once CI is green", "description": "squash"}]}, 162),
            ({"kind": "question", "text": "Merge after approving: this is a much longer card text that should wrap "
              "onto more than one row at the fit width of sixty columns or so", "options": [
                  {"label": "Squash and merge", "description": "3 commits, squash recommended because review fixes "
                   "are in the branch history"}, {"label": "Don't merge"}]}, 165),
        ]
        for card, height in measured:
            got = webrev.fit_cards([card], 60)
            self.assertGreaterEqual(got, height, card["text"][:30])
            self.assertLessEqual(got, height + 40, card["text"][:30])
        self.assertEqual(webrev.fit_cards([], 60), 0)
        one = webrev.fit_cards([{"kind": "remark", "text": "a"}], 60)
        self.assertEqual(webrev.fit_cards([{"kind": "remark", "text": "a\nb\nc\nd\ne\nf\ng\nh"}], 60),
                         one + 7 * webrev.FIT_CARD_ROW_HEIGHT)

    def test_review_fit_counts_cards(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            md, notes = Path(d) / "comment.md", Path(d) / "n.json"
            md.write_text("short note\n", encoding="utf-8")
            notes.write_text(json.dumps([{"kind": "question", "lines": "1", "text": "post it?",
                                          "options": [{"label": "Post"}, {"label": "Hold"}]}]), encoding="utf-8")
            with mock.patch.dict(os.environ, {"AGTERM_SESSION_ID": "S"}), \
                    mock.patch.object(webrev, "agtermctl", return_value=done(1, "", "boom")) as m:
                self.assertEqual(webrev.review(md, ReviewOptions(fit=True, notes=notes)), 1)
            args = list(m.call_args.args)
            i = args.index("--size-percent")
            self.assertEqual(args[i:i + 6], ["--size-percent", "95", "--width", "674", "--height", "267"])

    def test_review_fit_rescales_after_open(self) -> None:
        opened = done(0, json.dumps({"result": {"pageID": "P"}}))
        with tempfile.TemporaryDirectory() as d:
            doc = Path(d) / "draft.txt"
            doc.write_text("fix(x): subject\n\nbody line\n", encoding="utf-8")
            for fit, calls in ((True, [mock.call("P", "S", 674, 189)]), (False, [])):
                with mock.patch.dict(os.environ, {"AGTERM_SESSION_ID": "S"}), \
                        mock.patch.object(webrev, "agtermctl", return_value=opened), \
                        mock.patch.object(webrev, "wait_outcome", return_value=("dismissed", "")), \
                        mock.patch.object(webrev, "zoom_fit") as z:
                    self.assertEqual(webrev.review(doc, ReviewOptions(fit=fit)), 2)
                self.assertEqual(z.call_args_list, calls)

    def test_review_fit_falls_back_to_percent_when_points_are_refused(self) -> None:
        opened = done(0, json.dumps({"result": {"pageID": "P"}}))
        refusals = ('{"error":"--width\\/--height are not supported for an overlay shown on another Mac","ok":false}',
                    ('{"error":"--width\\/--height are not supported for an overlay this Mac shows for another Mac; '
                     'resize it on that Mac","ok":false}'))
        with tempfile.TemporaryDirectory() as d:
            doc = Path(d) / "draft.txt"
            doc.write_text("fix(x): subject\n\nbody line\n", encoding="utf-8")
            for reply in refusals:
                with mock.patch.dict(os.environ, {"AGTERM_SESSION_ID": "S"}), \
                        mock.patch.object(webrev, "agtermctl", side_effect=[done(1, reply), opened]) as m, \
                        mock.patch.object(webrev, "wait_outcome", return_value=("dismissed", "")), \
                        mock.patch.object(webrev, "zoom_fit") as z:
                    self.assertEqual(webrev.review(doc, ReviewOptions(fit=True)), 2, reply)
                retry = list(m.call_args_list[1].args)
                i = retry.index("--size-percent")
                self.assertEqual(retry[i:i + 2], ["--size-percent", "95"])
                self.assertNotIn("--width", retry)
                self.assertNotIn("--height", retry)
                self.assertEqual(z.call_args_list, [])

    def test_review_fit_keeps_other_open_failures(self) -> None:
        fails = ('{"error":"no such session","ok":false}',
                 '{"error":"session.overlay.open: --width\\/--height need --size-percent","ok":false}')
        with tempfile.TemporaryDirectory() as d:
            doc = Path(d) / "draft.txt"
            doc.write_text("fix(x): subject\n", encoding="utf-8")
            for reply in fails:
                with mock.patch.dict(os.environ, {"AGTERM_SESSION_ID": "S"}), \
                        mock.patch.object(webrev, "agtermctl", return_value=done(1, reply)) as m:
                    self.assertEqual(webrev.review(doc, ReviewOptions(fit=True)), 1, reply)
                self.assertEqual(m.call_count, 1, reply)

    def test_review_writes_backup(self) -> None:
        opened = done(0, json.dumps({"result": {"pageID": "P"}}))
        cases = ((("submitted", "## a.md:1 ( )\nx\n"), "## a.md:1 ( )\nx\n"), (("submitted", ""), ""),
                 (("dismissed", ""), "dismissed\n"), (("dismissed", "## a.md:1 ( )\nx\n"), "partial\n## a.md:1 ( )\nx\n"),
                 (("error", "boom"), "pending P\n"))
        with tempfile.TemporaryDirectory() as d:
            doc = Path(d) / "a.md"
            doc.write_text("x\n", encoding="utf-8")
            for outcome, want in cases:
                out = Path(d) / "result"
                out.unlink(missing_ok=True)
                seen = []

                def wait(*_: str, out: Path = out, seen: list = seen, outcome: tuple = outcome) -> tuple[str, str]:
                    seen.append(out.read_text())
                    return outcome

                with mock.patch.dict(os.environ, {"AGTERM_SESSION_ID": "S"}), \
                        mock.patch.object(webrev, "agtermctl", return_value=opened), \
                        mock.patch.object(webrev, "wait_outcome", side_effect=wait), mock.patch("sys.stdout"), mock.patch("sys.stderr"):
                    webrev.review(doc, ReviewOptions(output=out))
                self.assertEqual(seen, ["pending P\n"], outcome)
                self.assertEqual(out.read_text(), want, outcome)

    def test_main_usage_errors_exit_1(self) -> None:
        for argv in (["review", "a.md", "--size", "0"], ["review", "a.md", "--size", "abc"], ["review", "a.md", "--bogus"],
                     ["review", "a.md", "--pane", "top"], ["review"], []):
            with mock.patch.object(sys, "argv", ["webrev.py", *argv]), mock.patch("sys.stderr"), \
                    mock.patch.object(webrev, "review") as m, self.assertRaises(SystemExit) as e:
                webrev.main()
            self.assertEqual(e.exception.code, 1, argv)
            m.assert_not_called()

    def test_main_refuses_fit_with_size_or_pane(self) -> None:
        for extra in (["--size", "60"], ["--size", "95"], ["--pane", "right"]):
            with mock.patch.object(sys, "argv", ["webrev.py", "review", "draft.txt", "--fit", *extra]), \
                    mock.patch("sys.stderr"), mock.patch.object(webrev, "review") as m:
                self.assertEqual(webrev.main(), 1)
            m.assert_not_called()
        for argv, want in ((["--fit"], ReviewOptions(fit=True)), (["--size", "60"], ReviewOptions(size=60)),
                           ([], ReviewOptions())):
            with mock.patch.object(sys, "argv", ["webrev.py", "review", "draft.txt", *argv]), \
                    mock.patch.object(webrev, "review", return_value=0) as m:
                self.assertEqual(webrev.main(), 0)
            self.assertEqual(m.call_args.args[1], want)


class TestNotes(unittest.TestCase):
    def test_load_notes(self) -> None:
        items = [
            {"kind": "question", "text": "cache where?", "lines": "2-3",
             "options": [{"label": "sqlite", "description": "survives restarts", "recommended": True},
                         {"label": "memory", "recommended": False}]},
            {"kind": "question", "text": "which?", "lines": "1", "options": [{"label": "a", "checked": True}, {"label": "b", "checked": False}],
             "multi": True},
            {"kind": "remark", "text": "not sure about 5s", "lines": "4"},
            {"kind": "change", "text": "dropped task 4", "lines": None},
            {"kind": "question", "text": "split it?", "lines": "1-4"},
        ]
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "notes.json"
            f.write_text(json.dumps(items), encoding="utf-8")
            got = webrev.load_notes(f, "a\nb\nc\nd\n")
            self.assertEqual([n.id for n in got], ["A1", "A2", "A3", "A4", "A5"])
            self.assertEqual(got[0], webrev.AgentNote("A1", "question", "cache where?", [2, 3], [
                {"label": "sqlite", "description": "survives restarts", "recommended": True}, {"label": "memory", "description": ""}]))
            self.assertEqual((got[1].lines, got[1].multi), ([1, 1], True))
            self.assertEqual(got[1].options, [{"label": "a", "description": "", "checked": True}, {"label": "b", "description": ""}])
            self.assertEqual((got[2].kind, got[2].lines, got[2].options, got[2].multi), ("remark", [4, 4], [], False))
            self.assertEqual((got[3].kind, got[3].lines), ("change", []))
            for src in ("a\nb\nc\nd\n", "a\nb\nc\nd"):
                f.write_text(json.dumps([{"kind": "remark", "text": "last", "lines": "4"}]), encoding="utf-8")
                self.assertEqual(webrev.load_notes(f, src)[0].lines, [4, 4], repr(src))
            f.write_text(json.dumps([{"kind": "remark", "text": "t", "lines": "2"}]), encoding="utf-8")
            self.assertEqual(webrev.load_notes(f, "a\u2028x\nb\n")[0].lines, [2, 2])
            f.write_text(json.dumps([{"kind": "remark", "text": "t", "lines": "3"}]), encoding="utf-8")
            self.assertRaises(ValueError, webrev.load_notes, f, "a\u2028x\nb\n")
            f.write_text(json.dumps([{"kind": "remark", "text": "t", "lines": "1"}]), encoding="utf-8")
            self.assertRaises(ValueError, webrev.load_notes, f, "")

    def test_load_notes_rejects_bad_files(self) -> None:
        ok = {"kind": "remark", "text": "t", "lines": "1"}
        q = {"kind": "question", "text": "t", "lines": "1"}
        cases = [
            ("not json", "notes"), (json.dumps({"kind": "remark"}), "non-empty JSON array"), ("[]", "non-empty JSON array"),
            (json.dumps([ok, "x"]), "A2: must be an object"),
            (json.dumps([{**ok, "line": "1"}]), "A1: unknown key line"),
            (json.dumps([{**q, "options": [{"label": "a", "desc": "x"}]}]), "A1: unknown option key desc"),
            (json.dumps([{"text": "t", "lines": "1"}]), "A1: missing kind"),
            (json.dumps([{"kind": "remark", "lines": "1"}]), "A1: missing text"),
            (json.dumps([{"kind": "remark", "text": "t"}]), "A1: missing lines"),
            (json.dumps([{**ok, "kind": "note"}]), "A1: kind must be question, remark or change"),
            (json.dumps([{**ok, "text": "  \n"}]), "A1: text must be a non-blank string"),
            (json.dumps([{**ok, "text": 5}]), "A1: text must be a non-blank string"),
            (json.dumps([{**ok, "lines": 3}]), "A1: lines must be"),
            (json.dumps([{**ok, "lines": "0"}]), "A1: lines 0 is outside 1..3"),
            (json.dumps([{**ok, "lines": "3-2"}]), "A1: lines 3-2 is outside 1..3"),
            (json.dumps([{**ok, "lines": "2-4"}]), "A1: lines 2-4 is outside 1..3"),
            (json.dumps([{**ok, "lines": "1,2"}]), "A1: lines must be"),
            (json.dumps([{**ok, "options": [{"label": "a"}]}]), "A1: options need kind question"),
            (json.dumps([{**ok, "kind": "change", "options": [{"label": "a"}]}]), "A1: options need kind question"),
            (json.dumps([{**q, "options": []}]), "A1: options must be a non-empty array"),
            (json.dumps([{**q, "options": ["a"]}]), "A1: each option must be an object"),
            (json.dumps([{**q, "options": [{"label": " "}]}]), "A1: option label must be a non-blank string"),
            (json.dumps([{**q, "options": [{"label": 1}]}]), "A1: option label must be a non-blank string"),
            (json.dumps([{**q, "options": [{"label": "a", "description": 2}]}]), "A1: option description must be a string"),
            (json.dumps([{**q, "options": [{"label": "a"}, {"label": "a"}]}]), "A1: duplicate option label a"),
            (json.dumps([{**q, "multi": True}]), "A1: multi needs options"),
            (json.dumps([{**q, "options": [{"label": "a"}], "multi": "yes"}]), "A1: multi must be true or false"),
            (json.dumps([{**q, "options": [{"label": "a", "recommended": "yes"}]}]), "A1: option recommended must be true or false"),
            (json.dumps([{**q, "options": [{"label": "a", "recommended": True}, {"label": "b", "recommended": True}]}]),
             "A1: only one option can be recommended"),
            (json.dumps([{**q, "options": [{"label": "a", "checked": 1}], "multi": True}]), "A1: option checked must be true or false"),
            (json.dumps([{**q, "options": [{"label": "a", "checked": True}]}]), "A1: checked needs multi"),
        ]
        with tempfile.TemporaryDirectory() as d:
            doc = Path(d) / "a.md"
            doc.write_text("x\ny\nz\n", encoding="utf-8")
            notes = Path(d) / "notes.json"
            for body, want in cases:
                notes.write_text(body, encoding="utf-8")
                with mock.patch.dict(os.environ, {"AGTERM_SESSION_ID": "S"}), \
                        mock.patch.object(webrev, "agtermctl") as m, self.assertRaisesRegex(ValueError, re.escape(want)):
                    webrev.review(doc, ReviewOptions(notes=notes))
                m.assert_not_called()
            with mock.patch.dict(os.environ, {"AGTERM_SESSION_ID": "S"}), mock.patch.object(webrev, "agtermctl") as m, \
                    self.assertRaises(FileNotFoundError):
                webrev.review(doc, ReviewOptions(notes=Path(d) / "missing.json"))
            m.assert_not_called()

    def test_build_page_with_notes(self) -> None:
        n = webrev.AgentNote("A1", "question", "use </script> here?", [1, 1], [{"label": "<b>yes</b>", "description": ""}])
        page = webrev.build_page(PageData("a.md", "markdown", "x\n", "n1", agent_notes=[n]))
        data = page.split('id="doc-data">', 1)[1].split("</script>", 1)[0]
        self.assertNotIn("<", data)
        self.assertEqual(json.loads(data)["agent_notes"], [
            {"id": "A1", "kind": "question", "text": "use </script> here?", "lines": [1, 1],
             "options": [{"label": "<b>yes</b>", "description": ""}], "multi": False}])
        self.assertEqual(doc_data(webrev.build_page(PageData("a.md", "markdown", "x\n", "n1")))["agent_notes"], [])

    def test_render_with_notes(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "a.md").write_text("x\ny\n", encoding="utf-8")
            (Path(d) / "n.json").write_text(json.dumps([{"kind": "remark", "text": "hm", "lines": "2"}]), encoding="utf-8")
            out = Path(d) / "page.html"
            webrev.render(Path(d) / "a.md", out, notes=Path(d) / "n.json")
            got = doc_data(out.read_text(encoding="utf-8"))["agent_notes"]
            self.assertEqual([(n["id"], n["lines"]) for n in got], [("A1", [2, 2])])

    def test_main_notes_args(self) -> None:
        with mock.patch.object(sys, "argv", ["webrev.py", "review", "a.md", "--notes", "n.json"]), \
                mock.patch.object(webrev, "review", return_value=0) as m:
            self.assertEqual(webrev.main(), 0)
        self.assertEqual(m.call_args.args[1], ReviewOptions(notes=Path("n.json")))
        with mock.patch.object(sys, "argv", ["webrev.py", "render", "a.md", "out.html", "--notes", "n.json"]), \
                mock.patch.object(webrev, "render") as m:
            self.assertEqual(webrev.main(), 0)
        self.assertEqual(m.call_args.args, (Path("a.md"), Path("out.html"), "", Path("n.json")))
        with mock.patch.object(sys, "argv", ["webrev.py", "review", "a.md", "--notes", "n.json", "--fit"]), \
                mock.patch.object(webrev, "review", return_value=0) as m:
            self.assertEqual(webrev.main(), 0)
        self.assertEqual(m.call_args.args[1], ReviewOptions(fit=True, notes=Path("n.json")))

    def test_review_with_notes_passes_json_result(self) -> None:
        result = '{"path": "a.md", "notes": [], "replies": [{"id": "A1", "lines": "1", "picks": [], "text": "ok"}]}'
        opened = done(0, json.dumps({"result": {"pageID": "P"}}))
        with tempfile.TemporaryDirectory() as d:
            doc = Path(d) / "a.md"
            doc.write_text("x\n", encoding="utf-8")
            notes = Path(d) / "n.json"
            notes.write_text(json.dumps([{"kind": "question", "text": "q", "lines": "1"}]), encoding="utf-8")
            backup = Path(d) / "result"
            out = io.StringIO()
            with mock.patch.dict(os.environ, {"AGTERM_SESSION_ID": "S"}), \
                    mock.patch.object(webrev, "agtermctl", return_value=opened), \
                    mock.patch.object(webrev, "wait_outcome", return_value=("submitted", result)), \
                    mock.patch("sys.stdout", out), mock.patch("sys.stderr"):
                self.assertEqual(webrev.review(doc, ReviewOptions(output=backup, notes=notes)), 0)
            self.assertEqual(out.getvalue(), result)
            self.assertEqual(backup.read_text(encoding="utf-8"), result)

    def test_result_passes_json_result(self) -> None:
        value = '{"path": "a.md", "notes": [], "replies": []}'
        out = io.StringIO()
        reply = done(0, json.dumps({"outcome": "submitted", "value": value}))
        with mock.patch.object(webrev, "agtermctl", return_value=reply), mock.patch("sys.stdout", out):
            self.assertEqual(webrev.result("P"), 0)
        self.assertEqual(out.getvalue(), value)


class TestHtmlAnchors(unittest.TestCase):
    def test_stamp_first_attribute(self) -> None:
        out, anchors = HtmlAnchors('<p class="x" data-webrev-a="9">a\nb</p>', "N").stamp()
        self.assertEqual(out, CSP_META + '<p data-webrev-a="0" class="x" data-webrev-a="9">a\nb</p><!--webrev-N-e0-->')
        self.assertEqual(anchors, [Anchor(1, 1, 2, 1)])

    def test_ranges(self) -> None:
        cases = [
            ("<div>\n<p>a</p>\n</div>", [Anchor(1, 1, 3, 2), Anchor(2, 2, 2, 2)]),
            ('<div\n class="x">\n</div>', [Anchor(1, 2, 3, 1)]),
            ("<div>\n<br>\n<div/>\n</div>", [Anchor(1, 1, 4, 3), Anchor(2, 2), Anchor(3, 3)]),
            ("<ul>\n<li>a\n<li>b\n</ul>", [Anchor(1, 1, 4, 3), Anchor(2, 2), Anchor(3, 3)]),
            ("<div>\n<table><tr><td>\n</div>\nx</td></tr></table>\n</div>",
             [Anchor(1, 1, 3, 4), Anchor(2, 2), Anchor(2, 2), Anchor(2, 2)]),
            ("</p>\n<p>x</p>", [Anchor(2, 2, 2, 1)]),
            ("<p>a</p\n>\n<p>b</p>", [Anchor(1, 1, 2, 1), Anchor(3, 3, 3, 2)]),
            ("<div>\n<p>a&#8212and</p>\n<p>b &# c</p>\n</div>",
             [Anchor(1, 1, 4, 3), Anchor(2, 2, 2, 2), Anchor(3, 3, 3, 3)]),
            ("<div>\n<p>a <![ b</p>\n<p><![alt](x)</p>\n</div>", [Anchor(1, 1, 4, 3), Anchor(2, 2), Anchor(3, 3)]),
        ]
        for src, want in cases:
            self.assertEqual(HtmlAnchors(src, "N").stamp()[1], want, src)

    def test_leave_template_unstamped(self) -> None:
        div, after = Anchor(1, 1, 5, 2), Anchor(4, 4, 4, 2)
        for inner in ("<p>x</p>", "<li>x", "</div></p>", "<template><p>x</template></div><p>y</p>"):
            src = f"<div>\n<template>{inner}</template>\n\n<p>a</p>\n</div>"
            out, anchors = HtmlAnchors(src, "N").stamp()
            self.assertEqual(anchors, [div, after], src)
            self.assertIn(f"<template>{inner}</template>", out)

    def test_marker_follows_end_tag(self) -> None:
        for src, want in (("<p>a</p>b", '<p data-webrev-a="0">a</p><!--webrev-N-e0-->b'),
                          ("<p>a</p >b", '<p data-webrev-a="0">a</p ><!--webrev-N-e0-->b'),
                          ("<p>a<div/></div>", '<p data-webrev-a="0">a<div data-webrev-a="1"/></div>')):
            self.assertEqual(HtmlAnchors(src, "N").stamp()[0], CSP_META + want, src)

    def test_leave_raw_text_unstamped(self) -> None:
        src = ("<script>if (a<b) x='<p>'</script><style>p>a{}</style><xmp><b>x</b></xmp>"
               "<textarea><i>t</i></textarea><title><u>u</u></title><iframe><b>f</b></iframe>"
               "<noembed><b>e</b></noembed><noframes><b>n</b></noframes>")
        out, anchors = HtmlAnchors(src, "N").stamp()
        self.assertEqual(len(anchors), 8)
        for inner in ("x='<p>'", "<b>x</b>", "<i>t</i>", "<u>u</u>", "<b>f</b>", "<b>e</b>", "<b>n</b>"):
            self.assertIn(inner, out)

    def test_neutralize(self) -> None:
        cases = [
            ('<link rel="preconnect" rel="stylesheet" href="x">', True),
            ('<link rel="Preload stylesheet" href="x">', True),
            ("<link rel=dns-prefetch href=x>", True),
            ('<link rel="stylesheet" href="x">', False),
            ('<meta http-equiv="Refresh" content="0;url=x">', True),
            ('<meta http-equiv="content-type" content="text/html">', False),
            ('<base href="x">', True),
            ('<model src="x">', True),
            ('<MODEL environmentmap="x">', True),
        ]
        for tag, removed in cases:
            out, anchors = HtmlAnchors(tag + "\n<p>x</p>", "N").stamp()
            self.assertEqual(f"<{tag[1:].split()[0]}" not in out.removeprefix(CSP_META), removed, tag)
            self.assertEqual(len(anchors), 1 if removed else 2, tag)
        out, anchors = HtmlAnchors("<link\nrel=preload href=x>\n<p>x</p>", "N").stamp()
        self.assertEqual(out, CSP_META + '\n\n<p data-webrev-a="0">x</p><!--webrev-N-e0-->')
        self.assertEqual(anchors, [Anchor(3, 3, 3, 1)])

    def test_neutralize_where_htmlparser_reads_text(self) -> None:
        # a browser reads these as live tags while HTMLParser reads them as text, a comment or raw text
        cases = [
            "<p>a</p><![CDATA[ > <link rel=preconnect href=https://x/> ]]>",
            "<svg><style><p><link rel=preconnect href=https://x/></style></svg>",
            '<svg><title><link rel="preconnect" href="https://x/"></title></svg>',
            "<script><!-- <script> </script> <!-- </script>\n<LINK REL=preconnect href=https://x/>\n<!-- -->",
            '<svg><style><p><meta http-equiv=refresh content="0; url=https://x/"></style></svg>',
            "<textarea><base href=https://x/></textarea>",
            '<p title="<link rel=preconnect href=https://x/>">a</p>',
            "<li<base>nk rel=preconnect href=https://x/>",
            "<link <base>rel=preconnect href=https://x/>",
            "<li<ba<base>se>nk rel=preconnect href=https://x/>",
            '<me<base>ta http-equiv=refresh content="0;url=https://x/">',
            "<ba<base>se href=https://x/>",
            "<li<link rel=dns-prefetch href=y>nk rel=preconnect href=https://x/>",
        ]
        for src in cases:
            out = HtmlAnchors(src, "N").stamp()[0]
            self.assertNotIn("https://x/", out, src)
            self.assertEqual(out.count("\n"), src.count("\n") + CSP_META.count("\n"), src)

    def test_refuse_deep_splices(self) -> None:
        # each pass exposes one new base, so an unbounded rescan is quadratic in the nesting depth
        self.assertEqual(HtmlAnchors("<ba" * 3 + "<base>" + "se>" * 3, "N").stamp()[0], CSP_META)
        for depth in (4, 100000):
            with self.assertRaisesRegex(ValueError, "too deep"):
                HtmlAnchors("<ba" * depth + "<base>" + "se>" * depth, "N")

    def test_scan_budget(self) -> None:
        # each unclosed opening scans to the end of the page, so many of them made one pass quadratic
        with self.assertRaisesRegex(ValueError, "too many unclosed tag openings"):
            HtmlAnchors("<link " * 50000, "N")
        _, anchors = HtmlAnchors('<link rel="stylesheet" href="x">\n' * 20000 + "<p>x</p>", "N").stamp()
        self.assertEqual(len(anchors), 20001)

    def test_refuse_hint_exposed_by_stamping(self) -> None:
        # an anchor's quote closes the title where HTMLParser saw a <b> inside it, so rel=preconnect goes live
        src = '<svg><style><p><link title="</style><b rel=preconnect href=https://x/>" rel=stylesheet>'
        with self.assertRaisesRegex(ValueError, "would load past"):
            HtmlAnchors(src, "N").stamp()

    def test_tag_attrs(self) -> None:
        cases = [
            (' rel=preconnect href=x>', 23, [("rel", "preconnect"), ("href", "x")]),
            (' REL="a>b" href=\'c d\'>', 22, [("rel", "a>b"), ("href", "c d")]),
            (' rel = "dns-prefetch" / >', 25, [("rel", "dns-prefetch")]),
            (' rel="x"href=y>', 15, [("rel", "x"), ("href", "y")]),
            (' a"b=c rel=&#112;reconnect>', 27, [('a"b', "c"), ("rel", "preconnect")]),
            (' =x rel>', 8, [("=x", ""), ("rel", "")]),
            (' rel=>', 6, [("rel", "")]),
            (' rel="x', None, []),
            (' rel=x', None, [("rel", "x")]),
        ]
        for src, end, attrs in cases:
            self.assertEqual(HtmlAnchors.tag_attrs(src, 0), (end, attrs), src)

    def test_csp_position(self) -> None:
        cases = [
            ("<!doctype html><p>", "<!doctype html>" + CSP_META + '<p data-webrev-a="0">'),
            ("<!-- c -->\n<!DOCTYPE html>\n<p>", "<!-- c -->\n<!DOCTYPE html>" + CSP_META + '\n<p data-webrev-a="0">'),
            ("<p>", CSP_META + '<p data-webrev-a="0">'),
            ("\ufeff<p>", CSP_META + '<p data-webrev-a="0">'),
            ("<p><!doctype html>", CSP_META + '<p data-webrev-a="0"><!doctype html>'),
            ("intro\n<!doctype html>\n<p>", CSP_META + 'intro\n<!doctype html>\n<p data-webrev-a="0">'),
            ('<base href="http://x/">\n<!doctype html>\n<p>', '\n<!doctype html>' + CSP_META + '\n<p data-webrev-a="0">'),
            ("\ufeff \n<!-- a --><!-- b -->\n<!doctype html><p>",
             " \n<!-- a --><!-- b -->\n<!doctype html>" + CSP_META + '<p data-webrev-a="0">'),
            ("<!-- first -->intro<!-- second --><!doctype html><p>",
             CSP_META + '<!-- first -->intro<!-- second --><!doctype html><p data-webrev-a="0">'),
            ("<!-- a --!>x<!-- b --><!doctype html><p>", CSP_META + '<!-- a --!>x<!-- b --><!doctype html><p data-webrev-a="0">'),
            ("<!--><!---><!-- c --!><!doctype html><p>", '<!--><!---><!-- c --!><!doctype html>' + CSP_META + '<p data-webrev-a="0">'),
        ]
        for src, want in cases:
            self.assertEqual(HtmlAnchors(src, "N").stamp()[0], want, src)

    def test_empties_frames_holding_a_document(self) -> None:
        # regression: a preconnect hint escaped in srcdoc opened a connection from the preview
        stamped = '<iframe data-webrev-a="0"'
        cases = [
            ('<iframe srcdoc="&lt;link rel=preconnect href=https://x/&gt;"></iframe>', f"{stamped}></iframe>"),
            ("<IFRAME src=https://x/ SRCDOC='&lt;p&gt;a&lt;/p&gt;'></iframe>", f"{stamped}></iframe>"),
            ("<iframe\n srcdoc='a\nb'\n>\n</iframe>", f"{stamped}\n\n\n>\n</iframe>"),
            ('<iframe srcdoc="a"><b>fallback</b></iframe>', f"{stamped}><b>fallback</b></iframe>"),
            ('<iframe src="https://x/"></iframe>', f'{stamped} src="https://x/"></iframe>'),
        ]
        for src, want in cases:
            out, anchors = HtmlAnchors(src + "\n<p>x</p>", "N").stamp()
            self.assertEqual(out, CSP_META + want + '<!--webrev-N-e0-->\n<p data-webrev-a="1">x</p><!--webrev-N-e1-->', src)
            self.assertEqual(anchors[1].ls, src.count("\n") + 2, src)
        out = HtmlAnchors("<ifr<base>ame srcdoc=https://x/></iframe>", "N").stamp()[0]
        self.assertNotIn("https://x/", out)

    def test_refuse_removal_that_drops_other_tags(self) -> None:
        # regression: removing such a tag took the closer after it, and the rest of the page with that
        cases = [
            """<script>var h = '<iframe srcdoc="' + esc(d) + '"'; h += '></iframe>';</script>""",
            """<script>var h = '<link rel="preload" href="' + u + '"'; h += '>';</script>""",
            """<script>var h = '<model src="' + u + '"'; h += '></model>';</script>""",
            "<script>if (a<model && b) f();</script>",
            "<script>if (a<base && b) f();</script>",
            "<script>const example = '<base href=x';</script>",
            "<!-- <base -->",
            "<!-- see <base href=x -->",
            "<!-- <base --!><p>after</p>",
            "<style>/* a <model b */ p { color: red }</style>",
            """<textarea><base href="x</textarea><p title=">">after</p>""",
            """<title><base href="x</title><p title=">">after</p>""",
            "<svg><![CDATA[ <base ]]></svg><p>after</p>",
            "<svg><script><![CDATA[ if (a<base && b) f(); ]]></script></svg>",
            "<svg><style><![CDATA[ /* a <model b */ ]]></style></svg>",
            """<script><!-- var s="<script>"; if (a<base && b) f(); --></script>""",
            "<svg><style><!-- a <base --!></style></svg>",
            "<script>const e = '</scr<base>ipt><p>example</p><xmp>'; if (a<base && b) f();</script><p>actual</p></xmp>",
        ]
        for src in cases:
            with self.assertRaisesRegex(ValueError, "review it without --render", msg=src):
                HtmlAnchors("<p>a</p>\n" + src + "\n<p>b</p>\n<p>c</p>", "N").stamp()

        for src in ("<!doctype html><body>before<!-- <base -->after", "a<!-- <base -->b<!-- c -->d"):
            with self.assertRaisesRegex(ValueError, "review it without --render", msg=src):
                HtmlAnchors(src, "N").stamp()

    def test_page_tags_comment_ends(self) -> None:
        for src, want in (("<!-- a -->", {(7, "-->")}), ("<!-- a --", set()), ("<!-- a --!", set()), ("<!-- a", set()),
                          ("<!-- a --><!-- b", {(7, "-->")}), ("<!doctype html>", set())):
            self.assertEqual(webrev.PageTags(src).tags, want, src)

    def test_removal_that_keeps_other_tags(self) -> None:
        cases = [
            """<script>var h = '<base href="' + u; h += '">';</script>""",
            "<script>if (a<base && b) f(x => x);</script>",
            "<script>if (a<base && c<d) [x].map(x => x);</script>",
            """<script>var h = '<iframe srcdoc="x"></iframe>';</script>""",
            '<link rel="preload" href="x" />',
            '<iframe srcdoc="<p>a</p><script>b()</script>"></iframe>',
            '<base href="x"><base href="y"><link rel="preload" href="z"><b>k</b>',
            '<!-- <link rel="preload" href="x"> -->',
            '<!-- a --><base href="x"><!-- b --><!-- <base href="y"> -->',
            '<textarea><base href="x"></textarea>',
        ]
        for src in cases:
            page = f"<p>a</p>\n{src}\n<p>b</p>\n<p>c</p>"
            stamper = HtmlAnchors(page, "N")
            self.assertNotEqual(stamper.source, page, src)
            self.assertEqual([a.ls for a in stamper.stamp()[1][-2:]], [3, 4], src)


class TestRender(unittest.TestCase):
    def test_render_html_writes_stamped_payload(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "a.HTML").write_text("<p>x</p>\n<p>y</p>\n", encoding="utf-8")
            (Path(d) / "n.json").write_text(json.dumps([{"kind": "remark", "text": "hm", "lines": "2"}]), encoding="utf-8")
            out = Path(d) / "page.html"
            webrev.render_html(Path(d) / "a.HTML", out, "", Path(d) / "n.json")
            page = out.read_text(encoding="utf-8")
            data = doc_data(page)
        self.assertIn("<title>a.HTML</title>", page)
        self.assertNotIn("source", data)
        self.assertTrue(data["stamped"].startswith(CSP_META + '<p data-webrev-a="0">x</p><!--webrev-' + data["nonce"] + "-e0-->"))
        self.assertEqual(data["anchors"], [{"ls": 1, "te": 1, "ce": 1, "hi": 1}, {"ls": 2, "te": 2, "ce": 2, "hi": 2}])
        self.assertEqual([(n["id"], n["lines"]) for n in data["agent_notes"]], [("A1", [2, 2])])

    def test_render_html_refuses_other_files(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "a.md").write_text("x\n", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "an .html or .htm file, not a.md"):
                webrev.render_html(Path(d) / "a.md", Path(d) / "out.html")
            for argv in (["review", str(Path(d) / "a.md"), "--render"],
                         ["render", str(Path(d) / "a.md"), str(Path(d) / "out.html"), "--render"]):
                err = io.StringIO()
                with mock.patch.object(sys, "argv", ["webrev.py", *argv]), mock.patch.dict(os.environ, {"AGTERM_SESSION_ID": "S"}), \
                        mock.patch.object(webrev, "agtermctl") as m, mock.patch("sys.stderr", err):
                    self.assertEqual(webrev.main(), 1, argv)
                self.assertIn("an .html or .htm file", err.getvalue())
                m.assert_not_called()
            self.assertFalse((Path(d) / "out.html").exists())

    def test_main_render_args(self) -> None:
        with mock.patch.object(sys, "argv", ["webrev.py", "review", "a.html", "--render"]), \
                mock.patch.object(webrev, "review", return_value=0) as m:
            self.assertEqual(webrev.main(), 0)
        self.assertEqual(m.call_args.args, (Path("a.html"), ReviewOptions(render=True)))
        with mock.patch.object(sys, "argv", ["webrev.py", "render", "a.html", "out.html", "--render"]), \
                mock.patch.object(webrev, "render_html") as m, mock.patch.object(webrev, "render") as legacy:
            self.assertEqual(webrev.main(), 0)
        self.assertEqual(m.call_args.args, (Path("a.html"), Path("out.html"), "", None))
        legacy.assert_not_called()
        with mock.patch.object(sys, "argv", ["webrev.py", "review", "a.html", "--render", "--fit"]), \
                mock.patch("sys.stderr"), mock.patch.object(webrev, "review") as m:
            self.assertEqual(webrev.main(), 1)
        m.assert_not_called()

    def test_review_renders_and_passes_json_result(self) -> None:
        result = '{"path": "a.html", "notes": [], "replies": [{"id": "A1", "lines": "1", "picks": [], "text": "ok"}]}'
        with tempfile.TemporaryDirectory() as d:
            doc = Path(d) / "a.html"
            doc.write_text("<p>x</p>\n", encoding="utf-8")
            notes = Path(d) / "n.json"
            notes.write_text(json.dumps([{"kind": "question", "text": "q", "lines": "1"}]), encoding="utf-8")
            out, pages = io.StringIO(), []

            def open_page(*args: str) -> subprocess.CompletedProcess[str]:
                pages.append(Path(args[args.index("--html") + 1]).read_text(encoding="utf-8"))
                return done(0, json.dumps({"result": {"pageID": "P"}}))

            with mock.patch.dict(os.environ, {"AGTERM_SESSION_ID": "S"}), \
                    mock.patch.object(webrev, "agtermctl", side_effect=open_page), \
                    mock.patch.object(webrev, "wait_outcome", return_value=("submitted", result)), \
                    mock.patch("sys.stdout", out), mock.patch("sys.stderr"):
                self.assertEqual(webrev.review(doc, ReviewOptions(title="T", notes=notes, render=True)), 0)
        self.assertEqual(out.getvalue(), result)
        self.assertEqual([(doc_data(page)["title"], [n["id"] for n in doc_data(page)["agent_notes"]]) for page in pages],
                         [("T", ["A1"])])
        self.assertEqual([sorted(set(doc_data(page)) & {"stamped", "source"}) for page in pages], [["stamped"]])

    def test_render_html_inlines_assets(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "a.html").write_text("<p>__WEBREV_TITLE__ /*__WEBREV_SHARED__*/</p>\n", encoding="utf-8")
            webrev.render_html(Path(d) / "a.html", Path(d) / "out.html", "a <b>")
            page = (Path(d) / "out.html").read_text(encoding="utf-8")
        self.assertEqual(page.count(webrev.STYLESHEET.read_text(encoding="utf-8")), 1)
        self.assertEqual(page.count(webrev.SHARED.read_text(encoding="utf-8")), 1)
        self.assertIn("<title>a &lt;b&gt;</title>", page)
        self.assertIn("__WEBREV_TITLE__ /*__WEBREV_SHARED__*/", doc_data(page)["stamped"])


def pending(sends: int | None = None, sent: str = "") -> subprocess.CompletedProcess[str]:
    outcome = {"pageID": "P", "outcome": "pending"}
    if sends is not None:
        outcome |= {"sends": sends, "sent": sent}
    return done(1, json.dumps(outcome))


def spawning_hook(d: Path) -> tuple[str, Path, Path]:
    """A hook that starts a child of its own and waits on it: the command and the files holding both pids."""
    pid, child = d / "pid", d / "child"
    return f"sleep 30 & echo $! > {child}; echo $$ > {pid}; wait", pid, child


def pids_written(*files: Path) -> None:
    for _ in range(300):
        if all(f.exists() and f.read_text().strip() for f in files):
            return
        time.sleep(0.01)


def gone(pid: int) -> bool:
    """Whether pid is dead; an orphan is a zombie until launchd or init reaps it, so give that a moment."""
    for _ in range(300):
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return True
        ps = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True, check=False)
        if ps.stdout.strip().startswith("Z"):
            return True
        time.sleep(0.01)
    return False


class TestLocalImages(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.other = self.dir / "other shots"
        self.other.mkdir()
        (self.dir / "a.png").write_bytes(b"A")
        (self.dir / "b(1).png").write_bytes(b"B")
        (self.other / "c d.jpg").write_bytes(b"C")

    def built(self, name: str, source: str) -> tuple[dict, str]:
        doc, out = self.dir / name, self.dir / "out.html"
        doc.write_text(source, encoding="utf-8")
        err = io.StringIO()
        with mock.patch("sys.stderr", err):
            (webrev.render_html if name.endswith(".html") else webrev.render)(doc, out)
        return doc_data(out.read_text(encoding="utf-8")), err.getvalue()

    def test_markdown_images_travel_beside_an_unchanged_source(self) -> None:
        src = (f"![one](a.png) [![two](b(1).png \"t\")](https://x/y)\n\n![three]({self.dir}/other%20shots/c%20d.jpg)\n\n"
               "![four][ref] ![five](<other shots/c d.jpg>) ![web](https://x/a.png) ![gone](gone.png)\n\n"
               "- [ref]: ./a.png\n\n[docs]: guide.md\n[api]: https://[your-host]/v1\n")
        data, err = self.built("doc.md", src)
        self.assertEqual(data["source"], src)
        self.assertEqual(data["images"], {
            "a.png": "data:image/png;base64,QQ==", "./a.png": "data:image/png;base64,QQ==",
            "b(1).png": "data:image/png;base64,Qg==", "other shots/c d.jpg": "data:image/jpeg;base64,Qw==",
            f"{self.other}/c d.jpg": "data:image/jpeg;base64,Qw=="})
        self.assertEqual(err, "webrev: image gone.png is not shown: no such file\n")

    def test_html_image_gets_the_first_src_and_no_blocked_srcset(self) -> None:
        data, err = self.built("doc.html", '<picture><source srcset="a.webp"><img src="a.png?v=2" srcset="a.png 2x"></picture>'
                                           '<img src="https://x/a.png"><img src="data:image/png;base64,QQ==">')
        self.assertIn('<source data-webrev-a="1" srcset="" srcset="a.webp">', data["stamped"])
        self.assertIn('<img data-webrev-a="2" srcset="" src="data:image/png;base64,QQ==" src="a.png?v=2"', data["stamped"])
        self.assertIn('<img data-webrev-a="3" src="https://x/a.png"><img data-webrev-a="4" src="data:', data["stamped"])
        self.assertEqual(err, "")

    def test_images_past_the_budget_are_left_out(self) -> None:
        with mock.patch.object(webrev, "IMAGE_BUDGET", 1):
            data, err = self.built("doc.md", "![one](a.png) ![two](b(1).png)\n")
        self.assertEqual(list(data["images"]), ["a.png"])
        self.assertIn("b(1).png is not shown", err)


class TestLiveReview(unittest.TestCase):
    def wait(self, results: list, on_send: str | None) -> tuple[tuple[str, str], list, str]:
        """Run wait_outcome over the result replies in turn; return its answer, every agtermctl call and stderr."""
        replies = iter(results)

        def ctl(*args: str) -> subprocess.CompletedProcess[str]:
            return next(replies) if args[:3] == ("session", "overlay", "result") else done()

        out, err = io.StringIO(), io.StringIO()
        with mock.patch.dict(os.environ, {}, clear=True), mock.patch.object(webrev, "agtermctl", side_effect=ctl) as m, \
                mock.patch.object(webrev.time, "sleep"), mock.patch("sys.stdout", out), mock.patch("sys.stderr", err):
            got = webrev.wait_outcome("P", "S", "", on_send)
        self.assertEqual(out.getvalue(), "")
        return got, [c.args for c in m.call_args_list], err.getvalue()

    def opened_pages(self, doc: Path, opts: ReviewOptions) -> list[dict]:
        pages = []

        def open_page(*args: str) -> subprocess.CompletedProcess[str]:
            pages.append(doc_data(Path(args[args.index("--html") + 1]).read_text(encoding="utf-8")))
            return done(0, json.dumps({"result": {"pageID": "P"}}))

        with mock.patch.dict(os.environ, {"AGTERM_SESSION_ID": "S"}), \
                mock.patch.object(webrev, "agtermctl", side_effect=open_page), \
                mock.patch.object(webrev, "wait_outcome", return_value=("submitted", "")) as w, \
                mock.patch("sys.stdout"), mock.patch("sys.stderr"):
            self.assertEqual(webrev.review(doc, opts), 0)
        self.assertEqual(w.call_args.args[3:], (opts.on_send, opts.inbox))
        return pages

    def test_review_puts_live_flags_into_page_data(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            for name, body, render in (("a.md", "x\n", False), ("a.html", "<p>x</p>\n", True)):
                doc = Path(d) / name
                doc.write_text(body, encoding="utf-8")
                opts = ReviewOptions(render=render, note_kinds=True, on_send="cat > sent")
                pages = self.opened_pages(doc, opts)
                self.assertEqual([(p["note_kinds"], p["send"]) for p in pages], [(True, True)], name)
                pages = self.opened_pages(doc, ReviewOptions(render=render, note_kinds=True))
                self.assertEqual([(p["note_kinds"], p["send"]) for p in pages], [(True, False)], name)
                pages = self.opened_pages(doc, ReviewOptions(render=render, inbox="flush run --room-feed"))
                self.assertEqual([(p["note_kinds"], p["send"], p["inbox"]) for p in pages], [(False, False, True)], name)

    def test_plain_review_page_data_has_live_flags_off(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            for name, body, render in (("a.md", "x\n", False), ("a.html", "<p>x</p>\n", True)):
                doc = Path(d) / name
                doc.write_text(body, encoding="utf-8")
                pages = self.opened_pages(doc, ReviewOptions(render=render))
                self.assertEqual([(p["note_kinds"], p["send"], p["inbox"]) for p in pages], [(False, False, False)], name)

    def test_wait_outcome_pipes_each_new_send_to_on_send(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            log = Path(d) / "log"
            results = [pending(), pending(1, "## a.md:1 ( )\none\n"), pending(1, "## a.md:1 ( )\none\n"),
                       pending(3, "## a.md:1 ( )\nthree\n"), done(0, '{"outcome":"submitted","value":"## a.md:1 ( )\\nend\\n"}')]
            # the hook's stdout must not reach webrev's own, which carries the annotations
            got, _, err = self.wait(results, f"cat >> {log}; echo == >> {log}; echo noise; echo more >&2")
            self.assertEqual(got, ("submitted", "## a.md:1 ( )\nend\n"))
            self.assertEqual(log.read_text(), "## a.md:1 ( )\none\n==\n## a.md:1 ( )\nthree\n==\n")
            self.assertEqual(err, "")

    def test_wait_outcome_runs_on_send_once_for_an_unchanged_count(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            log = Path(d) / "log"
            results = [pending(2, "x\n"), pending(2, "x\n"), pending(2, "x\n"), pending(), done(2, '{"outcome":"dismissed"}')]
            got, calls, _ = self.wait(results, f"cat >> {log}")
            self.assertEqual(got, ("dismissed", ""))
            self.assertEqual(log.read_text(), "x\n")
            # the hook adds no agtermctl call: blocked, five reads, idle
            self.assertEqual(len(calls), 7)

    def test_wait_outcome_keeps_waiting_when_on_send_fails(self) -> None:
        results = [pending(1, "a\n"), pending(2, "b\n"), done(0, '{"outcome":"submitted","value":""}')]
        got, _, err = self.wait(results, "cat > /dev/null; echo first >&2; echo why it failed >&2; exit 7")
        self.assertEqual(got, ("submitted", ""))
        self.assertEqual(err, "webrev: --on-send failed: exit 7: why it failed\n" * 2)

    def test_wait_outcome_cuts_a_slow_on_send(self) -> None:
        results = [pending(1, "a\n"), done(0, '{"outcome":"submitted","value":""}')]
        with tempfile.TemporaryDirectory() as d:
            cmd, pid, child = spawning_hook(Path(d))
            with mock.patch.object(webrev, "ON_SEND_TIMEOUT", 0.5):
                got, _, err = self.wait(results, cmd)
            self.assertEqual(got, ("submitted", ""))
            self.assertEqual(err, "webrev: --on-send failed: timed out after 0.5 s\n")
            # the timeout takes what the hook started too
            self.assertTrue(gone(int(pid.read_text())))
            self.assertTrue(gone(int(child.read_text())))

    def test_on_send_output_that_is_not_utf8_never_ends_the_wait(self) -> None:
        results = [pending(1, "a\n"), done(0, '{"outcome":"submitted","value":""}')]
        got, _, err = self.wait(results, "cat > /dev/null; printf 'bad \\377\\376 bytes\\n' >&2; exit 3")
        self.assertEqual(got, ("submitted", ""))
        self.assertEqual(err, "webrev: --on-send failed: exit 3: bad �� bytes\n")

    def test_on_send_without_temp_files_never_ends_the_wait(self) -> None:
        results = [pending(1, "a\n"), pending(2, "b\n"), done(0, '{"outcome":"submitted","value":""}')]
        with mock.patch.object(webrev.tempfile, "TemporaryFile", side_effect=OSError(28, "No space left on device")):
            got, _, err = self.wait(results, "true")
        self.assertEqual(got, ("submitted", ""))
        self.assertEqual(err, "webrev: --on-send failed: [Errno 28] No space left on device\n" * 2)

    def test_an_interrupted_wait_kills_the_running_on_send(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            cmd, pid, child = spawning_hook(Path(d))
            real_wait = subprocess.Popen.wait
            calls = []

            def wait(proc: subprocess.Popen, timeout: float | None = None) -> int:
                calls.append(timeout)
                if len(calls) == 1:
                    # the waiter is stopped (Ctrl-C, or SIGTERM's exit) while the hook runs
                    pids_written(pid, child)
                    raise KeyboardInterrupt
                return real_wait(proc, timeout)

            with mock.patch.object(subprocess.Popen, "wait", wait), self.assertRaises(KeyboardInterrupt):
                webrev.run_on_send(cmd, "a\n")
            self.assertTrue(gone(int(pid.read_text())))
            self.assertTrue(gone(int(child.read_text())))

    def test_wait_outcome_without_on_send_ignores_sends(self) -> None:
        with mock.patch("subprocess.Popen") as p:
            got, calls, _ = self.wait([pending(1, "a\n"), done(0, '{"outcome":"submitted","value":""}')], None)
        self.assertEqual(got, ("submitted", ""))
        p.assert_not_called()
        self.assertEqual(len(calls), 4)

    def test_pending_with_sends_still_exits_as_webrev_pending(self) -> None:
        out, err = io.StringIO(), io.StringIO()
        with mock.patch.object(webrev, "agtermctl", return_value=pending(2, "## a.md:1 ( )\nx\n")), \
                mock.patch("sys.stdout", out), mock.patch("sys.stderr", err):
            self.assertEqual(webrev.result("P"), 1)
        self.assertEqual((out.getvalue(), err.getvalue()), ("", "webrev: pending\n"))

    def test_main_refuses_fit_with_on_send(self) -> None:
        err = io.StringIO()
        with mock.patch.object(sys, "argv", ["webrev.py", "review", "draft.txt", "--fit", "--on-send", "true"]), \
                mock.patch("sys.stderr", err), mock.patch.object(webrev, "review") as m:
            self.assertEqual(webrev.main(), 1)
        m.assert_not_called()
        self.assertIn("--on-send", err.getvalue())

    def test_main_live_flags(self) -> None:
        with mock.patch.object(sys, "argv", ["webrev.py", "review", "a.md", "--note-kinds", "--on-send", "flush run"]), \
                mock.patch.object(webrev, "review", return_value=0) as m:
            self.assertEqual(webrev.main(), 0)
        self.assertEqual(m.call_args.args[1], ReviewOptions(note_kinds=True, on_send="flush run"))
        with mock.patch.object(sys, "argv", ["webrev.py", "review", "draft.txt", "--fit", "--note-kinds"]), \
                mock.patch.object(webrev, "review", return_value=0) as m:
            self.assertEqual(webrev.main(), 0)
        self.assertEqual(m.call_args.args[1], ReviewOptions(fit=True, note_kinds=True))

    def test_build_page_inlines_notes_js(self) -> None:
        rules = webrev.NOTES.read_text(encoding="utf-8")
        page = webrev.build_page(PageData("a.md", "markdown", "x", "n1"))
        self.assertEqual(page.count(rules), 1)
        # it runs ahead of shared.js, which calls it
        self.assertLess(page.index(rules), page.index(webrev.SHARED.read_text(encoding="utf-8")))
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "a.html").write_text("<p>x</p>\n", encoding="utf-8")
            webrev.render_html(Path(d) / "a.html", Path(d) / "out.html")
            self.assertEqual((Path(d) / "out.html").read_text(encoding="utf-8").count(rules), 1)


def pushed(seq: int = 1) -> subprocess.CompletedProcess[str]:
    return done(0, json.dumps({"ok": True, "result": {"pageID": "P", "seq": seq}}))


def refused(error: str, rc: int = 1) -> subprocess.CompletedProcess[str]:
    return done(rc, json.dumps({"ok": False, "error": error}))


class TestInbox(unittest.TestCase):
    def wait(self, polls: int, inbox: str, push=None) -> tuple[list, list, str]:
        """Run wait_outcome for polls pending reads, one a second on a fake clock, with --inbox; push answers each push
        call (default: accepted). Return the clock time of every inbox run, the pushed values in order, and stderr."""
        clock = {"now": 100.0}
        reads = iter(range(polls + 1))
        pushes: list = []
        runs: list = []
        push = push or (lambda value, n: pushed(n))
        real_popen = subprocess.Popen
        # webrev's own clock only: subprocess waits on the real one
        fake_clock = mock.Mock(monotonic=lambda: clock["now"], sleep=lambda n: clock.update(now=clock["now"] + n))

        def popen(*args, **kwargs):
            runs.append(clock["now"])
            return real_popen(*args, **kwargs)

        def ctl(*args: str) -> subprocess.CompletedProcess[str]:
            if args[:3] == ("session", "overlay", "result"):
                if next(reads) == polls:
                    return done(0, '{"outcome":"submitted","value":""}')
                return pending()
            if args[:3] == ("session", "overlay", "push"):
                self.assertEqual(args[3:5], ("--page", "P"))
                value = args[args.index("--value") + 1]
                pushes.append(value)
                return push(value, len(pushes))
            return done()

        out, err = io.StringIO(), io.StringIO()
        with mock.patch.dict(os.environ, {}, clear=True), mock.patch.object(webrev, "agtermctl", side_effect=ctl), \
                mock.patch.object(webrev, "time", fake_clock), \
                mock.patch.object(webrev.subprocess, "Popen", side_effect=popen), \
                mock.patch("sys.stdout", out), mock.patch("sys.stderr", err):
            self.assertEqual(webrev.wait_outcome("P", "S", "", None, inbox), ("submitted", ""))
        self.assertEqual(out.getvalue(), "")
        return runs, pushes, err.getvalue()

    def test_wait_outcome_runs_inbox_every_two_seconds_and_pushes_each_line(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            n = Path(d) / "n"
            # each run prints two messages; the line goes to the page as printed, Cyrillic and slashes included
            cmd = (f"echo x >> {n}; k=$(wc -l < {n} | tr -d ' '); "
                   "printf '%s\\n' \"{\\\"text\\\": \\\"привет $k\\\", \\\"id\\\": \\\"a$k\\\"}\" "
                   "\"{\\\"text\\\":\\\"a/b\\\",\\\"note\\\":\\\"N3\\\",\\\"id\\\":\\\"b$k\\\"}\"")
            runs, pushes, err = self.wait(6, cmd)
        # the first round runs at once, then every two seconds while the page is pending
        self.assertEqual(runs, [100.0, 102.0, 104.0])
        self.assertEqual(pushes, ['{"text": "привет 1", "id": "a1"}', '{"text":"a/b","note":"N3","id":"b1"}',
                                  '{"text": "привет 2", "id": "a2"}', '{"text":"a/b","note":"N3","id":"b2"}',
                                  '{"text": "привет 3", "id": "a3"}', '{"text":"a/b","note":"N3","id":"b3"}'])
        self.assertEqual(err, "")

    def test_inbox_gets_the_cursor_in_its_environment(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            log, n = Path(d) / "log", Path(d) / "n"
            # the second run prints a line without an id, which is dropped and leaves the cursor where it was; an
            # integer id counts
            cmd = (f"printf '[%s]\\n' \"${{WEBREV_INBOX_AFTER-unset}}\" >> {log}; echo x >> {n}; "
                   f"case $(wc -l < {n} | tr -d ' ') in 1) echo '{{\"text\":\"a\",\"id\":\"m-7\"}}';; "
                   "2) echo '{\"text\":\"b\"}';; 3) echo '{\"text\":\"c\",\"id\":12}';; esac")
            _, pushes, err = self.wait(8, cmd)
            self.assertEqual(log.read_text(), "[]\n[m-7]\n[m-7]\n[12]\n")
        self.assertEqual([json.loads(v)["text"] for v in pushes], ["a", "c"])
        self.assertEqual(err, 'webrev: --inbox line has no id, dropped: {"text":"b"}\n')

    def test_a_failed_push_is_retried_from_the_last_cursor(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            log = Path(d) / "log"
            # the feed prints what follows the cursor; the second push of the first round fails
            cmd = (f"echo \"[$WEBREV_INBOX_AFTER]\" >> {log}; case \"$WEBREV_INBOX_AFTER\" in "
                   "'') printf '%s\\n' '{\"text\":\"a\",\"id\":\"1\"}' '{\"text\":\"b\",\"id\":\"2\"}' "
                   "'{\"text\":\"c\",\"id\":\"3\"}';; "
                   "1) printf '%s\\n' '{\"text\":\"b\",\"id\":\"2\"}' '{\"text\":\"c\",\"id\":\"3\"}';; esac")
            _, pushes, err = self.wait(6, cmd, lambda value, k: refused("no overlay") if k == 2 else pushed(k))
            self.assertEqual(log.read_text(), "[]\n[1]\n[3]\n")
        # the round stops at the failure, so c waits for the next one; nothing is pushed twice after it went
        self.assertEqual([json.loads(v)["text"] for v in pushes], ["a", "b", "b", "c"])
        self.assertEqual(err, "webrev: --inbox push failed: no overlay\n")

    def test_inbox_line_that_is_not_a_json_object_is_dropped(self) -> None:
        cmd = ("printf '%s\\n' 'not json' '[1,2]' '' '{\"text\":\"kept\",\"id\":\"1\"}'; "
               "[ -n \"$WEBREV_INBOX_AFTER\" ] || echo '{\"text\":\"also\",\"id\":\"2\"}'; "
               # JSON.parse on the page refuses these constants, so they are no JSON object either
               "printf '%s\\n' '{\"text\":\"nan\",\"id\":\"9\",\"score\":NaN}' '{\"text\":\"inf\",\"id\":\"9\",\"x\":-Infinity}'")
        _, pushes, err = self.wait(3, cmd)
        self.assertEqual(pushes, ['{"text":"kept","id":"1"}', '{"text":"also","id":"2"}', '{"text":"kept","id":"1"}'])
        # one line each, not one per round
        self.assertEqual(err, "webrev: --inbox line is not a JSON object, dropped: not json\n"
                              "webrev: --inbox line is not a JSON object, dropped: [1,2]\n"
                              'webrev: --inbox line is not a JSON object, dropped: {"text":"nan","id":"9","score":NaN}\n'
                              'webrev: --inbox line is not a JSON object, dropped: {"text":"inf","id":"9","x":-Infinity}\n')

    def test_unknown_push_command_stops_the_inbox(self) -> None:
        cases = (
            # an app before push, through a new CLI
            refused("invalid request: Cannot initialize Command from invalid String value session.overlay.push"),
            refused("unknown command session.overlay.push"),
            # a CLI before push: its argument parser refuses the subcommand
            done(64, "", "Error: Unexpected argument 'push'\nUsage: agtermctl session overlay <subcommand>\n"),
        )
        for reply in cases:
            with self.subTest(reply.stdout or reply.stderr):
                runs, pushes, err = self.wait(6, "echo '{\"text\":\"a\",\"id\":\"1\"}'", lambda value, k, r=reply: r)
                self.assertEqual((runs, len(pushes)), ([100.0], 1))
                self.assertTrue(err.startswith("webrev: --inbox stopped: this agterm cannot push to a page"), err)
                self.assertEqual(err.count("\n"), 1)

    def test_slow_inbox_is_cut_at_its_timeout_and_polling_goes_on(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            cmd, pid, child = spawning_hook(Path(d))
            # what a cut run printed before the timeout is not pushed
            with mock.patch.object(webrev, "INBOX_TIMEOUT", 0.5):
                runs, pushes, err = self.wait(3, "echo '{\"text\":\"early\",\"id\":\"1\"}'; " + cmd)
            self.assertEqual(runs, [100.0, 102.0])
            self.assertEqual(pushes, [])
            self.assertEqual(err, "webrev: --inbox failed: timed out after 0.5 s\n")
            self.assertTrue(gone(int(pid.read_text())))
            self.assertTrue(gone(int(child.read_text())))

    def test_a_failing_inbox_pushes_nothing_and_says_so_once(self) -> None:
        _, pushes, err = self.wait(4, "echo '{\"text\":\"a\",\"id\":\"1\"}'; echo first >&2; echo why it failed >&2; exit 2")
        self.assertEqual(pushes, [])
        self.assertEqual(err, "webrev: --inbox failed: exit 2: why it failed\n")

    def test_a_push_refused_for_size_is_skipped(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            log = Path(d) / "log"
            big = Path(d) / "big"
            # measured JSON-escaped: 32767 slashes are 65534 bytes, so the line is over 64 KiB with its own JSON
            big.write_text(json.dumps({"text": "/" * 32767, "id": "2"}) + "\n")
            cmd = (f"echo \"[$WEBREV_INBOX_AFTER]\" >> {log}; [ -n \"$WEBREV_INBOX_AFTER\" ] && exit 0; "
                   f"echo '{{\"text\":\"a\",\"id\":\"1\"}}'; cat {big}; echo '{{\"text\":\"b\",\"id\":\"3\"}}'; "
                   "echo '{\"text\":\"c\",\"id\":\"4\"}'")
            # the app refuses c for size too: one it measures larger than this script does
            _, pushes, err = self.wait(
                3, cmd, lambda value, k: refused("session.overlay.push value is over 64 KiB once JSON-escaped")
                if '"c"' in value else pushed(k))
            # the big line is never handed to the CLI, and the cursor moves past both
            self.assertEqual(log.read_text(), "[]\n[4]\n")
        self.assertEqual([json.loads(v)["text"] for v in pushes], ["a", "b", "c"])
        self.assertEqual(err, "webrev: --inbox message 2 is over 64 KiB once JSON-escaped, skipped\n"
                              "webrev: --inbox message 4 is over 64 KiB once JSON-escaped, skipped\n")

    def test_a_push_that_cannot_start_never_ends_the_wait(self) -> None:
        def push(value: str, k: int) -> subprocess.CompletedProcess[str]:
            raise OSError(7, "Argument list too long")
        _, pushes, err = self.wait(2, "echo '{\"text\":\"a\",\"id\":\"1\"}'", push)
        self.assertEqual(len(pushes), 1)
        self.assertEqual(err, "webrev: --inbox push failed: [Errno 7] Argument list too long\n")

    def test_a_message_without_text_is_dropped_and_passed(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            log = Path(d) / "log"
            # the page shows no message without text, so it is never pushed; its id is real, so the cursor moves past
            cmd = (f"echo \"[$WEBREV_INBOX_AFTER]\" >> {log}; [ -n \"$WEBREV_INBOX_AFTER\" ] && exit 0; "
                   "printf '%s\\n' '{\"id\":\"41\",\"body\":\"x\"}' '{\"id\":\"42\",\"text\":42}' "
                   "'{\"id\":\"43\",\"text\":\"  \"}'")
            _, pushes, err = self.wait(3, cmd)
            self.assertEqual(log.read_text(), "[]\n[43]\n")
        self.assertEqual(pushes, [])
        self.assertEqual(err, 'webrev: --inbox message 41 has no text, dropped: {"id":"41","body":"x"}\n'
                              'webrev: --inbox message 42 has no text, dropped: {"id":"42","text":42}\n'
                              'webrev: --inbox message 43 has no text, dropped: {"id":"43","text":"  "}\n')

    def test_a_push_after_the_page_ended_stops_the_inbox_quietly(self) -> None:
        # the page was submitted while the round ran; the next poll reports the outcome
        runs, pushes, err = self.wait(4, "echo '{\"text\":\"a\",\"id\":\"1\"}'", lambda value, k: refused("no such page"))
        self.assertEqual((runs, len(pushes)), ([100.0], 1))
        self.assertEqual(err, "")

    def test_an_id_that_cannot_reach_the_environment_is_dropped(self) -> None:
        # a NUL or a lone surrogate cannot go into WEBREV_INBOX_AFTER, so such an id is no cursor
        cmd = ("printf '%s\\n' '{\"text\":\"nul\",\"id\":\"a\\u0000b\"}' '{\"text\":\"sur\",\"id\":\"\\ud800\"}' "
               "'{\"text\":\"ok\",\"id\":\"3\"}'")
        _, pushes, err = self.wait(3, cmd)
        self.assertEqual([json.loads(v)["text"] for v in pushes], ["ok", "ok"])
        self.assertEqual(err.count("--inbox line has no id, dropped"), 2)

    def test_a_cursor_the_environment_refuses_never_ends_the_wait(self) -> None:
        feed = webrev.Inbox("true", "P")
        feed.cursor = "a\x00b"
        err = io.StringIO()
        with mock.patch("sys.stderr", err):
            feed.round()
        self.assertEqual(err.getvalue(), "webrev: --inbox failed: embedded null byte\n")

    def test_push_measure_matches_agterm(self) -> None:
        # what agterm's PageInbox.measure counts: quote, backslash and slash 2, a control character 6, else UTF-8
        self.assertEqual(webrev.push_size('a"\\/'), 1 + 2 + 2 + 2)
        self.assertEqual(webrev.push_size("п\x01\n"), 2 + 6 + 6)

    def test_wait_outcome_without_inbox_never_pushes(self) -> None:
        with mock.patch.dict(os.environ, {}, clear=True), \
                mock.patch.object(webrev, "agtermctl", side_effect=[done(), pending(), pending(),
                                                                    done(0, '{"outcome":"submitted","value":""}'),
                                                                    done()]) as m, \
                mock.patch.object(webrev.time, "sleep"), mock.patch("subprocess.Popen") as p:
            self.assertEqual(webrev.wait_outcome("P", "S", ""), ("submitted", ""))
        p.assert_not_called()
        self.assertFalse([c for c in m.call_args_list if c.args[:3] == ("session", "overlay", "push")])

    def test_main_refuses_fit_with_inbox(self) -> None:
        err = io.StringIO()
        with mock.patch.object(sys, "argv", ["webrev.py", "review", "draft.txt", "--fit", "--inbox", "true"]), \
                mock.patch("sys.stderr", err), mock.patch.object(webrev, "review") as m:
            self.assertEqual(webrev.main(), 1)
        m.assert_not_called()
        self.assertIn("--inbox", err.getvalue())

    def test_main_passes_inbox(self) -> None:
        with mock.patch.object(sys, "argv", ["webrev.py", "review", "a.md", "--inbox", "flush run --room-feed"]), \
                mock.patch.object(webrev, "review", return_value=0) as m:
            self.assertEqual(webrev.main(), 0)
        self.assertEqual(m.call_args.args[1], ReviewOptions(inbox="flush run --room-feed"))

    def test_render_page_inlines_markdown_it_only_with_inbox(self) -> None:
        lib = webrev.MARKDOWN_IT.read_text(encoding="utf-8")
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "a.html").write_text("<p>x</p>\n", encoding="utf-8")
            for inbox, count in ((False, 0), (True, 1)):
                webrev.render_html(Path(d) / "a.html", Path(d) / "out.html", inbox=inbox)
                page = (Path(d) / "out.html").read_text(encoding="utf-8")
                self.assertEqual(page.count(lib), count)
                self.assertNotIn("__WEBREV_", page.split('id="doc-data"', 1)[1].split("</script>", 1)[1])
        # the markdown page has it for the document anyway
        self.assertEqual(webrev.build_page(PageData("a.md", "markdown", "x", "n1")).count(lib), 1)


if __name__ == "__main__":
    unittest.main()
