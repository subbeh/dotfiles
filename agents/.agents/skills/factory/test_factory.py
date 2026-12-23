"""Tests for factory.py. Run: python3 -m unittest test_factory (from this folder)."""

import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
import unittest.mock
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).parent))
import factory


def git(cwd, *args):
    subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True)


class FactoryTest(unittest.TestCase):
    def setUp(self):
        tmp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.repo, self.wt, self.dir = tmp / "repo", tmp / "wt", tmp / "factory"
        self.repo.mkdir()
        git(self.repo, "init", "-q", "-b", "main")
        git(
            self.repo,
            "-c",
            "user.name=t",
            "-c",
            "user.email=t@t",
            "commit",
            "-q",
            "--allow-empty",
            "-m",
            "base",
        )
        git(self.repo, "worktree", "add", "-q", "-b", "factory/x", str(self.wt))
        (self.wt / "fixed").write_text("")
        git(self.wt, "add", "fixed")
        git(
            self.wt,
            "-c",
            "user.name=t",
            "-c",
            "user.email=t@t",
            "commit",
            "-q",
            "-m",
            "fix",
        )
        (self.dir / "DME-1").mkdir(parents=True)
        (self.dir / "config.json").write_text(
            json.dumps({"base": "main", "protected": [], "enabled": True})
        )
        self.checks(0)
        os.environ["FACTORY_DIR"] = str(self.dir)
        self.addCleanup(os.environ.pop, "FACTORY_DIR")
        self.notes = []
        for name, fake in {"aven": self.aven, "cleanup": lambda st: None}.items():
            self.addCleanup(setattr, factory, name, getattr(factory, name))
            setattr(factory, name, fake)

    def aven(self, *args, input=None):
        if args[0] == "note":
            self.notes.append(input)
        return subprocess.CompletedProcess(args, 0, "", "")

    def checks(self, code):
        (self.dir / "checks.sh").write_text(f"exit {code}\n")

    def run_in(self, state, **kw):
        st = {
            "ref": "DME-1",
            "title": "x",
            "state": state,
            "since": time.time(),
            "round": 1,
            "escalated": False,
            "risk": "low",
            "kind": "feature",
            "security": False,
            "repro": None,
            "branch": "factory/x",
            "worktree": str(self.wt),
            "base": "main",
            "pr": None,
            "usage": {},
            "history": [],
        } | kw
        factory.save(st)

    def write(self, name, text):
        (self.dir / "DME-1" / name).write_text(text)

    def cli(self, *argv):
        err = io.StringIO()
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(err):
            code = factory.main(list(argv))
        return code, err.getvalue()

    def test_illegal_move_is_refused(self):
        self.run_in("intake")
        code, err = self.cli("advance", "DME-1", "build")
        self.assertEqual(code, 1)
        self.assertIn("intake → build is not a move", err)
        self.assertEqual(factory.load("DME-1")["state"], "intake")

    def test_missing_or_stale_verdict_line_is_refused(self):
        self.run_in("intake")
        self.write("intake.md", "## Summary\n\nLooks fine.\n")
        code, err = self.cli("advance", "DME-1", "spec")
        self.assertEqual(code, 1)
        self.assertIn("intake.md opens with '## Summary'", err)
        # A verdict written before the run entered its state is an earlier round's, not evidence.
        self.write("intake.md", "VERDICT: ACCEPT risk=low kind=feature security=no\n")
        old = time.time() - 60
        os.utime(self.dir / "DME-1" / "intake.md", (old, old))
        code, err = self.cli("advance", "DME-1", "spec")
        self.assertIn("predates this intake stage", err)
        self.assertEqual(factory.load("DME-1")["state"], "intake")

    def test_failing_check_sends_the_run_back_to_build(self):
        self.run_in("check")
        self.checks(1)
        self.assertEqual(self.cli("check", "DME-1")[0], 0)
        st = factory.load("DME-1")
        self.assertEqual((st["state"], st["round"]), ("build", 2))
        self.assertTrue(
            (self.dir / "DME-1" / "checks.md").read_text().startswith("RESULT: FAIL")
        )
        self.assertIn("factory: check → build", self.notes[-1])

    def test_round_cap_escalates_to_awaiting_you(self):
        self.run_in("review", round=3)
        self.write(
            "review.md", "VERDICT: CHANGES\n\n## Summary\n\nfactory.py:1 is wrong.\n"
        )
        self.assertEqual(self.cli("advance", "DME-1", "build")[0], 0)
        st = factory.load("DME-1")
        self.assertEqual(
            (st["state"], st["round"], st["escalated"]), ("awaiting-you", 3, True)
        )

    def test_codex_review_needs_a_verdict_to_become_the_stage_file(self):
        agents, bin_ = self.dir / "agents", self.dir / "bin"
        agents.mkdir()
        bin_.mkdir()
        (agents / "factory-reviewer.md").write_text("---\nname: x\n---\nROLE\n")
        (bin_ / "codex").write_text(
            '#!/bin/sh\nwhile [ "$1" != -o ]; do shift; done\n'
            'cat >"$FACTORY_DIR/prompt"; printf "$REPLY_TEXT" >"$2"\n'
            """echo '{"type":"turn.completed","usage":{"input_tokens":100,"cached_input_tokens":90,"output_tokens":5}}'\n"""
        )
        (bin_ / "codex").chmod(0o755)
        env = {"PATH": f"{bin_}:{os.environ['PATH']}", "REPLY_TEXT": "Looks fine\\n"}
        self.run_in("review")
        with (
            unittest.mock.patch.object(factory, "AGENTS", agents),
            unittest.mock.patch.dict(os.environ, env),
        ):
            code, err = self.cli("review", "DME-1", "review")
            self.assertEqual(code, 1)
            self.assertIn("without a verdict", err)
            self.assertFalse((self.dir / "DME-1" / "review.md").exists())
            os.environ["REPLY_TEXT"] = "VERDICT: PASS\\n"
            self.assertEqual(self.cli("review", "DME-1", "review"), (0, ""))
        self.assertTrue((self.dir / "prompt").read_text().startswith("ROLE\n"))
        self.assertEqual(
            (self.dir / "DME-1" / "review.md").read_text(), "VERDICT: PASS\n"
        )
        self.assertEqual(factory.load("DME-1")["usage"]["review"]["tokens"], 15)

    def test_bug_repro_must_fail_at_base_and_pass_at_head(self):
        self.run_in("check", kind="bug", repro="test -f fixed")
        self.assertEqual(self.cli("check", "DME-1")[0], 0)
        self.assertEqual(factory.load("DME-1")["state"], "review")
        self.assertIn("exit 1 at base", (self.dir / "DME-1" / "checks.md").read_text())

    def test_bug_repro_in_markdown_backticks_runs_as_written(self):
        # Unstripped, bash would run the printed "ok" as a command and fail at HEAD.
        self.run_in("check", kind="bug", repro="`test -f fixed && echo ok`")
        self.assertEqual(self.cli("check", "DME-1")[0], 0)
        self.assertEqual(factory.load("DME-1")["state"], "review")

    def test_approve_merges_a_moved_base_when_git_only_fast_forwards(self):
        for key, value in {
            "user.name": "t",
            "user.email": "t@t",
            "commit.gpgsign": "false",
            "merge.ff": "only",
            "remote.origin.url": str(self.repo),
            "remote.origin.fetch": "+refs/heads/*:refs/remotes/origin/*",
        }.items():
            git(self.repo, "config", key, value)
        git(self.repo, "commit", "-q", "--allow-empty", "-m", "newer base")
        self.run_in("awaiting-you")
        self.write("pr.md", "title\n\nbody\n")
        self.checks(1)  # stops before the push
        self.assertIn("checks fail after merging", self.cli("approve", "DME-1")[1])

    def test_init_enables_only_when_checks_pass_on_base(self):
        self.checks(1)
        with unittest.mock.patch.object(factory, "main_checkout", lambda: self.repo):
            code, err = self.cli("init")
            cfg = json.loads((self.dir / "config.json").read_text())
            self.assertEqual((code, cfg["enabled"]), (1, False))
            self.assertIn("checks.sh exited 1 on main", err)
            self.assertIn(".github/workflows/**", cfg["protected"])
            self.checks(0)
            self.assertEqual(self.cli("init")[0], 0)
        self.assertTrue(json.loads((self.dir / "config.json").read_text())["enabled"])

    def test_branch_name_carries_no_ref_and_avoids_taken_names(self):
        title = "fix(agents): keep DME-1 out of x"
        self.assertEqual(
            factory.branch_for(self.repo, "DME-1", title), "factory/keep-out-of-x"
        )
        git(self.repo, "branch", "factory/keep-out-of-x")
        branch = factory.branch_for(self.repo, "DME-1", title)
        self.assertEqual(branch, "factory/keep-out-of-x-2")
        self.assertNotIn("dme-1", branch.lower())


if __name__ == "__main__":
    unittest.main()
