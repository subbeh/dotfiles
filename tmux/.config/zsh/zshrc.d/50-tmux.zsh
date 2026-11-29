#!/bin/zsh

# tmux project-specific environment setup
# Automatically set PROJECT_ROOT and cdh alias based on tmux window option

if [[ -n "$TMUX" ]]; then
  # Get project root from tmux window option
  _project_root=$(tmux show-option -wqv @project-root 2>/dev/null)

  if [[ -n "$_project_root" ]]; then
    export PROJECT_ROOT="$_project_root"
    alias cdh="cd \${PROJECT_ROOT:?not set}"
  fi

  unset _project_root
fi

# A shell keeps the SSH_CONNECTION it started with, so a pane opened over SSH
# still looks remote after you reattach locally. Before each prompt, ask
# _tmux_is_remote about the client used most recently and set it to match.
if [[ -n "$TMUX" ]]; then
  function tmux_remote_precmd() {
    local pid env
    pid=$(tmux display -p '#{client_pid}' 2>/dev/null)
    # a reattach or switch brings a new client pid; skip the ps walk until then
    [[ -n "$pid" && "$pid" != "$_tmux_remote_pid" ]] || return
    _tmux_remote_pid=$pid
    if _tmux_is_remote "$pid" >/dev/null; then
      # shortcut: keeps the old value when the session env lacks one (a local client attached last)
      env=$(tmux show-environment SSH_CONNECTION 2>/dev/null)
      [[ "$env" == SSH_CONNECTION=* ]] && export SSH_CONNECTION="${env#SSH_CONNECTION=}"
    else
      unset SSH_CONNECTION
    fi
  }

  autoload -Uz add-zsh-hook
  add-zsh-hook precmd tmux_remote_precmd
fi
