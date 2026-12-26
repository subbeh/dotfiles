#!/usr/bin/env bash
# Usage: agent-manager.sh <sandbox> [--stub] [agent-manager arguments]
# Runs <sandbox>/agent-manager on a home, config and tmux socket of its own.
# --stub puts a fake `claude` that rests at its prompt on PATH, with its own
# Claude config, so sessions need no login and spend no tokens.
set -euo pipefail

sandbox=${1:?usage: agent-manager.sh <sandbox> [--stub] [arguments]}
shift
mkdir -p "$sandbox"/{home,sock,config}

# These are read before HOME, so an inherited one would open the live state.db.
for name in $(compgen -e | grep -E '^(AGENT_MANAGER|XDG)_|^TMUX(_PANE)?$'); do
  unset "$name"
done

if [[ ${1:-} == --stub ]]; then
  shift
  mkdir -p "$sandbox"/{bin,claude}
  cat >"$sandbox/bin/claude" <<'STUB'
#!/bin/sh
printf 'Claude Code v2.1.335\n\n❯ \n'
while :; do sleep 1; done
STUB
  chmod +x "$sandbox/bin/claude"
  export PATH=$sandbox/bin:$PATH CLAUDE_CONFIG_DIR=$sandbox/claude SHELL=/bin/sh
else
  # The claude wrapper on PATH runs $HOME/.local/bin/claude.
  mkdir -p "$sandbox/home/.local/bin"
  ln -sfn "$HOME/.local/bin/claude" "$sandbox/home/.local/bin/claude"
fi

export HOME=$sandbox/home TMUX_TMPDIR=$sandbox/sock AGENT_MANAGER_CONFIG_DIR=$sandbox/config
# exec keeps the pid, so killing a backgrounded run stops the manager itself.
exec "$sandbox/agent-manager" "$@"
