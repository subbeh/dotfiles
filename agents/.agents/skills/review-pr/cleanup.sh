#!/usr/bin/env bash
# Usage: cleanup.sh <PR number>
# Removes what a review of that PR left behind; run from any checkout of the repo.
# Stops the programs started from the PR's sandboxes and their tmux servers, then
# removes both sandboxes, the worktrees in them and the am/review-pr-<N> branch.
# Prints one "removed" or "kept" line for each. Kept: a sandbox holding a worktree
# with uncommitted changes (other than files taken from the PR) or commits no
# branch or remote has, and a branch that is still checked out or has commits
# neither the fetched PR head nor another remote ref has.
set -euo pipefail
shopt -s inherit_errexit

n=${1:-}
[[ $n =~ ^[0-9]+$ ]] || { echo "usage: cleanup.sh <PR number>" >&2; exit 2; }
main=$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")
cd "$main"
name=review-${main##*/}-$n
branch=am/review-pr-$n
worktrees=$(git worktree list --porcelain | sed -n 's/^worktree //p')
pr_heads=$(git for-each-ref --format='%(objectname)' "refs/remotes/*/pr/$n")

# The changed files in worktree $1 whose content is in neither its commit nor the PR.
changed() {
  git -C "$1" status --porcelain -z --no-renames -uall | while IFS= read -r -d '' file; do
    file=${file:3}
    [[ -e $1/$file || -L $1/$file ]] || continue
    blob=$(git -C "$1" hash-object -- "$file" 2>/dev/null) || blob=unreadable
    for commit in HEAD $pr_heads; do
      [[ $(git -C "$1" rev-parse --verify --quiet "$commit:$file") != "$blob" ]] || continue 2
    done
    echo "$file"
  done
}

running() { ps -u "$(id -u)" -o pid=,args= | awk -v dir="$1/" 'index($2, dir) == 1 { print $1 }'; }

for dir in "/tmp/$name" "/tmp/$name-base"; do
  pids=$(running "$dir")
  # shellcheck disable=SC2086 # one pid per word
  [[ -z $pids ]] || kill $pids 2>/dev/null || true
  [[ -d $dir ]] || continue
  while IFS= read -r socket; do
    tmux -S "$socket" kill-server </dev/null 2>/dev/null || true
  done < <(find "$dir" -type s -path '*/tmux-*/*')
  for _ in {1..30}; do
    [[ -n $(running "$dir") ]] || break
    sleep 0.1
  done

  kept=
  while IFS= read -r wt; do
    # git prints resolved paths, and /tmp is a link on macOS.
    [[ $wt == "$(cd "$dir" && pwd -P)"/* ]] || continue
    if [[ -d $wt ]]; then
      files=$(changed "$wt")
      ahead=$(git -C "$wt" rev-list --count HEAD --not --branches --remotes)
      if [[ -n $files ]] || ((ahead)); then
        kept=yes
        echo "kept $wt:$( ((ahead)) && echo " $ahead unsaved commits")${files:+ uncommitted ${files//$'\n'/, }}"
        continue
      fi
    fi
    git worktree remove --force "$wt"
  done <<<"$worktrees"
  [[ -z $kept ]] || continue
  # Go's module cache is read-only.
  chmod -R u+w "$dir"
  rm -rf "$dir"
  echo "removed $dir"
done

if git show-ref --verify --quiet "refs/heads/$branch"; then
  checkout=$(git for-each-ref --format='%(worktreepath)' "refs/heads/$branch")
  ahead=$(git rev-list --count "refs/heads/$branch" --not --remotes)
  if [[ -n $checkout ]]; then
    echo "kept $branch: checked out in $checkout, delete its session and run this again"
  elif ((ahead)); then
    echo "kept $branch: $ahead commits not in the fetched PR head"
  else
    git branch --quiet -D "$branch"
    echo "removed $branch"
  fi
fi
