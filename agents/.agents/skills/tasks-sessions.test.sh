#!/usr/bin/env bash
# Tests tasks-sessions.sh against a real repo and stub aven and agent-manager.
# Run: bash tasks-sessions.test.sh
set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/tasks-sessions.sh"
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/tasks"
export TASKS="$tmp/tasks" SESSIONS="$tmp/sessions.json"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null

cat >"$tmp/bin/aven" <<'EOS'
#!/usr/bin/env bash
case $1 in
  show) f="$TASKS/${2^^}.json"; [[ -f $f ]] && jq .task "$f" ;;
  context) cat "$TASKS/$2.json" ;;
  search) for f in $(grep -lF -- "$4" "$TASKS"/*.json); do jq .task "$f"; done | jq -s . ;;
esac
EOS
# shellcheck disable=SC2016 # expands in the stub
printf '#!/bin/sh\n[ "$2" = --archived ] && exec cat "$SESSIONS"\njq "map(select(.archived | not))" "$SESSIONS"\n' >"$tmp/bin/agent-manager"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"

repo="$tmp/repo" wts="$tmp/repo-worktrees"
git init -q --bare -b main "$tmp/origin"
git clone -q "$tmp/origin" "$repo" 2>/dev/null
git -C "$repo" commit -q --allow-empty -m init
git -C "$repo" push -q origin HEAD
git -C "$repo" remote set-head origin main
worktree() { git -C "$repo" worktree add -q -b "$2" "$wts/$1"; }
commit() { echo "$2" >"$1/$2" && git -C "$1" add . && git -C "$1" commit -qm "$2"; }

# task <ref> <status> <note>...
task() {
  local ref=$1 st=$2
  shift 2
  jq -n --arg r "$ref" --arg s "$st" '{task: {ref: $r, status: $s}, notes: [$ARGS.positional[] | {body: .}]}' --args "$@" >"$TASKS/$ref.json"
}
# session <id> <name> <directory> <status> <running> [archived] [self]
session() {
  jq -n --arg i "$1" --arg n "$2" --arg d "$3" --arg st "$4" --argjson r "$5" --argjson a "${6:-false}" --argjson s "${7:-false}" \
    '{id: $i, name: $n, directory: $d, status: $st, running: $r, archived: $a, self: $s}'
}

worktree "done" am/t-0001-done
worktree dirty am/t-0002-dirty && touch "$wts/dirty/new"
worktree ahead am/t-0003-ahead && commit "$wts/ahead" lost
worktree picked am/t-0004-picked && commit "$wts/picked" landed
commit "$repo" other && git -C "$repo" cherry-pick am/t-0004-picked >/dev/null && git -C "$repo" push -q origin HEAD
worktree fac factory/thing
worktree none scratch
worktree held am/t-0010-held
worktree lifted am/t-0011-lifted
worktree busy am/t-0001-busy

task T-0001 "done" "Claimed by t-0001-old in $wts/done"
task T-0002 "done"
task T-0003 canceled
task T-0004 "done"
task T-0005 "done" "Claimed by mine(aa05) in $repo"
task T-0006 "done" "factory: queued → intake. branch factory/thing"
task T-0007 "done" "Claimed by both(aa07) in /gone"
task T-0008 todo "Claimed by both(aa07) in /gone" "Message to aa01: branch scratch is unrelated, see $wts/none"
task T-0009 "done"
task T-0010 "done" "Hold: until the demo is done"
task T-0011 "done" "Hold: until the demo is done" "Hold lifted: demo done"
{
  session aa01 t-0001-done "$wts/done" idle true
  session aa11 renamed-by-user "$wts/done" dead false true
  session aa02 t-0002-dirty "$wts/dirty" idle true
  session aa03 t-0003-ahead "$wts/ahead" idle true
  session aa05 mine "$repo" idle true
  session aa07 both "$repo" idle true
  session aa09 t-0009-x "$repo" idle true
  session aa19 t-0009-y "$repo" waiting true
  session aa29 t-0009-z "$repo" idle true false true
  session aa88 sub "$wts/busy/docs" idle true
  session aa99 t-0009-w /elsewhere idle true
} | jq -s . >"$SESSIONS"

fails=0
fail() {
  echo "FAIL $*"
  fails=$((fails + 1))
}
row() { grep -F -- "$1" <<<"$out" || true; }
has() { [[ " $(row "$1") " == *" $2 "* ]] || fail "$1 lacks '$2': $(row "$1")"; }
lacks() { [[ " $(row "$1") " != *" $2"* ]] || fail "$1 has '$2': $(row "$1")"; }

out=$(cd "$repo" && bash "$script")
[[ $(wc -l <<<"$out") -eq 12 ]] || fail "rows: $out"
has "(aa01)" close=yes
# Found by the worktree in the claim line, whatever its name.
has "(aa11)" tasks=T-0001:done
has "(aa11)" close=yes
has "(aa02)" dirty=1
lacks "(aa02)" close
has "(aa03)" unpushed=1
lacks "(aa03)" close
# Landed on main as an identical patch.
has "dir=$wts/picked" "session=-"
has "dir=$wts/picked" unpushed=0
has "dir=$wts/picked" close=yes
has "dir=$wts/fac" tasks=T-0006:done
has "dir=$wts/fac" close=yes
[[ -z $(row "dir=$wts/none") ]] || fail "unrelated worktree listed"
has "dir=$wts/held" hold=yes
lacks "dir=$wts/held" close
has "dir=$wts/lifted" close=yes
# The user's own session in the main checkout, found by id.
has "(aa05)" tasks=T-0005:done
lacks "(aa05)" close
has "(aa07)" tasks=T-0007:done,T-0008:todo
lacks "(aa07)" close
has "(aa09)" close=yes
lacks "(aa19)" close
[[ -z $(row "(aa29)")$(row "(aa99)") ]] || fail "self or another repo's session listed"

[[ -z $(row "dir=$wts/busy branch") ]] || fail "worktree with a session in a subfolder listed as unused"

out=$(cd "$wts/done" && bash "$script" t-0001)
[[ $(wc -l <<<"$out") -eq 2 ]] || fail "one task: $out"

if ((fails > 0)); then
  echo "$fails failed"
  exit 1
fi
echo ok
