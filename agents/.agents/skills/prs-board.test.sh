#!/usr/bin/env bash
# Tests prs-board.sh against stub gh and sleep on PATH.
# Run: bash prs-board.test.sh
set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/prs-board.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
export DATA="$tmp"

# The board query comes as two pages; follow-ups ask for mergeable or one connection.
cat >"$tmp/bin/gh" <<'EOS'
#!/usr/bin/env bash
case "$*" in
  *"nodes(ids:"*) cat "$DATA/mergeable.json" ;;
  *"page: reviewThreads"*) cat "$DATA/threads.json" ;;
  *"page: files"*) cat "$DATA/files.json" ;;
  *"page: contexts"*) cat "$DATA/checks.json" ;;
  "pr list"*) echo '[{"number": 1}, {"number": 90}, {"number": 91}]' ;;
  *"search("*) cat "$DATA/page1.json" "$DATA/page2.json" ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
EOS
printf '#!/bin/sh\n' >"$tmp/bin/sleep"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"

# shellcheck disable=SC2016 # jq source
defs='
def at($h): "2026-11-01T\($h):00:00Z";
def by($a): {author: {login: $a}};
def run($name; $conclusion): {name: $name, status: "COMPLETED", conclusion: $conclusion,
  checkSuite: {createdAt: at("10"), app: {slug: "github-actions"}, workflowRun: {event: "pull_request", workflow: {name: "CI"}}}};
def rabbit: {context: "CodeRabbit", state: "SUCCESS", creator: {login: "coderabbitai"}};
def opinion($a; $s; $h): by($a) + {state: $s, submittedAt: at($h)};
def review($a; $s; $h; $body; $oid): opinion($a; $s; $h) + {body: $body, commit: {oid: $oid}};
def comment($a; $h; $body): by($a) + {createdAt: at($h), body: $body};
def thread($resolved; $a; $h): (by($a) + {createdAt: at($h)}) as $c
  | {isResolved: $resolved, opener: {nodes: [$c]}, recent: {nodes: [$c]}};
def conn: {pageInfo: {hasNextPage: false, endCursor: null}, nodes: .};
# A ready PR: pushed at 10:00, CI green, approved by CodeRabbit.
def pr($n; change): {number: $n, id: "PR\($n)", title: "title of \($n)", body: "Closes #90", isDraft: false, mergeable: "MERGEABLE",
    headRefOid: "head", author: {login: "ann"},
    commits: {nodes: [{commit: {id: "C\($n)", committedDate: at("10"), checkSuites: {nodes: [{conclusion: "SUCCESS"}, {conclusion: null}]},
      statusCheckRollup: {checks: ([rabbit, run("test"; "SUCCESS")] | conn)}}}]},
    threads: ([thread(true; "coderabbitai"; "11")] | conn), files: ([{path: "src/a.go"}] | conn),
    opinions: {nodes: [opinion("coderabbitai"; "APPROVED"; "11")]}, reviews: {nodes: []},
    comments: {nodes: [comment("coderabbitai"; "11"; "<!-- This is an auto-generated comment: summarize by coderabbit.ai -->")]}}
  | change;
def checks: .commits.nodes[0].commit.statusCheckRollup.checks;
def held: .commits.nodes[0].commit.checkSuites.nodes += [{conclusion: "ACTION_REQUIRED", app: {slug: "github-actions"}}];
def board($more): {data: {viewer: {login: "me"},
  repository: {nameWithOwner: "o/r", owner: {member: {nodes: [{combinedSlug: "o/reviewers"}]}, admin: {nodes: []}},
    github: {text: "# comment\n* @boss @o/reviewers\n/.github/ @boss # inline\n/.github/workflows/ @boss @O/Reviewers\n*.lock @boss\n/docs/* @boss\n"},
    root: null, docs: null},
  search: {pageInfo: {hasNextPage: $more, endCursor: "x"}, nodes: .}}};
