#!/usr/bin/env bash
# Start nvim on the deployed config plus this checkout's changes; fail on mason.log errors.
# Linux only: macOS `script` takes other arguments.
# shortcut: plugins and Mason packages are the real nvim's (XDG_DATA_HOME); redirect it if a run must not touch them.
set -euo pipefail

src=$(cd "$(dirname "$0")/.config/nvim" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/config" "$tmp/state"
cp -RL "${XDG_CONFIG_HOME:-$HOME/.config}/nvim" "$tmp/config/nvim"
# Files with a # attribute (templates, imports) come from the deployed copy.
(cd "$src" && find . -type f ! -path '*#*' -exec cp --parents -t "$tmp/config/nvim" {} +)

# A pty, because headless nvim skips mason-nvim-lint's ensure_installed; 12 s lets async installs run.
if ! XDG_CONFIG_HOME=$tmp/config XDG_STATE_HOME=$tmp/state timeout --foreground 40 script -qec \
  "nvim -i NONE -c 'lua vim.defer_fn(function() vim.cmd([[qa!]]) end, 12000)'" /dev/null </dev/null >"$tmp/out"; then
  cat "$tmp/out"
  echo "check-start: nvim failed to start or did not quit" >&2
  exit 1
fi

log=$(find "$tmp/state" -name mason.log)
if [[ -z $log ]]; then
  echo "check-start: nvim wrote no mason.log" >&2
  exit 1
fi
if grep ERROR "$log"; then
  exit 1
fi
