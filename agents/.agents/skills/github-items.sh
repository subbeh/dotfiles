#!/usr/bin/env bash
# Usage: github-items.sh
# Prints the GitHub items /tasks-sync works through; run from the repo, reads
# only: a header line, then one key=value line per item and task, by number.
# Items are your open issues (assigned to you, or yours and unassigned), your
# open PRs, open ones where a notification thread says you were mentioned or
# commented, and whatever an open task mirrors, open or not. Header: repo,
# items, since (notifications looked at from then on; - for all) and now (when
# the script started, the next synced time). Row fields: issue or pr, task and
# its status (- when none mirrors it; closed tasks show only when no open one
# does), synced, new (comments and reviews after synced, all without one),
# via=notification (only a notification found it) and branch (your PR's head),
# both only when no task mirrors it, prs_by_others (open PRs that would close
# the issue, as <url>(<author>)), drift, owned_elsewhere=yes (the task's owner
# is another running session) only when they apply, and title.
# drift: completed, not_planned or duplicate (issue closed), merged or
# closed_unmerged (PR), not_mine (issue now someone else's), gone (deleted or
# moved), task_closed (the item is still open).
set -euo pipefail
shopt -s inherit_errexit

# shellcheck source=tasks-lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/tasks-lib.sh"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)

IFS=$'\t' read -r repo has_issues < <(gh repo view --json nameWithOwner,hasIssuesEnabled --jq '[.nameWithOwner, .hasIssuesEnabled] | @tsv')

# aven rejects a metadata key no task has used yet, and lists deferred tasks only with --upcoming.
mirrored() {
  av list -A --has-metadata "$1" --json 2>"$tmp/err" && av list -A --has-metadata "$1" --upcoming --json && return
  grep -q unknown-metadata-field "$tmp/err" && echo '[]' && return
  cat "$tmp/err" >&2
  return 1
}
{ mirrored issue && mirrored pr; } | jq -s 'add | unique_by(.ref)' >"$tmp/rows"
for ref in $(jq -r '.[].ref' "$tmp/rows"); do
  av context "$ref" --json --full
done | jq -s --arg repo "$repo" --slurpfile rows "$tmp/rows" "$tasks_jq"'
  [[$rows[0], .] | transpose[] | .[0] + (.[1] | {metadata, owner: owner})
    | .open = (.status | IN("done", "canceled") | not)
    | .numbers = [.metadata | .issue, .pr | values | select(startswith($repo + "#")) | ltrimstr($repo + "#") | tonumber]
    | select(.numbers != [])]' >"$tmp/tasks"

{
  if [[ $has_issues == true ]]; then
    gh issue list --assignee @me --limit 1000 --json number
    gh issue list --author @me --search no:assignee --limit 1000 --json number
  fi
  gh pr list --author @me --limit 1000 --json number
} | jq -s 'add | map(.number) | unique' >"$tmp/listed"

since=$(jq -r '[.[] | select(.open) | .metadata.synced | values] | min // ""' "$tmp/tasks")
# all=true: the endpoint leaves out threads you already read.
gh api --paginate "repos/{owner}/{repo}/notifications?participating=true&all=true${since:+&since=$since}" |
  jq -s 'add // [] | map(select((.reason | IN("mention", "team_mention", "comment"))
      and (.subject.type | IN("Issue", "PullRequest")))
    | {number: (.subject.url | split("/") | last | tonumber), reason})' >"$tmp/notified"

