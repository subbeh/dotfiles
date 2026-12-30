#!/usr/bin/env bash
# Usage: tasks-sessions.sh [<ref>]
# Prints one key=value line per agent-manager session and per session-less
# worktree of this repo that worked a task (or that task); run from the repo.
# A row's tasks are those its session name or branch starts with, those with a
# claim line naming its session id or worktree, and those of the factory run on
# its branch. Fields: session (name(id), or - for a worktree alone), status,
# running, archived, dir, branch, tasks (<ref>:<status>,...), dirty (uncommitted
# files) and unpushed (commits on no remote, and not on its default branch as an
# identical patch), both - outside a worktree, and close=yes when every task is done or canceled, nothing would be lost and the
# session isn't busy. A task whose latest Hold note is "Hold: <condition>", not
# "Hold lifted: <why>", turns that into hold=yes. The calling session and an
# own-named session in the main checkout never get close=yes.
set -euo pipefail
shopt -s inherit_errexit

[[ $# -le 1 ]] || {
  echo "usage: tasks-sessions.sh [<ref>]" >&2
  exit 2
}
# shellcheck source=tasks-lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/tasks-lib.sh"

only=${1:-}
[[ -z $only ]] || only=$(av show "$only" --json | jq -r .ref)
repo=$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")
worktrees=$(git worktree list --porcelain | jq -Rn '
  reduce inputs as $l ([];
    if $l | startswith("worktree ") then . + [{dir: $l[9:], branch: "-"}]
    elif $l | startswith("branch refs/heads/") then .[-1].branch = $l[18:]
    else . end)')
sessions=[]
if command -v agent-manager >/dev/null; then
  # v0.51.0 has no --archived and lists archived sessions without it.
  sessions=$(agent-manager sessions --archived --json 2>/dev/null) || sessions=$(agent-manager sessions --json)
fi

# tasks_of <id> <name> <dir> <branch>: a line "<ref> <status>" per task.
tasks_of() {
  local id=$1 name=$2 dir=$3 branch=$4 s q ref ctx
  {
    for s in "$name" "${branch#*/}"; do
      [[ ! $s =~ ^([a-z][a-z0-9]*-[a-z0-9]{4})(-|$) ]] ||
        av show "${BASH_REMATCH[1]}" --json 2>/dev/null | jq -r --arg s "$s" '
          (.ref | ascii_downcase) as $r | select($s == $r or ($s | startswith($r + "-"))) | "\(.ref) \(.status)"' || true
    done
    for q in "$id" "$dir" "branch $branch"; do
      [[ $q != - && $q != "branch -" && $q != "$repo" ]] || continue
      for ref in $(av search -A --json "$q" | jq -r '.[].ref'); do
        ctx=$(av context "$ref" --json --full)
        jq -r --arg ref "$ref" --arg id "$id" --arg dir "$dir" --arg repo "$repo" --arg branch "$branch" "$tasks_jq"'
          select(any(claims[]; .id == $id or (.dir == $dir and $dir != $repo))
            or any(.notes[].body; startswith("factory: ") and (split("\n")[0] | endswith(" branch " + $branch))))
          | "\($ref) \(.task.status // .status)"' <<<"$ctx"
      done
    done
  } | sort -u
}

# held <tasks>: succeeds when one of the tasks has an unlifted Hold note.
held() {
  local ref ctx
  while read -r ref _; do
    ctx=$(av context "$ref" --json --full)
    ! jq -e "$tasks_jq"'latest("Hold") // "" | startswith(": ")' <<<"$ctx" >/dev/null || return 0
  done <<<"$1"
  return 1
}

# row <id> <name> <status> <running> <archived> <dir> <branch>: prints its line.
row() {
  local id=$1 name=$2 status=$3 running=$4 archived=$5 dir=$6 branch=$7
  local tasks dirty unpushed landed close first session
  tasks=$(tasks_of "$id" "$name" "$dir" "$branch")
  [[ -n $tasks ]] || return 0
  [[ -z $only ]] || grep -q "^$only " <<<"$tasks" || return 0
  dirty=- unpushed=-
  if [[ $dir != "$repo" && -d $dir ]]; then
    dirty=$(git -C "$dir" status --porcelain | wc -l | tr -d ' ')
    landed=$(git -C "$dir" cherry origin/HEAD HEAD 2>/dev/null | sed -n 's/^- //p') || true
    unpushed=$(git -C "$dir" rev-list HEAD --not --remotes | grep -cvxF "$landed") || true
  fi
  close=
  first=${tasks%% *}
  if ! grep -qvE ' (done|canceled)$' <<<"$tasks" && [[ $dirty == [0-] && $unpushed == [0-] ]] &&
    [[ $running == false || ! $status =~ ^(starting|working|waiting)$ ]] &&
    [[ $dir != "$repo" || $name == "${first,,}"* ]]; then
    close=" close=yes"
    ! held "$tasks" || close=" hold=yes"
  fi
  [[ $id == - ]] && session=- || session="$name($id)"
  echo "session=$session status=$status running=$running archived=$archived dir=$dir branch=$branch tasks=$(tr ' \n' ':,' <<<"$tasks" | sed 's/,$//') dirty=$dirty unpushed=$unpushed$close"
}

jq -rn --argjson s "$sessions" --argjson w "$worktrees" --arg repo "$repo" '
  ($w | map({key: .dir, value: .branch}) | from_entries) as $branch
  | ($s[] | select(.self | not) | select(.dir = .directory | .dir == $repo or $branch[.dir] or (.dir | startswith($repo + "-worktrees/")))
      | [.id, .name, .status, .running, .archived, .directory, (if .directory == $repo then "-" else $branch[.directory] // "-" end)]),
    ($w[] | select(.dir as $d | $d != $repo and all($s[]; .directory + "/" | startswith($d + "/") | not)) | ["-", "-", "-", false, false, .dir, .branch])
  | @tsv' | {
  pids=()
  while IFS=$'\t' read -r -a fields; do
    row "${fields[@]}" &
    pids+=($!)
  done
  rc=0
  for pid in "${pids[@]}"; do wait "$pid" || rc=1; done
  exit "$rc"
} | sort
