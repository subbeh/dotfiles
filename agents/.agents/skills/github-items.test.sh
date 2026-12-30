#!/usr/bin/env bash
# Tests github-items.sh against stub gh, aven, agent-manager and date on PATH.
# Run: bash github-items.test.sh
set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/github-items.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
export DATA="$tmp"

# gh prints the data beside a NOT_FOUND error and still exits 1.
cat >"$tmp/bin/gh" <<'EOS'
#!/usr/bin/env bash
case "$*" in
  "repo view"*) printf 'o/r\ttrue\n' ;;
  "issue list"* | "pr list"*) [[ -z $EMPTY ]] || { echo '[]'; exit; } ;;&
  "issue list --assignee @me "*) echo '[{"number": 1}, {"number": 2}]' ;;
  "issue list --author @me --search no:assignee "*) echo '[{"number": 2}, {"number": 3}]' ;;
  "pr list --author @me "*) echo '[{"number": 20}]' ;;
  "api --paginate repos/{owner}/{repo}/notifications?participating=true&all=true") echo '[]' ;;
  "api --paginate repos/{owner}/{repo}/notifications?participating=true&all=true&since=2026-11-01T10:00:00Z")
    cat "$DATA/threads1.json" "$DATA/threads2.json" ;;
  "api graphql"*) grep -o 'i[0-9]*: issueOrPullRequest(number: [0-9]*)' <<<"$*" >"$DATA/asked"; cat "$DATA/items.json"; exit 1 ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
EOS
cat >"$tmp/bin/aven" <<'EOS'
#!/usr/bin/env bash
case "$*" in
  "list -A --has-metadata "*" --json" | "list -A --has-metadata "*" --upcoming --json")
    [[ -z $EMPTY ]] || { echo "Error: error unknown-metadata-field" >&2; exit 1; }
    jq --arg k "$4" --arg flags "$*" '[.[] | select(.metadata[$k] and (.deferred // false) == ($flags | contains("--upcoming"))) | {ref, status, title: "task \(.ref)", updated_at}]' "$DATA/tasks.json" ;;
  "context "*" --json --full") jq --arg r "$2" '.[] | select(.ref == $r) | {metadata, notes}' "$DATA/tasks.json" ;;
  *) echo "unexpected aven $*" >&2; exit 1 ;;
esac
EOS
cat >"$tmp/bin/agent-manager" <<'EOS'
#!/usr/bin/env bash
echo '[{"name": "sync", "group": "g", "running": true, "archived": false, "self": true},
  {"name": "tasks", "group": "g", "running": true, "archived": false, "self": false}]'
EOS
printf '#!/bin/sh\necho 2026-11-02T00:00:00Z\n' >"$tmp/bin/date"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"

# shellcheck disable=SC2016 # jq source
defs='
def at($h): "2026-11-01T\($h):00:00Z";
def by($a): {author: {login: $a}};
def said($a; $h): by($a) + {createdAt: at($h)};
def reviewed($a; $h): by($a) + {submittedAt: (if $h then at($h) else null end)};
def conn: {totalCount: length, nodes: .};
def issue($n; change): {key: "i\($n)", value: ({__typename: "Issue", title: "title of \($n)", state: "OPEN", stateReason: null,
  assignees: {nodes: []}, comments: ([] | conn), closedByPullRequestsReferences: {nodes: []}} + by("ann") | change)};
def pr($n; change): {key: "i\($n)", value: ({__typename: "PullRequest", title: "title of \($n)", prState: "OPEN", headRefName: "fix-\($n)",
  comments: ([] | conn), reviews: ([] | conn)} + by("me") | change)};
def closer($n; $s; $a): by($a) + {url: "https://github.com/o/r/pull/\($n)", state: $s};
def thread($type; $n; $reason): {reason: $reason, subject: {type: $type, url: "https://api.github.com/repos/o/r/issues/\($n)"}};
def task($ref; $status; $h; $meta; $owner): {ref: $ref, status: $status, updated_at: at($h), metadata: ({synced: at($h)} + $meta),
  notes: [$owner | values | {body: "Orchestrated by \(.) in g"}]};
'
jq -n "$defs"'[
  task("T-2"; "todo"; "10"; {issue: "o/r#2"}; "sync"),
  # Closed tasks: the newer one stands for the item, and neither moves since back.
  task("T-3"; "done"; "09"; {issue: "o/r#3"}; null), task("T-30"; "canceled"; "08"; {issue: "o/r#3"}; null),
  task("T-4"; "todo"; "11"; {issue: "o/r#4"}; null),
  # One task for an issue and its PR.
  task("T-5"; "active"; "11"; {issue: "o/r#5", pr: "o/r#21"}; "tasks"),
  task("T-6"; "todo"; "11"; {issue: "o/r#6"}; "gone"),
  task("T-7"; "todo"; "11"; {issue: "o/r#7", via: "notification"}; null) + {deferred: true},
  task("T-8"; "todo"; "11"; {issue: "o/r#8"}; null),
  task("T-22"; "todo"; "11"; {pr: "o/r#22"}; null),
  task("T-99"; "todo"; "07"; {issue: "o/r2#99"}; null)
]' >"$tmp/tasks.json"
jq -n "$defs"'[thread("Issue"; 9; "mention"), thread("Issue"; 10; "comment"), thread("Issue"; 11; "comment")]' >"$tmp/threads1.json"
jq -n "$defs"'[thread("Issue"; 12; "team_mention"), thread("PullRequest"; 13; "review_requested"),
  thread("Release"; 14; "mention"), thread("PullRequest"; 15; "comment")]' >"$tmp/threads2.json"