fields=$(jq -r --slurpfile tasks "$tmp/tasks" --slurpfile notified "$tmp/notified" '
  . + ($tasks[0] | map(select(.open) | .numbers[])) + ($notified[0] | map(.number)) | unique[]
  | "i\(.): issueOrPullRequest(number: \(.)) { ...item }"' "$tmp/listed")
if [[ -z $fields ]]; then
  echo "repo=$repo items=0 since=${since:--} now=$now"
  exit
fi

# shortcut: only the last 100 comments and reviews count, page them if a task ever falls further behind
# shellcheck disable=SC2016 # GraphQL variables
query='query($owner: String!, $repo: String!) { viewer { login } repository(owner: $owner, name: $repo) { '$fields' } }
fragment item on IssueOrPullRequest { __typename
  ... on Issue { title state stateReason author { login } assignees(first: 20) { nodes { login } }
    comments(last: 100) { totalCount nodes { createdAt author { login } } }
    closedByPullRequestsReferences(first: 100) { nodes { url state author { login } } } }
  ... on PullRequest { title prState: state headRefName author { login }
    comments(last: 100) { totalCount nodes { createdAt author { login } } }
    reviews(last: 100) { totalCount nodes { submittedAt author { login } } } } }'
# A deleted item is an error beside the data of the others.
gh api graphql -F owner='{owner}' -F repo='{repo}' -f query="$query" >"$tmp/items" 2>"$tmp/err" ||
  jq -e '.data.repository and all(.errors[]; .type == "NOT_FOUND")' "$tmp/items" >/dev/null || {
  cat "$tmp/err" >&2
  exit 1
}

sessions=[]
if command -v agent-manager >/dev/null; then sessions=$(agent-manager sessions --json); fi

jq -rn --arg repo "$repo" --arg since "$since" --arg now "$now" --argjson sessions "$sessions" \
  --slurpfile items "$tmp/items" --slurpfile tasks "$tmp/tasks" \
  --slurpfile listed "$tmp/listed" --slurpfile notified "$tmp/notified" "$tasks_jq"'
def who: .author.login // "ghost";
$items[0].data.viewer.login as $me
| ($sessions | map(select(.self)) | first) as $self
| [ $items[0].data.repository | to_entries[] | select(.key | test("^i[0-9]"))
  | (.key[1:] | tonumber) as $n
  | .value as $i
  | ($i.state // $i.prState) as $state
  | ($i.__typename == "Issue") as $is_issue
  | [$i.comments, $i.reviews | values] as $threads
  | any($threads[]; .totalCount > 100 or any(.nodes[]; who == $me)) as $spoke
  | [$notified[0][] | select(.number == $n) | .reason] as $reasons
  | ($listed[0] | index($n) != null) as $is_listed
  | ($is_listed or ($state == "OPEN" and any($reasons[]; . != "comment" or $spoke))) as $found
  | [$tasks[0][] | select(.numbers | index($n))] as $mirrors
  | ($mirrors | map(select(.open))) as $open
  | (if $open != [] then $open[] elif $found then $mirrors | sort_by(.updated_at) | last else empty end) as $t
  | (if $i == null then "gone"
     elif $t == null then null
     elif $t.open | not then "task_closed"
     elif $state == "MERGED" then "merged"
     elif $state == "CLOSED" then if $is_issue then $i.stateReason // "completed" | ascii_downcase else "closed_unmerged" end
     elif $is_issue and $t.metadata.via != "notification"
       and ($i.assignees.nodes | map(.login) | if . == [] then ($i | who) != $me else index($me) == null end) then "not_mine"
     else null end) as $drift
  | [ (if $is_issue or ($i == null and $t.metadata.issue == "\($repo)#\($n)") then "issue" else "pr" end) + "=\($n)",
      "task=\($t.ref // "-")", "status=\($t.status // "-")", "synced=\($t.metadata.synced // "-")",
      "new=\([$threads[].nodes[] | .createdAt // .submittedAt | values | select(. > ($t.metadata.synced // ""))] | length)",
      (select($t == null and ($is_listed | not)) | "via=notification"),
      (select($t == null and $is_listed) | $i.headRefName | values | "branch=\(.)"),
      ([$i.closedByPullRequestsReferences.nodes[]? | select(.state == "OPEN" and who != $me) | "\(.url)(\(who))"]
        | select(. != []) | "prs_by_others=\(join(","))"),
      ($drift | values | "drift=\(.)"),
      (select($t.owner and ($self and $t.owner == ($self | {name, group}) | not) and ($sessions | live($t.owner) != []))
        | "owned_elsewhere=yes"),
      "title=\($i.title // $t.title | @json)"
    ] | join(" ")
] as $rows
| "repo=\($repo) items=\($rows | length) since=\($since | if . == "" then "-" else . end) now=\($now)", $rows[]'
