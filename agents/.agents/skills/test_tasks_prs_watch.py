"""Tests for tasks_prs_watch.py. Run: python3 -m unittest test_tasks_prs_watch (from this folder)."""

import contextlib
import io
import json
import os
import sys
import tempfile
import unittest
import unittest.mock
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).parent))
import tasks_prs_watch as watch


def comment(who, body, url="u1"):
    return {"author": {"login": who}, "updatedAt": "t", "url": url, "body": body}


def pr(n, **over):
    rollup = {"state": over.pop("ci", "PENDING"), "contexts": {"nodes": over.pop("checks", [])}}
    return {
        "number": n,
        "isDraft": False,
        "mergeable": "MERGEABLE",
        "mergeStateStatus": "BLOCKED",
        "reviewDecision": "REVIEW_REQUIRED",
        "headRefOid": "abcdef0123",
        "comments": {"nodes": over.pop("comments", [])},
        "reviews": {"nodes": []},
        "reviewThreads": {"nodes": over.pop("threads", [])},
        "commits": {"nodes": [{"commit": {"statusCheckRollup": rollup}}]},
        **over,
    }


class WatchTest(unittest.TestCase):
    def setUp(self):
        tmp = self.enterContext(tempfile.TemporaryDirectory())
        self.enterContext(unittest.mock.patch.dict(os.environ, XDG_STATE_HOME=tmp))
        self.sleep = self.enterContext(unittest.mock.patch.object(watch.time, "sleep"))

    def run_main(self, *passes, argv=("--once",), closed="MERGED"):
        """Run main() against one list of open PRs (or an error) per pass."""
        passes = iter(passes)

        def gh(*args):
            if args[0] == "repo":
                return "o/r\n"
            if args[0] == "pr":
                return json.dumps({"state": closed})
            prs = next(passes)
            if isinstance(prs, Exception):
                raise prs
            return json.dumps({"data": {"viewer": {"login": "me"}, "search": {"nodes": prs}}})

        out = io.StringIO()
        with unittest.mock.patch.object(watch, "gh", gh), contextlib.redirect_stdout(out):
            self.code = watch.main(list(argv))
        return out.getvalue().splitlines()

    def test_first_run_takes_old_feedback_as_read_but_reports_conditions(self):
        checks = [{"name": "lint", "conclusion": "FAILURE"}, {"context": "ok", "state": "SUCCESS"}]
        old = pr(1, comments=[comment("bot", "hi")], ci="FAILURE", checks=checks)
        self.assertEqual(self.run_main([old]), ["#1 NOW WATCHED", "#1 CI FAILED lint at abcdef012"])
        self.assertEqual(self.run_main([old]), [])

    def test_reports_new_feedback_once_and_leaves_out_own_noise_and_resolved(self):
        self.run_main([pr(1)])
        thread = {"isResolved": False, "comments": {"nodes": [{**comment("ann", "x", "t1"), "path": "a.py"}]}}
        resolved = {"isResolved": True, "comments": {"nodes": [{**comment("ann", "x", "t2"), "path": "b.py"}]}}
        comments = [
            comment("me", "mine", "u1"),
            comment("me", "nighthawk-run-detail Rating: 3/5", "u2"),
            comment("bot", "Quality Gate passed", "u3"),
            comment("bot", "Rating: 4/5", "u4"),
            comment("bot", "### Reviewing PR #1 - [x] Read the diff", "u5"),
        ]
        now = [pr(1, threads=[thread, resolved], comments=comments)]
        self.assertEqual(
            self.run_main(now),
            ["#1 COMMENT by me rating=3/5 u2", "#1 COMMENT by bot rating=4/5 u4", "#1 THREAD by ann on a.py t1"],
        )
        comments[3]["body"] = "Rating: 4/5, footer added"
        self.assertEqual(self.run_main(now), [])
        comments[3]["body"] = "Rating: 5/5"
        self.assertEqual(self.run_main(now), ["#1 COMMENT by bot rating=5/5 u4"])

    def test_waits_through_quiet_passes_and_exits_on_the_first_change(self):
        self.run_main([pr(1)])
        ready = pr(1, ci="SUCCESS", mergeStateStatus="BEHIND")
        out = self.run_main([pr(1)], RuntimeError("net"), [ready], argv=())
        self.assertEqual(out, ["#1 GREEN at abcdef012", "#1 BEHIND at abcdef012"])
        self.assertEqual((self.code, self.sleep.call_count), (0, 2))

    def test_reports_a_pr_that_left_the_list_unless_it_is_still_open(self):
        self.run_main([pr(1)])
        self.assertEqual(self.run_main([], closed="OPEN"), [])
        self.assertEqual(self.run_main([]), ["#1 MERGED"])

    def test_a_write_that_is_cut_off_keeps_the_last_state(self):
        self.run_main([pr(1)])

        def cut_off(path, text):
            path.write_bytes(text[:5].encode())
            raise OSError("disk full")

        with unittest.mock.patch.object(Path, "write_text", cut_off), self.assertRaises(OSError):
            self.run_main([pr(1)])
        self.assertEqual(self.run_main([pr(1)]), [])

    def test_gives_up_after_five_failures(self):
        self.assertEqual(self.run_main(*[RuntimeError("net")] * 5, argv=()), ["WATCH ERROR: net"])
        self.assertEqual(self.code, 1)


if __name__ == "__main__":
    unittest.main()