jq -n "$defs"'{errors: [{type: "NOT_FOUND"}], data: {viewer: {login: "me"}, repository: ([
  issue(1; .assignees.nodes = [{login: "me"}] | .comments = ([said("ann"; "01"), said("bob"; "02")] | conn)
    | .closedByPullRequestsReferences.nodes = [closer(50; "OPEN"; "ann"), closer(51; "OPEN"; "me"), closer(52; "MERGED"; "bob"), closer(53; "OPEN"; "bob")]),
  issue(2; .assignees.nodes = [{login: "me"}] | .comments = ([said("ann"; "09"), said("ann"; "10"), said("ann"; "11")] | conn)),
  issue(3; .author.login = "me" | .comments = ([said("ann"; "12")] | conn)),
  issue(4; .author.login = "me" | .assignees.nodes = [{login: "bob"}]),
  issue(5; .state = "CLOSED" | .stateReason = "COMPLETED"),
  issue(6; .state = "CLOSED" | .stateReason = "NOT_PLANNED"),
  issue(7; .),
  {key: "i8", value: null},
  issue(9; .),
  issue(10; .comments = ([said("me"; "01")] | conn)),
  issue(11; .comments = ([said("ann"; "01")] | conn)),
  issue(12; .state = "CLOSED"),
  pr(15; .author.login = "ann" | .reviews = ([reviewed("me"; "01")] | conn)),
  pr(20; .),
  pr(21; .prState = "MERGED" | .comments = ([said("ann"; "12")] | conn) | .reviews = ([reviewed("ann"; "13"), reviewed("me"; null)] | conn)),
  pr(22; .prState = "CLOSED")
] | from_entries)}}' >"$tmp/items.json"

fail() { echo "FAIL: $1"; exit 1; }
check() {
  diff <(echo "$1") <(echo "$2") || fail "< wanted, > got"
}

cd "$tmp"
export EMPTY=
check 'repo=o/r items=14 since=2026-11-01T10:00:00Z now=2026-11-02T00:00:00Z
issue=1 task=- status=- synced=- new=2 prs_by_others=https://github.com/o/r/pull/50(ann),https://github.com/o/r/pull/53(bob) title="title of 1"
issue=2 task=T-2 status=todo synced=2026-11-01T10:00:00Z new=1 title="title of 2"
issue=3 task=T-3 status=done synced=2026-11-01T09:00:00Z new=1 drift=task_closed title="title of 3"
issue=4 task=T-4 status=todo synced=2026-11-01T11:00:00Z new=0 drift=not_mine title="title of 4"
issue=5 task=T-5 status=active synced=2026-11-01T11:00:00Z new=0 drift=completed owned_elsewhere=yes title="title of 5"
issue=6 task=T-6 status=todo synced=2026-11-01T11:00:00Z new=0 drift=not_planned title="title of 6"
issue=7 task=T-7 status=todo synced=2026-11-01T11:00:00Z new=0 title="title of 7"
issue=8 task=T-8 status=todo synced=2026-11-01T11:00:00Z new=0 drift=gone title="task T-8"
issue=9 task=- status=- synced=- new=0 via=notification title="title of 9"
issue=10 task=- status=- synced=- new=1 via=notification title="title of 10"
pr=15 task=- status=- synced=- new=1 via=notification title="title of 15"
pr=20 task=- status=- synced=- new=0 branch=fix-20 title="title of 20"
pr=21 task=T-5 status=active synced=2026-11-01T11:00:00Z new=2 drift=merged owned_elsewhere=yes title="title of 21"
pr=22 task=T-22 status=todo synced=2026-11-01T11:00:00Z new=0 drift=closed_unmerged title="title of 22"' "$(bash "$script")"
check "$(for n in {1..12} 15 20 21 22; do echo "i$n: issueOrPullRequest(number: $n)"; done)" "$(cat asked)"

# Any other GraphQL error must not turn missing items into gone ones.
jq '.errors[0].type = "FORBIDDEN"' items.json >next && mv next items.json
! bash "$script" >/dev/null 2>&1 || fail "a GraphQL error went unnoticed"

check 'repo=o/r items=0 since=- now=2026-11-02T00:00:00Z' "$(EMPTY=1 bash "$script")"
echo ok
