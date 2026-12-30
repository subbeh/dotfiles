#!/usr/bin/env bash
# Usage: prs-board.sh
# Prints the open PRs of the current GitHub repo that are ready for your
# review; run from the repo: a header line, then one key=value line per PR,
# unreviewed first, then oldest. Looks at PRs by others that request your
# review or that you reviewed before. Row fields: pr, author, reviewed=yes (you
# reviewed the current head), mergeable=unknown (GitHub hadn't worked it out)
# and ci=approval (its only reason is ci_approval; these come after the ready
# ones) only when they apply, and title. Header: repo, open (PRs looked at), ready, and per
# reason the PRs left out, as <count>(<numbers>); one PR can have several
# reasons. waiting: the body says another PR must merge first and that one is
# still open, as <number>-><the ones it waits for>. ci_missing: nothing but
# CodeRabbit reported. ci_approval: a workflow run waits for someone with write
# access to approve it. feedback: an unresolved
# thread, a standing changes-requested review, or a comment the author hasn't
# answered; your own feedback counts only until the author pushes or replies.
# maintainer: a changed path whose CODEOWNERS entry names neither you nor a team
# of yours.
set -euo pipefail
shopt -s inherit_errexit

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# shellcheck disable=SC2016 # GraphQL variables
after=', after: $endCursor'
page='pageInfo { hasNextPage endCursor }'
threads="reviewThreads(first: 100AFTER) { $page nodes { isResolved
  opener: comments(first: 1) { nodes { createdAt author { login } } }
  recent: comments(last: 20) { nodes { createdAt author { login } } } } }"
files="files(first: 100AFTER) { $page nodes { path } }"
checks="contexts(first: 100AFTER) { $page nodes {
  ... on CheckRun { name status conclusion
    checkSuite { createdAt app { slug } workflowRun { event workflow { name } } } }
  ... on StatusContext { context state creator { login } } } }"

# shortcut: only the last 100 comments and reviews count, page them if a PR gets that many after its author's last activity
# shortcut: CODEOWNERS comes from the default branch, read each PR's base branch if other bases matter
# shellcheck disable=SC2016 # GraphQL variables
query='query($q: String!, $owner: String!, $repo: String!, $endCursor: String) {
  viewer { login }
  repository(owner: $owner, name: $repo) {
    nameWithOwner
    owner { ... on Organization {
      member: teams(first: 100, role: MEMBER) { nodes { combinedSlug } }
      admin: teams(first: 100, role: ADMIN) { nodes { combinedSlug } } } }
    github: object(expression: "HEAD:.github/CODEOWNERS") { ... on Blob { text } }
    root: object(expression: "HEAD:CODEOWNERS") { ... on Blob { text } }
    docs: object(expression: "HEAD:docs/CODEOWNERS") { ... on Blob { text } }
  }
  search(type: ISSUE_ADVANCED, query: $q, first: 25, after: $endCursor) {
    '"$page"'
    nodes { ... on PullRequest {
      id number title body isDraft mergeable headRefOid author { login }
      commits(last: 1) { nodes { commit { id committedDate
        checkSuites(first: 100) { nodes { conclusion app { slug } } }
        statusCheckRollup { checks: '"${checks/AFTER/}"' } } } }
      threads: '"${threads/AFTER/}"'
      files: '"${files/AFTER/}"'
      opinions: latestOpinionatedReviews(first: 100) { nodes { state submittedAt author { login } } }
      reviews(last: 100) { nodes { state submittedAt body author { login } commit { oid } } }
      comments(last: 100) { nodes { createdAt body author { login } } }
    } }
  }
}'
gh api graphql --paginate -F owner='{owner}' -F repo='{repo}' \
  -F q='repo:{owner}/{repo} is:pr is:open -author:@me (review-requested:@me OR reviewed-by:@me)' \
  -f query="$query" | jq -s '
  .[0].data + {prs: [.[].data.search.nodes[] | select(.id)
    | .commit = .commits.nodes[0].commit
    | .checks = (.commit.statusCheckRollup.checks // {nodes: []})]} | del(.search)' >"$tmp/board"

# Refetch in full each connection that ran past its first page.
while read -r number key id; do
  case $key in
    threads) on="... on PullRequest { page: ${threads/AFTER/$after} }" ;;
    files) on="... on PullRequest { page: ${files/AFTER/$after} }" ;;
    checks) on="... on Commit { statusCheckRollup { page: ${checks/AFTER/$after} } }" ;;
  esac
  gh api graphql --paginate -f id="$id" \
    -f query="query(\$id: ID!, \$endCursor: String) { node(id: \$id) { $on } }" </dev/null |
    jq -s '[.[].data.node | (.page // .statusCheckRollup.page).nodes[]]' >"$tmp/nodes"
  jq --argjson n "$number" --arg k "$key" --slurpfile nodes "$tmp/nodes" \
    '(.prs[] | select(.number == $n) | .[$k].nodes) = $nodes[0]' "$tmp/board" >"$tmp/next"
  mv "$tmp/next" "$tmp/board"
