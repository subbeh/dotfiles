"""PreToolUse hook: refuses edits, commits and new worktrees by a /tasks-pickup orchestrator in its own repo.

Exit 2 refuses and shows stderr to Claude. Any failure of the hook itself lets the call through.
"""

import json
import os
import re
import shlex
import subprocess
import sys

HEREDOC = re.compile(
    r"(?<!<)<<(?!<)-?\s*(['\"]?)(\w+)\1([^\n]*)\n.*?^\s*\2\s*$",
    re.DOTALL | re.MULTILINE,
)
TOKEN = re.compile(
    r"""(?P<sep>[;&|()\n]+)|\#[^\n]*|(?P<word>(?:[^\s;&|()'"\\]|\\.|'[^']*'|"(?:\\.|[^"\\])*")+)""",
    re.DOTALL,
)
PREFIX = re.compile(r"\w+=.*|[{!]|if|then|else|do|while|time", re.DOTALL)
GIT_GUARDED = (["am"], ["apply"], ["cherry-pick"], ["commit"], ["merge"], ["revert"])
GIT_VALUE_OPTIONS = {"-C", "-c", "--git-dir", "--work-tree", "--config"}


def run(*cmd):
    return subprocess.run(
        cmd, capture_output=True, text=True, timeout=3, check=True
    ).stdout


def simple_commands(script):
    """Yield the word list of each simple command, leaving out heredoc bodies and comments."""
    script = HEREDOC.sub(r"\3", script).replace("\\\n", " ")
    words = []
    for token in TOKEN.finditer(script):
        if token["word"]:
            words.append("".join(shlex.split(token["word"])))
        elif token["sep"]:
            yield words
            words = []
    yield words


def resolve(base, path):
    # shortcut: a path built from a shell variable isn't followed, so that call passes; expand it if one slips by
    if base is None or "$" in path or "`" in path or path == "-":
        return None
    return os.path.join(base, os.path.expanduser(path))


def bash_targets(script, cwd):
    """Yield the directory of each guarded command in the script."""
    for words in simple_commands(script):
        while words and PREFIX.fullmatch(words[0]):
            words = words[1:]
        if not words:
            continue
        name, args, directory = words[0], words[1:], cwd
        if name == "cd":
            cwd = resolve(cwd, args[0] if args else "~")
        if name not in ("git", "wt"):
            continue
        while args and args[0].startswith("-"):
            if args[0] == "-C" and len(args) > 1:
                directory = resolve(directory, args[1])
            args = args[2 if args[0] in GIT_VALUE_OPTIONS else 1 :]
        if name == "git":
            guarded = args[:1] in GIT_GUARDED or args[:2] == ["worktree", "add"]
        else:
            guarded = args[:1] == ["switch"] and bool({"-c", "--create"} & set(args))
        if guarded and directory:
            yield directory


def repo(path):
    """The git dir a path's repo shares with all its worktrees, or None outside a repo."""
    while not os.path.isdir(path):
        path = os.path.dirname(path)
    try:
        return run(
            "git", "-C", path, "rev-parse", "--path-format=absolute", "--git-common-dir"
        )
    except subprocess.CalledProcessError:
        return None


def is_orchestrator(session_id):
    """/tasks-pickup files its workers in <group>/<session name>, or in <group>/<epic slug> for an epic."""
    sessions = json.loads(run("agent-manager", "sessions", "--json"))
    me = next(s for s in sessions if s["id"] == session_id)
    prefix = f"{me['group']}/" if me["group"] else ""
    if any(
        s.get("spawned_by") == session_id
        and not s["archived"]
        and s["group"].rpartition("/")[0] == me["group"]
        and s["group"] not in (me["group"], prefix + "review")
        for s in sessions
    ):
        return True
    groups = json.loads(run("agent-manager", "groups", "--json"))
    return any(g["path"] == prefix + me["name"] for g in groups)


def main():
    session_id = os.environ.get("AGENT_MANAGER_SESSION_ID")
    if not session_id:
        return 0
    call = json.load(sys.stdin)
    args, cwd = call["tool_input"], call["cwd"]
    if call["tool_name"] == "Bash":
        targets = list(bash_targets(args["command"], cwd))
    else:
        targets = [os.path.join(cwd, args.get("file_path") or args["notebook_path"])]
    if not targets:
        return 0
    own = repo(os.environ.get("CLAUDE_PROJECT_DIR") or cwd)
    if not own or own not in map(repo, targets) or not is_orchestrator(session_id):
        return 0
    print(
        "Refused: this session orchestrates this repo's tasks, so it never edits the repo or its worktrees itself. "
        "Create a task for the change (aven add), then run /tasks-pickup <ref> to start a worker on it. "
        "Don't make the change another way.",
        file=sys.stderr,
    )
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        print(f"orchestrator-guard: {error!r}", file=sys.stderr)
        sys.exit(0)