'
jq -n "$defs"'[
  pr(1; .),
  pr(2; .reviews.nodes = [review("me"; "APPROVED"; "12"; "looks good"; "head")] | .opinions.nodes += [opinion("me"; "APPROVED"; "12")]),
  pr(3; .isDraft = true),
  pr(4; checks.nodes += [run("e2e"; null) | .status = "QUEUED"]),
  pr(5; checks.nodes += [run("e2e"; "FAILURE")]),
  pr(6; checks.nodes = [rabbit]),
  pr(7; held),
  pr(8; .mergeable = "CONFLICTING"),
  pr(9; .mergeable = "UNKNOWN"),
  pr(10; .mergeable = "UNKNOWN"),
  pr(11; .threads.nodes += [thread(false; "coderabbitai"; "09")]),
  pr(12; .opinions.nodes += [opinion("bob"; "CHANGES_REQUESTED"; "09")]),
  pr(13; .comments.nodes += [comment("bob"; "12"; "why?")]),
  pr(14; .reviews.nodes = [review("coderabbitai"; "COMMENTED"; "12"; "finding"; "head")]),
  pr(15; .files.nodes += [{path: ".github/dependabot.yml"}]),
  # Held runs: 7 has no other reason, 16 also conflicts.
  pr(16; held | checks.nodes = [rabbit] | .mergeable = "CONFLICTING")
] | board(true)' >"$tmp/page1.json"
jq -n "$defs"'[
  # Answered or settled feedback leaves these ready.
  pr(20; .comments.nodes += [comment("bob"; "12"; "why?"), comment("ann"; "13"; "because")]),
  pr(21; .reviews.nodes = [review("coderabbitai"; "COMMENTED"; "10"; "finding"; "head") | .submittedAt = "2026-11-01T10:30:00Z"]),
  # Your own feedback: 22 was pushed to since, 23 was not.
  pr(22; .threads.nodes += [thread(false; "me"; "09")] | .opinions.nodes += [opinion("me"; "CHANGES_REQUESTED"; "09")]
    | .reviews.nodes = [review("me"; "CHANGES_REQUESTED"; "09"; "fix this"; "old")]),
  pr(23; .threads.nodes += [thread(false; "me"; "12")]),
  # A newer run replaces the failed one.
  pr(24; checks.nodes += [run("test"; "FAILURE") | .checkSuite.createdAt = at("09")]),
  # CODEOWNERS: a later rule gives workflows back, dir/* is one level deep, *.lock matches anywhere.
  pr(25; .files.nodes = [{path: ".github/workflows/ci.yml"}, {path: "docs/a/b.md"}]),
  pr(26; .files.nodes = [{path: "x/y.lock"}]),
  pr(27; .files.nodes = [{path: "docs/a.md"}]),
  # Prerequisites: 90 and 91 are open, 80 has merged.
  pr(40; .body = "Fixes a crash.\n\nPlease merge #90 and #91 first. See #1."),
  pr(41; .body = "Stacked on [#90](https://github.com/o/r/pull/90)."),
  pr(42; .body = "Depends on #80"),
  pr(43; .body = "Follow-up to #90, does not depend on #91.\n<!-- depends on #1 -->"),
  # Only the later pages hold the reason.
  pr(30; .threads.pageInfo.hasNextPage = true),
  pr(31; .files.pageInfo.hasNextPage = true),
  pr(32; checks.pageInfo.hasNextPage = true)
] | board(false)' >"$tmp/page2.json"
jq -n '{data: {nodes: [{id: "PR9", mergeable: "CONFLICTING"}, {id: "PR10", mergeable: "UNKNOWN"}]}}' >"$tmp/mergeable.json"
pages() { jq -n "$defs"'([$first], [$last]) | {data: {node: '"$2"'}}' --argjson first "$3" --argjson last "$4" >"$tmp/$1.json"; }
t() { jq -nc "$defs$1"; }
pages threads '{page: conn}' "$(t 'thread(true; "bob"; "09")')" "$(t 'thread(false; "bob"; "09")')"
pages files '{page: conn}' '{"path":"a"}' '{"path":".github/CODEOWNERS"}'
pages checks '{statusCheckRollup: {page: conn}}' "$(t 'run("a"; "SUCCESS")')" "$(t 'run("b"; "FAILURE")')"

out=$(bash "$script")
want='repo=o/r open=31 ready=10 draft=1(#3) waiting=2(#40->#90+#91,#41->#90) ci_pending=1(#4) ci_failed=2(#5,#32) ci_missing=1(#6) ci_approval=2(#7,#16) conflict=3(#8,#9,#16) feedback=6(#11,#12,#13,#14,#23,#30) maintainer=4(#15,#26,#27,#31)
pr=1 author=ann title="title of 1"
pr=10 author=ann mergeable=unknown title="title of 10"
pr=20 author=ann title="title of 20"
pr=21 author=ann title="title of 21"
pr=22 author=ann title="title of 22"
pr=24 author=ann title="title of 24"
pr=25 author=ann title="title of 25"
pr=42 author=ann title="title of 42"
pr=43 author=ann title="title of 43"
pr=2 author=ann reviewed=yes title="title of 2"
pr=7 author=ann ci=approval title="title of 7"'
diff <(echo "$want") <(echo "$out") || {
  echo "FAIL: < wanted, > got"
  exit 1
}
echo ok
