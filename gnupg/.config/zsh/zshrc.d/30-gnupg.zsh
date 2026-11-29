#!/bin/zsh

# gpg-agent is shared with the desktop session, so a pane that's used over SSH
# needs a terminal pinentry. 50-tmux.zsh keeps SSH_CONNECTION in step with the
# tmux client in use; before each command, set PINENTRY_USER_DATA to match.

if [[ -n "$TMUX" ]]; then
  function gnupg_pinentry_preexec() {
    if [[ -n "$SSH_CONNECTION" ]]; then
      export PINENTRY_USER_DATA=USE_CURSES
    else
      unset PINENTRY_USER_DATA
    fi
  }

  autoload -Uz add-zsh-hook
  add-zsh-hook preexec gnupg_pinentry_preexec
fi