done < <(jq -r '.prs[] | . as $p | ("threads", "files", "checks") | select($p[.].pageInfo.hasNextPage)
  | "\($p.number) \(.) \(if . == "checks" then $p.commit.id else $p.id end)"' "$tmp/board")

# Asking for mergeable makes GitHub compute it in the background.
for _ in 1 2 3; do
  ids=()
  while read -r id; do ids+=(-f "ids[]=$id"); done < <(jq -r '.prs[] | select(.mergeable == "UNKNOWN") | .id' "$tmp/board")
  ((${#ids[@]})) || break
  sleep 3
  # shellcheck disable=SC2016 # GraphQL variables
  gh api graphql "${ids[@]}" -f query='query($ids: [ID!]!) { nodes(ids: $ids) { ... on PullRequest { id mergeable } } }' |
    jq '[.data.nodes[] | {key: .id, value: .mergeable}] | from_entries' >"$tmp/nodes"
  jq --slurpfile m "$tmp/nodes" '.prs[] |= (.mergeable = ($m[0][.id] // .mergeable))' "$tmp/board" >"$tmp/next"
  mv "$tmp/next" "$tmp/board"
done

# shortcut: at most 1000 open PRs, raise it for a repo with more
gh pr list --limit 1000 --json number >"$tmp/open"

jq -r --slurpfile open "$tmp/open" '
# CODEOWNERS glob to regex: gitignore rules, except that "dir/*" stays one level deep.
def glob:
  (if endswith("/*") then "$" elif endswith("/") then "/" else "(/|$)" end) as $end
  | (if rtrimstr("/") | contains("/") then "^" else "^(.*/)?" end) as $start
  | ltrimstr("/") | rtrimstr("/")
  | gsub("(?<t>\\*\\*/|\\*\\*|\\*|\\?|[.+^$(){}|\\[\\]\\\\])";
      {"**/": "(.*/)?", "**": ".*", "*": "[^/]*", "?": "[^/]"}[.t] // "\\" + .t)
  | $start + . + $end;
def is_coderabbit: [.context, .creator.login, .checkSuite.app.slug] | any(values | test("^coderabbit"; "i"));
# A new run leaves the old run and its results on the commit.
def newest_runs:
  group_by([.name // .context, .checkSuite.app.slug, .checkSuite.workflowRun.workflow.name, .checkSuite.workflowRun.event])
  | map((map(.checkSuite.createdAt // "") | max) as $new | .[] | select((.checkSuite.createdAt // "") == $new));
def who: .author.login // "ghost";
# The PRs the body says must merge first. A plain mention of a PR does not count.
def prerequisites($repo):
  "(?:(?:PRs?|pull requests?)\\s+)?\\[?(?:\($repo)#|https://github\\.com/\($repo)/pull/|#)[0-9]+\\b(?:\\]\\([^)\\s]*\\))?" as $ref
  | "(?<refs>\($ref)(?:(?:[\\s,&*-]|\\band\\b)+\($ref))*)" as $refs
  | (.body // "" | gsub("<!--.*?-->"; ""; "s"))
  | [match(
      "(?<!not |n.t )\\b(?:depends?|dependent|stacked|blocked)\\s+(?:up)?(?:on|by)(?:\\s+top\\s+of)?[\\s:*_-]*\($refs)",
      "\\b(?:merge|land)\\s+\($refs)\\s+first\\b",
      "\($refs)\\s+(?:must|should|needs?\\s+to|has\\s+to|have\\s+to)\\s+(?:be\\s+)?(?:merged?|land(?:ed)?)\\s+(?:first|before)\\b",
      "\\bafter\\s+\($refs)\\s+(?:(?:is|are|has|have|been|gets?)\\s+)*(?:merge[sd]?|land(?:s|ed)?)\\b"; "gi")
    | .captures[] | select(.name == "refs") | .string | scan("(?:#|/pull/)([0-9]+)")[0] | tonumber]
  | unique;

.viewer.login as $me
| ([.repository.owner | .member, .admin | values | .nodes[].combinedSlug] + [$me] | map("@" + ascii_downcase)) as $mine
| ([.repository | .github, .root, .docs | .text // empty] | first // "" | split("\n")
    | map(sub("(^|\\s)#.*"; "") | [scan("\\S+")] | select(length > 0)
      | {re: (.[0] | glob), owners: (.[1:] | map(ascii_downcase))})
    | reverse) as $rules
| .repository.nameWithOwner as $repo
| ($open[0] | map(.number)) as $open
| [.prs[]
  | . as $p | who as $author
  | (.checks.nodes | newest_runs) as $checks
  | ([.commit.committedDate, (.comments.nodes[] | select(who == $author) | .createdAt),
      (.reviews.nodes[] | select(who == $author) | .submittedAt | values)] | max) as $answered
  | (.opinions.nodes | map(select(.state == "APPROVED") | {key: who, value: .submittedAt}) | from_entries) as $approved
  | .reviewed = any(.reviews.nodes[]; who == $me and .state != "PENDING" and .commit.oid == $p.headRefOid)
  | .waits = [prerequisites($repo)[] | select(. != $p.number and IN($open[]))]
  | any(.commit.checkSuites.nodes[]; .conclusion == "ACTION_REQUIRED" and .app.slug == "github-actions") as $held
  | .out = [
      (select(.isDraft) | "draft"),
      (select(.waits != []) | "waiting"),
      (select(any($checks[]; if .context then .state == "PENDING" or .state == "EXPECTED" else .status != "COMPLETED" end)) | "ci_pending"),
      (select(any($checks[]; if .context then .state == "FAILURE" or .state == "ERROR"
          else .status == "COMPLETED" and (.conclusion | IN("SUCCESS", "NEUTRAL", "SKIPPED") | not) end)) | "ci_failed"),
      (select(all($checks[]; is_coderabbit) and ($held | not)) | "ci_missing"),
      (select($held) | "ci_approval"),
      (select(.mergeable == "CONFLICTING") | "conflict"),
      (select(
          any(.threads.nodes[] | select(.isResolved | not);
            (.opener.nodes[0] | who) != $me
            or ([.opener.nodes[], .recent.nodes[] | select(who == $me) | .createdAt] | max) > $answered)
          or any(.opinions.nodes[]; .state == "CHANGES_REQUESTED" and (who != $me or .submittedAt > $answered))
          or any((.comments.nodes[] | select(.body | test("<!-- This is an auto-generated (comment|reply)[^>]*coderabbit"; "i") | not)),
              (.reviews.nodes[] | select((.state == "COMMENTED" or .state == "CHANGES_REQUESTED") and .body != "") | .createdAt = .submittedAt);
            who != $author and .createdAt > $answered and .createdAt > ($approved[who] // ""))
        ) | "feedback"),
      (select(any(.files.nodes[].path;
          . as $path | first($rules[] | .re as $re | select($path | test($re))) | .owners
          | length > 0 and (any(.[]; IN($mine[])) | not))) | "maintainer")
    ]
] as $prs
| ($prs | map(select(.out == []))) as $ready
| ($prs | map(select(.out == ["ci_approval"]))) as $held
| ([ "repo=\($repo)", "open=\($prs | length)", "ready=\($ready | length)",
    (("draft", "waiting", "ci_pending", "ci_failed", "ci_missing", "ci_approval", "conflict", "feedback", "maintainer") as $why
      | $prs | map(select(.out | index($why))
          | "#\(.number)" + if $why == "waiting" then "->" + (.waits | map("#\(.)") | join("+")) else "" end)
      | "\($why)=\(length)" + if length > 0 then "(\(join(",")))" else "" end)
  ] | join(" ")),
( $ready, $held | sort_by(.reviewed, .number)[]
  | [ "pr=\(.number)", "author=\(who)",
      (select(.reviewed) | "reviewed=yes"),
      (select(.mergeable == "UNKNOWN") | "mergeable=unknown"),
      (select(.out != []) | "ci=approval"),
      "title=\(.title | @json)"
    ] | join(" ") )' "$tmp/board"
