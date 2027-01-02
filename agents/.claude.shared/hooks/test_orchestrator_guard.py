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
        (self.tmp / "scratch/mate.yaml").touch()
        for path in ("app/zsh/.zshrc", "app/zsh/.token#enc", "home/.zshrc"):
            (self.tmp / path).parent.mkdir(parents=True, exist_ok=True)
            (self.tmp / path).touch()
        for repo in (self.repo, self.worktree, self.other):
            (repo / "zsh").mkdir(exist_ok=True)
            (repo / "mate.yaml").write_text("sources: [zsh]\n")
        self.mate_source = self.repo
        (self.tmp / "sessions").write_text(json.dumps(SESSIONS))
        (self.tmp / "groups").write_text(json.dumps(GROUPS))
        self.stub(f'cat "{self.tmp}/$1"')

    def stub(self, body):
        path = self.tmp / "bin/agent-manager"
        path.parent.mkdir(exist_ok=True)
        path.write_text(f"#!/bin/sh\n{body}\n")
        path.chmod(0o755)

    def call(self, session_id, tool, **tool_input):
        return self.hook(
            session_id, "PreToolUse", tool_name=tool, tool_input=tool_input
        )

    def codex_call(self, tool, workdir, command):
        """Codex sets no CLAUDE_PROJECT_DIR, and its payload cwd is the command's, not the session's."""
        return self.hook(
            "orch",
            "PreToolUse",
            claude=False,
            cwd=str(workdir),
            tool_name=tool,
            tool_input={"command": command},
        )

    def hook(self, session_id, event, claude=True, **fields):
        env = {
            **os.environ,
            "PATH": f"{self.tmp}/bin:{os.environ['PATH']}",
            "HOME": str(self.tmp / "home"),
            "XDG_CONFIG_HOME": str(self.tmp / "home/.config"),
            "XDG_STATE_HOME": str(self.tmp / "home/.local/state"),
            "STATEMATE_DIR": str(self.mate_source),
        }
        env.pop("AGENT_MANAGER_SESSION_ID", None)
        env.pop("CLAUDE_PROJECT_DIR", None)
        if claude:
            env["CLAUDE_PROJECT_DIR"] = str(self.repo)
        if session_id:
            env["AGENT_MANAGER_SESSION_ID"] = session_id
        payload = {"hook_event_name": event, "cwd": str(self.repo), **fields}
        return subprocess.run(
            [sys.executable, HOOK],
            input=json.dumps(payload),
            env=env,
            cwd=self.repo,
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

    def test_codex_patches_are_refused_by_the_paths_they_change(self):
        def patch(*lines):
            return "\n".join(["*** Begin Patch", *lines, "*** End Patch"])

        for command in (
            patch("*** Update File: zsh/.zshrc", "@@", "-a", "+b"),
            patch(f"*** Add File: {self.worktree}/new/dir/a.txt", "+a"),
            patch(f"*** Delete File: {self.other}/a", "*** Delete File: a"),
            patch(f"*** Update File: {self.other}/a", "*** Move to: a b.txt"),
        ):
            with self.subTest(command):
                self.assertRefused(self.call("orch", "apply_patch", command=command))
                self.assertPassed(self.call("worker", "apply_patch", command=command))
        elsewhere = patch(f"*** Add File: {self.other}/a", "+*** Add File: a")
        self.assertPassed(self.call("orch", "apply_patch", command=elsewhere))

    def test_codex_judges_by_the_session_directory(self):
        for workdir in (self.other, self.tmp):
            with self.subTest(workdir.name):
                commit = f"git -C {self.repo} commit -m x"
                self.assertRefused(self.codex_call("Bash", workdir, commit))
        self.assertRefused(self.codex_call("Bash", self.worktree, "git commit -m x"))
        self.assertPassed(self.codex_call("Bash", self.other, "git commit -m x"))
        patch = "*** Begin Patch\n*** Add File: a\n+a\n*** End Patch"
        self.assertPassed(self.codex_call("apply_patch", self.other, patch))
        self.assertRefused(self.codex_call("apply_patch", self.repo, patch))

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

    def test_mate_commands_that_write_the_source_are_refused(self):
        for command in (
            "mate edit zsh/.zshrc",
            "mate rename zsh/.zshrc .zprofile",
            "mate encrypt zsh/.zshrc",
            "mate decrypt zsh/.token",
            "mate add ~/.bashrc",
            "mate delete ~/.zshrc",
            "mate rekey --generate",
            "VISUAL=/tmp/e.sh mate edit zsh/.zshrc",
            "cd /elsewhere && mate edit zsh/.zshrc",
            'cd "$dir" && STATEMATE_DIR="$dir" mate -p work edit zsh/.zshrc',
            "mate edit zsh/.zshrc -c mate.yaml",
            f"cd {self.tmp}/scratch && mate encrypt ~/.zshrc",
            f"cd {self.tmp}/scratch && mate decrypt zsh/.token",
            "mate encrypt mate.yaml",
            f"STATEMATE_DIR={self.tmp}/none mate edit x; git commit -m x",
        ):
            with self.subTest(command):
                self.assertRefused(self.call("orch", "Bash", command=command))
                self.assertPassed(self.call("worker", "Bash", command=command))

        self.mate_source = self.other
        for command in (
            f"STATEMATE_DIR={self.worktree} mate edit zsh/.zshrc",
            f"mate --config={self.repo}/mate.yaml edit zsh/.zshrc",
        ):
            with self.subTest(command):
                self.assertRefused(self.call("orch", "Bash", command=command))

    def test_other_mate_commands_pass(self):
        for command in (
            "mate status && mate diff && mate cat zsh/.zshrc && mate eval x && mate managed edit",
            f"mate encrypt {self.tmp}/scratch/token",
            f"cd {self.tmp}/scratch && mate decrypt token",
            f"cd {self.tmp}/scratch && mate encrypt mate.yaml",
            f"cd {self.tmp}/scratch && mate encrypt mate",
            f"STATEMATE_DIR={self.other} mate edit zsh/.zshrc",
        ):
            with self.subTest(command):
                self.assertPassed(self.call("orch", "Bash", command=command))
        self.mate_source = self.other
        self.assertPassed(self.call("orch", "Bash", command="mate edit zsh/.zshrc"))

    def test_a_failing_mate_lookup_lets_the_call_through(self):
        self.mate_source = self.tmp / "none"
        self.assertPassed(self.call("orch", "Bash", command="mate edit zsh/.zshrc"))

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

    def test_session_start_tells_only_an_orchestrator(self):
        for session_id in ("orch", "epic"):
            with self.subTest(session=session_id):
                result = self.hook(session_id, "SessionStart", source="clear")
                self.assertPassed(result)
                self.assertIn("orchestrates this repo", result.stdout)
                self.assertEqual(result.stdout.count("\n"), 1)
        for session_id in ("worker", "review", "reviewer", None):
            with self.subTest(session=session_id):
                result = self.hook(session_id, "SessionStart", source="clear")
                self.assertPassed(result)
                self.assertEqual(result.stdout, "")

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
                start = self.hook("orch", "SessionStart", source="startup")
                self.assertEqual((start.returncode, start.stdout), (0, ""))


if __name__ == "__main__":
    unittest.main()
