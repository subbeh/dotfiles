#!/usr/bin/env bash
# Tests cleanup.sh on a scratch repo, with its sandboxes in /tmp.
# Run: bash cleanup.test.sh
set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/cleanup.sh"
tmp=$(cd "$(mktemp -d)" && pwd -P) # git prints resolved paths, and /var is a link on macOS
repo=$tmp/${tmp##*/} # a unique name keeps the sandboxes apart from real ones
sandbox=/tmp/review-${tmp##*/}
bystander=
trap 'kill $bystander 2>/dev/null || true; chmod -R u+w "$tmp" "$sandbox"-*; rm -rf "$tmp" "$sandbox"-*' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
fail() { echo "FAIL: $*"; exit 1; }
commit() { git -C "$1" add -A && git -C "$1" commit -qm "$2"; }

# A repo whose origin has main and PR heads 7 and 8, each changing a.go and its test.
git init -q -b main "$repo"
echo base >"$repo/a.go" && commit "$repo" base
git clone -q --bare "$repo" "$tmp/origin"
git -C "$repo" remote add origin "$tmp/origin"
git -C "$repo" fetch -q
for n in 7 8; do
  git -C "$repo" switch -q --detach origin/main
  echo "pr $n" | tee "$repo/a.go" >"$repo/a_test.go" && commit "$repo" "pr $n"
  git -C "$repo" update-ref "refs/remotes/origin/pr/$n" HEAD
  git -C "$repo" branch "am/review-pr-$n"
done
git -C "$repo" switch -q main

# What steps 3-6 of the skill leave behind: a sandbox and the base with the PR's test on top.
review() {
  mkdir -p "$sandbox-$1/home/go/pkg/mod/m"
  touch "$sandbox-$1/home/go/pkg/mod/m/m.go" && chmod -R a-w "$sandbox-$1/home/go/pkg/mod"
  git -C "$repo" worktree add -q --detach "$sandbox-$1-base/src" origin/main
  git -C "$sandbox-$1-base/src" checkout -q "origin/pr/$1" -- a_test.go
}
review 7
review 8

# 7 is clean, and its app still runs; another PR's app must survive.
# macOS kills a copied system binary until it is re-signed.
for n in 7 8; do
  cp "$(command -v sleep)" "$sandbox-$n/app"
  [[ $OSTYPE != darwin* ]] || codesign -fs - "$sandbox-$n/app" 2>/dev/null
done
"$sandbox-7/app" 300 & app=$!
"$sandbox-8/app" 300 & bystander=$!
sleep 0.2
out=$(cd "$repo" && bash "$script" 7)
[[ $out == "removed $sandbox-7
removed $sandbox-7-base
removed am/review-pr-7" ]] || fail "clean review: $out"
[[ ! -e $sandbox-7 && ! -e $sandbox-7-base ]] || fail "sandbox 7 left"
(($(git -C "$repo" worktree list | wc -l) == 2)) || fail "worktree 7 left"
! git -C "$repo" show-ref --quiet refs/heads/am/review-pr-7 || fail "branch 7 left"
! kill -0 "$app" 2>/dev/null || fail "app 7 still running"
kill -0 "$bystander" || fail "app 8 was stopped"

# 8 has an edit of its own in the base worktree and a commit on its branch, checked out at first.
src=$sandbox-8-base/src
echo mine >"$src/a.go"
git -C "$repo" worktree add -q "$tmp/wt" am/review-pr-8
echo more >"$tmp/wt/a.go" && commit "$tmp/wt" "my commit"
out=$(cd "$tmp/wt" && bash "$script" 8)
[[ $out == *"kept am/review-pr-8: checked out in $tmp/wt"* ]] || fail "checked-out branch: $out"
git -C "$repo" worktree remove "$tmp/wt"
out=$(cd "$repo" && bash "$script" 8)
[[ $out == "kept $(cd "$src" && pwd -P): uncommitted a.go
kept am/review-pr-8: 1 commits not in the fetched PR head" ]] || fail "unsaved work: $out"
[[ $(cat "$src/a.go") == mine ]] || fail "edit lost"
git -C "$repo" show-ref --quiet refs/heads/am/review-pr-8 || fail "commit lost"
echo ok
