# Git Hooks

This directory contains git hooks for the dotfiles repository.

## Installation

Run the install script from the repository root:

```bash
./git/.githooks/install.sh
```

This copies hooks from `git/.githooks/` to `.git/hooks/` in the dotfiles repository.

## Available Hooks

### pre-commit

Refuses agent commits made outside the `dotfiles-commit` skill, scans staged changes for secrets
using [gitleaks](https://github.com/gitleaks/gitleaks), lints staged shell and Lua files, and runs the skill and Claude hook
tests when one of those is staged.

**Behavior:**
- Refuses the commit when `CLAUDECODE`, `AI_AGENT`, `CODEX_THREAD_ID` or `AGENT_MANAGER_SESSION_ID`
  is set, unless `DOTFILES_COMMIT_SKILL` is too; the skill sets it on its commit command
- Scans only staged changes (`git diff --cached` piped to `gitleaks stdin`)
- On a finding or a failed scan (gitleaks missing included), asks for confirmation in a terminal
  and blocks the commit without one
- Lints the staged content and blocks the commit on a finding: `shellcheck -x -P SCRIPTDIR -S warning`
  on bash and sh scripts, `stylua --check` and `luacheck` on Lua. Skips zsh, `#tmpl`, `#enc`,
  `.archive/` and, with a message, any linter that isn't installed
- When paths under `agents/.agents/skills/` or `agents/.claude.shared/hooks/` are staged, runs every
  `*.test.sh` and `test_*.py` in both on the staged content and blocks the commit if one fails
- Can be bypassed with `git commit --no-verify` if needed

**Requirements:**
- gitleaks must be installed (included in `git/.mate.yaml`)
- python3 and jq for the tests
- shellcheck, stylua and luacheck for linting

**Testing:**
To test the hook, stage a file containing a secret pattern and attempt to commit:

```bash
echo "token=ghp_$(openssl rand -hex 18)" > test.txt
git add test.txt
git commit -m "test"  # Hook should trigger
git reset HEAD test.txt
rm test.txt
```

## Maintenance

After modifying hooks in `git/.githooks/`, run the install script again to update `.git/hooks/`.

Hook files in `.git/hooks/` are not tracked by git, so the install script must be run on each clone of the repository.
