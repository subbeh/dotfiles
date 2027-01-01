"""Tests for am-pr-nudge, with stub gh and agent-manager.

Run: python3 test_am_pr_nudge.py"""

import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
import unittest.mock
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from pathlib import Path

sys.dont_write_bytecode = True
loader = SourceFileLoader("am_pr_nudge", str(Path(__file__).resolve().parent / "am-pr-nudge"))
nudge = module_from_spec(spec_from_loader("am_pr_nudge", loader))
loader.exec_module(nudge)

OLD, NEW = "2000-01-01T00:00:00Z", "2999-01-01T00:00:00Z"
STUBS = {
    "agent-manager": """case $1 in
sessions) [ ! -e "$T/am-down" ] && cat "$T/sessions.json" ;;
send) [ ! -e "$T/send-down" ] && jq -cn '$ARGS.positional' --args -- "$@" >>"$T/sent" ;;
esac""",
    "gh": """[ -e "$T/gh-down" ] && { echo "no net" >&2; exit 1; }
case $1 in
repo) echo o/r ;;
pr) case $* in
  *url*) [ -e "$T/no-pr" ] && { echo "no pull requests found for branch" >&2; exit 1; }; echo https://github.com/o/r/pull/9 ;;
  *) echo '{"state": "CLOSED"}' ;;
  esac ;;
api) cat "$T/prs.json" ;;
esac""",
}


def comment(who, body, url):
    return {"author": {"login": who}, "updatedAt": NEW, "url": url, "body": body}


def pr(n, createdAt, **over):
    checks = {"contexts": {"nodes": over.pop("checks", [])}}
    return {
        "number": n,
        "createdAt": createdAt,
        "mergeable": "MERGEABLE",
        "headRefOid": "abcdef0123",
        "comments": {"nodes": over.pop("comments", [])},
        "reviews": {"nodes": []},
        "reviewThreads": {"nodes": over.pop("threads", [])},
        "commits": {"nodes": [{"commit": {"statusCheckRollup": checks}}]},
        **over,
    }


class NudgeTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        (self.tmp / "bin").mkdir()
        for name, body in STUBS.items():
            stub = self.tmp / "bin" / name
            stub.write_text(f"#!/usr/bin/env bash\n{body}\n")
            stub.chmod(0o755)
        subprocess.run(["git", "init", "-q", str(self.tmp / "repo")], check=True)
        path = f"{self.tmp}/bin:{os.environ['PATH']}"
        self.enterContext(
            unittest.mock.patch.dict(os.environ, XDG_STATE_HOME=str(self.tmp), T=str(self.tmp), PATH=path)
        )
        self.sessions(("aa01", "x-#1-fix", True))

    def sessions(self, *rows, directory=None):
        keys = ("id", "name", "running")
        rest = {"directory": str(directory or self.tmp / "repo"), "status": "idle", "archived": False}
        (self.tmp / "sessions.json").write_text(json.dumps([dict(zip(keys, row)) | rest for row in rows]))

    def nudge(self, *prs):
        """Run one pass against these open PRs. Returns the messages sent, as (session, text)."""
        data = {"viewer": {"login": "me"}, "search": {"nodes": prs}}
        (self.tmp / "prs.json").write_text(json.dumps({"data": data}))
        sent = self.tmp / "sent"
        sent.unlink(missing_ok=True)
        self.err = io.StringIO()
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(self.err):
            self.code = nudge.main()
        return [tuple(json.loads(line)[1:3]) for line in sent.read_text().splitlines()] if sent.exists() else []

    def test_sends_new_activity_once_to_the_session(self):
        old = [{**comment("ann", "secret", "u1"), "updatedAt": OLD}]
        self.assertEqual(self.nudge(pr(1, createdAt=OLD, comments=old)), [])
        now = pr(
            1,
            createdAt=OLD,
            comments=[*old, comment("ann", "secret", "u2"), comment("me", "mine", "u3")],
            mergeable="CONFLICTING",
            checks=[{"name": "build", "conclusion": "FAILURE"}] * 2,
        )
        other = pr(2, createdAt=NEW, comments=[comment("ann", "x", "u4")])
        [(session, text)] = self.nudge(now, other)
        self.assertEqual(session, "aa01")
        lines = [line for line in text.splitlines() if line.startswith("- ")]
        self.assertEqual(
            lines,
            ["- o/r#1 CI FAILED build at abcdef012", "- o/r#1 CONFLICT at abcdef012", "- o/r#1 COMMENT by ann u2"],
        )
        self.assertNotIn("secret", text)
        self.assertEqual((self.nudge(now, other), self.code), ([], 0))

    def test_leaves_out_noise_and_resolved_threads_and_repeats_a_bot_comment_only_on_a_new_rating(self):
        thread = {"isResolved": False, "comments": {"nodes": [{**comment("ann", "x", "t1"), "path": "a.py"}]}}
        resolved = {"isResolved": True, "comments": {"nodes": [{**comment("ann", "x", "t2"), "path": "b.py"}]}}
        comments = [
            comment("me", "nighthawk-run-detail Rating: 3/5", "u2"),
            comment("bot", "Quality Gate passed", "u3"),
            comment("bot", "Rating: 4/5", "u4"),
        ]
        now = pr(1, createdAt=NEW, threads=[thread, resolved], comments=comments)
        [(_, text)] = self.nudge(now)
        lines = [line.removeprefix("- o/r#1 ") for line in text.splitlines() if line.startswith("- ")]
        self.assertEqual(
            lines, ["COMMENT by me rating=3/5 u2", "COMMENT by bot rating=4/5 u4", "THREAD by ann on a.py t1"]
        )
        comments[2]["body"] = "Rating: 4/5, footer added"
        self.assertEqual(self.nudge(now), [])
        comments[2]["body"] = "Rating: 5/5"
        [(_, text)] = self.nudge(now)
        self.assertIn("COMMENT by bot rating=5/5 u4", text)

    def test_cuts_a_long_list_to_what_agent_manager_accepts(self):
        now = pr(1, createdAt=NEW, comments=[comment("ann", "x", f"u{n}" + "é" * 200) for n in range(30)])
        [(_, text)] = self.nudge(now)
        self.assertLess(len(text.encode()), 8000)
        self.assertRegex(text, r"\n- and \d+ more on the PR\nThis is a review note")
        self.assertEqual(self.nudge(now), [])

    def test_finds_a_session_by_name_and_skips_one_that_is_not_running(self):
        self.sessions(("bb01", "x-#7-fix", True), ("bb02", "x-#8-fix", False))
        prs = [pr(n, createdAt=NEW, comments=[comment("ann", "x", f"u{n}")]) for n in (7, 8)]
        [(session, text)] = self.nudge(*prs)
        self.assertEqual(session, "bb01")
        self.assertNotIn("#8", text)

    def test_finds_a_session_by_its_worktree(self):
        repo, tree = self.tmp / "repo", self.tmp / "tree"
        who = ("-c", "user.name=t", "-c", "user.email=t@t")
        subprocess.run(["git", *who, "commit", "-q", "--allow-empty", "-m", "x"], cwd=repo, check=True)
        subprocess.run(["git", "worktree", "add", "-q", str(tree)], cwd=repo, check=True, capture_output=True)
        now = pr(9, createdAt=NEW, comments=[comment("ann", "x", "u9")])
        self.sessions(("cc01", "main-checkout", True))
        self.assertEqual((self.nudge(now), self.code), ([], 0))
        self.sessions(("cc02", "own-name", True), directory=tree)
        (self.tmp / "no-pr").touch()
        self.assertEqual((self.nudge(now), self.code), ([], 0))
        (self.tmp / "no-pr").unlink()
        [(session, _)] = self.nudge(now)
        self.assertEqual(session, "cc02")

    def test_tries_again_after_a_failure(self):
        now = pr(1, createdAt=OLD, comments=[comment("ann", "x", "u1")])
        for down in ("send-down", "gh-down", "am-down"):
            (self.tmp / down).touch()
            self.assertEqual((self.nudge(now), self.code), ([], 1), down)
            self.assertTrue(self.err.getvalue(), down)
            (self.tmp / down).unlink()
        self.assertEqual(len(self.nudge(now)), 1)
        self.assertEqual(self.nudge(now), [])

    def test_sends_nothing_when_an_old_thread_is_reopened(self):
        old = {**comment("ann", "x", "t1"), "updatedAt": OLD, "path": "a.py"}
        thread = {"isResolved": True, "comments": {"nodes": [old]}}
        self.assertEqual(self.nudge(pr(1, createdAt=OLD, threads=[thread])), [])
        self.assertEqual(self.nudge(pr(1, createdAt=OLD, threads=[{**thread, "isResolved": False}])), [])

    def test_waits_for_github_to_work_out_whether_an_old_pr_conflicts(self):
        self.assertEqual(self.nudge(pr(1, createdAt=OLD, mergeable="UNKNOWN")), [])
        self.assertEqual(self.nudge(pr(1, createdAt=OLD, mergeable="CONFLICTING")), [])

    def test_reports_a_close_once_and_nothing_old_when_reopened(self):
        now = pr(1, createdAt=NEW, comments=[comment("ann", "x", "u1")])
        self.assertEqual(len(self.nudge(now)), 1)
        [(_, text)] = self.nudge()
        self.assertIn("- o/r#1 CLOSED", text)
        self.assertEqual(self.nudge(), [])
        self.assertEqual(self.nudge(now), [])
        self.assertEqual(len(self.nudge()), 1)


if __name__ == "__main__":
    unittest.main()
