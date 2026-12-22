# agent-manager

## Build and run

The recipe is Capturing a TUI frame in `.github/CONTRIBUTING.md`, minus the outer tmux
the user does not need: a throwaway `HOME` and a short `TMUX_TMPDIR`, since a
socket path under the worktree runs past the 104-character limit.

agent-manager also reads inherited `AGENT_MANAGER_*` and `XDG_*` variables
before `HOME`, so drop them all and name the sandbox's config directory, or the
PR's build opens the live `state.db`:

```sh
go build -o <sandbox>/agent-manager .
mkdir -p <sandbox>/home <sandbox>/sock <sandbox>/config
env -u TMUX $(env | sed -nE 's/^((AGENT_MANAGER|XDG)_[A-Za-z0-9_]*)=.*/-u \1/p') \
  HOME=<sandbox>/home TMUX_TMPDIR=<sandbox>/sock \
  AGENT_MANAGER_CONFIG_DIR=<sandbox>/config <sandbox>/agent-manager
```

`CLAUDE_CONFIG_DIR` stays inherited, so Claude sessions there use the user's
login and live Claude config. A throwaway `HOME` has no other CLI logins, so
another agent CLI asks to sign in.

## Test plan

Cover both keyboard and mouse.

## Clean up

Name the sandbox's socket, so the user's own server is untouched. Do the same
for `<sandbox>-base` when it ran:

```sh
tmux -S <sandbox>/sock/tmux-$(id -u)/agentmgr kill-server
```
