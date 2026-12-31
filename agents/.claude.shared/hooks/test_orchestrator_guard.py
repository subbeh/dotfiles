"""Tests for orchestrator-guard.py, with real repos and a stub agent-manager.

Run: python3 -m unittest test_orchestrator_guard (from this folder).
"""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HOOK = Path(__file__).with_name("orchestrator-guard.py")


def session(id, name, group, spawned_by=None, archived=False):
    return {
        "id": id,
        "name": name,
        "group": group,
        "spawned_by": spawned_by,
        "archived": archived,
    }


SESSIONS = [
    session("orch", "tasks", "app"),
    session("epic", "planner", "app"),
    session("reviewer", "commit", "app"),
    session("worker", "app-1-fix", "app/tasks", "orch"),
    session("epicworker", "app-2-fix", "app/calendar", "epic"),
    session("review", "review-pr-7", "app/review", "reviewer"),
]
GROUPS = [{"path": p} for p in ("app", "app/tasks", "app/calendar", "app/review")]


class OrchestratorGuardTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.repo, self.worktree, self.other = (
            self.tmp / d for d in ("app", "app-worktrees/x", "other")
        )
        for repo in (self.repo, self.other):
            subprocess.run(["git", "init", "-q", repo], check=True)
        git = ["git", "-C", self.repo, "-c", "user.name=t", "-c", "user.email=t@t"]
        subprocess.run(
            [*git, "commit", "-q", "--allow-empty", "-m", "base"], check=True
        )
        subprocess.run(
            [*git, "worktree", "add", "-q", self.worktree],
            check=True,
            capture_output=True,
        )
        (self.tmp / "scratch").mkdir()
        (self.tmp / "sessions").write_text(json.dumps(SESSIONS))
        (self.tmp / "groups").write_text(json.dumps(GROUPS))
        self.stub(f'cat "{self.tmp}/$1"')

    def stub(self, body):
        path = self.tmp / "bin/agent-manager"
        path.parent.mkdir(exist_ok=True)
        path.write_text(f"#!/bin/sh\n{body}\n")
        path.chmod(0o755)

    def call(self, session_id, tool, **tool_input):
        env = {
            **os.environ,
            "PATH": f"{self.tmp}/bin:{os.environ['PATH']}",
            "CLAUDE_PROJECT_DIR": str(self.repo),
        }
        env.pop("AGENT_MANAGER_SESSION_ID", None)
        if session_id:
            env["AGENT_MANAGER_SESSION_ID"] = session_id
        payload = {"tool_name": tool, "tool_input": tool_input, "cwd": str(self.repo)}
        return subprocess.run(
            [sys.executable, HOOK],
            input=json.dumps(payload),
            env=env,
            capture_output=True,
            text=True,
        )

    def assertRefused(self, result):
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("/tasks-pickup <ref>", result.stderr)

    def assertPassed(self, result):
        self.assertEqual((result.returncode, result.stderr), (0, ""))

    def test_orchestrator_is_refused_in_its_repo_and_worktrees(self):
        for session_id in ("orch", "epic"):
            for root in (self.repo, self.worktree):
                with self.subTest(session=session_id, root=root.name):
                    self.assertRefused(
                        self.call(session_id, "Edit", file_path=f"{root}/a.txt")
                    )
                    self.assertRefused(
                        self.call(
                            session_id, "Write", file_path=f"{root}/new/dir/a.txt"
                        )
                    )
                    self.assertRefused(
                        self.call(
                            session_id, "NotebookEdit", notebook_path=f"{root}/a.ipynb"
                        )
                    )
                    self.assertRefused(
                        self.call(
                            session_id, "Bash", command=f"cd {root} && git commit -m x"
                        )
                    )

    def test_guarded_commands(self):
        for command in (
            "wt switch -c fix",
            f"wt -C {self.repo} switch --create fix",
            "git status # don't\ngit worktree add ../x",
            f"cd {self.other} && git -C '{self.worktree}' apply x.patch",
            "cat a#tmpl && GIT_EDITOR=true git -c a.b=c commit",
            "if true; then git \\\n  commit; fi",
            "git cherry-pick abc",
            "git revert abc",
            "git merge fix",
            "git am x.patch",
        ):
            with self.subTest(command):
                self.assertRefused(self.call("orch", "Bash", command=command))

    def test_orchestrator_may_do_the_rest(self):
        for root in (self.tmp / "scratch", self.other):
            self.assertPassed(self.call("orch", "Write", file_path=f"{root}/a.txt"))
        for command in (
            "git status && git log && wt switch main && git worktree list",
            "git merge-base main HEAD",
            f"cd {self.other} && git commit -m x",
            f"git -C {self.other} commit -m x",
            "agent-manager send w 'then; git commit it'",
            "aven note X --stdin <<'EOF'\ngit commit\nEOF\ngit status",
        ):
            with self.subTest(command):
                self.assertPassed(self.call("orch", "Bash", command=command))

    def test_other_sessions_are_never_refused(self):
        for session_id in ("worker", "review", "reviewer", None):
            with self.subTest(session=session_id):
                self.assertPassed(
                    self.call(session_id, "Edit", file_path=f"{self.repo}/a.txt")
                )
                self.assertPassed(
                    self.call(session_id, "Bash", command="git commit -m x")
                )

    def test_a_failing_lookup_lets_the_call_through(self):
        for name, body in {
            "error": "exit 1",
            "garbage": "echo no",
            "hangs": "exec sleep 20",
        }.items():
            with self.subTest(name):
                self.stub(body)
                self.assertEqual(
                    self.call(
                        "orch", "Edit", file_path=f"{self.repo}/a.txt"
                    ).returncode,
                    0,
                )


if __name__ == "__main__":
    unittest.main()
