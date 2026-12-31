#!/usr/bin/env bash
# Tests review-items.sh --unanswered and --all against a stub gh on PATH.
# Run: bash review-items.test.sh
set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/review-items.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export DATA="$tmp/pr.json"
# shellcheck disable=SC2016 # expands in the stub
printf '#!/usr/bin/env bash\njq "${@: -1}" "$DATA"\n' >"$tmp/gh"
chmod +x "$tmp/gh"
export PATH="$tmp:$PATH"

# threads <viewerDidAuthor of the PR>: prints "<path> <botReplied> <comment urls>" per thread.
threads() {
  # shellcheck disable=SC2016 # jq source
  jq -n --argjson mine "$1" '
    def by($who; $type): {viewerDidAuthor: ($who == "me"), author: {login: $who, __typename: $type}, body: "b"};
    def me: by("me"; "User"); def bot: by("rabbit"; "Bot"); def ann: by("ann"; "User");
    def thread($path; $resolved; $c): ($c | to_entries | map(.value + {url: "u\(.key)"})) as $c
      | {id: $path, path: $path, line: 1, isResolved: $resolved, isOutdated: false, comments: {nodes: $c}, recent: {nodes: $c}};
    [ thread("resolved"; true; [bot]),
      thread("answered"; false; [bot, me]),
      thread("bot-new"; false; [bot]),
      thread("person-new"; false; [ann]),
      thread("bot-replied"; false; [bot, me, bot]),
      thread("person-replied"; false; [bot, me, bot, ann]) ] as $t
    | {data: {repository: {pullRequest: {viewerDidAuthor: $mine, comments: {nodes: []}, reviews: {nodes: []},
        reviewThreads: {totalCount: ($t | length), nodes: $t}}}}}' >"$DATA"
  bash "$script" o r 1 --unanswered |
    jq -r '.threads[] | "\(.path) \(.botReplied) \([.comments[].url] | join(","))"'
}

want='bot-new false u0
person-new false u0
bot-replied true u2
person-replied false u2,u3'
diff <(echo "$want") <(threads true)
diff /dev/null <(threads false)

# --all keeps every thread and people's text, and strips and cuts what bots write.
# shellcheck disable=SC2016 # jq source
jq -n '
  def by($who; $type; $url; $body): {author: {login: $who, __typename: $type}, url: $url, body: $body};
  def prompt: "<details>\n<summary><b>Prompt to fix</b></summary>\n<details>x</details>\nNOISE</details>";
  def thread($path; $resolved; $c): {path: $path, line: 1, isResolved: $resolved, isOutdated: false, comments: {nodes: $c}, recent: {nodes: $c}};
  {data: {repository: {pullRequest: {
    reviewThreads: {totalCount: 2, nodes: [
      thread("done"; true; [by("rabbit"; "Bot"; "u0"; "<!-- id -->\n<b>Bug</b> a < b\n<details><summary>Why</summary>kept</details>" + prompt)]),
      thread("open"; false; [by("rabbit"; "Bot"; "u1"; "x" * 3000), by("ann"; "User"; "u2"; "<b>mine</b>" + "y" * 3000)])]},
    comments: {totalCount: 51, nodes: [by("ann"; "User"; "u3"; "hi")]},
    reviews: {totalCount: 2, nodes: [by("ann"; "User"; "u4"; "") + {state: "COMMENTED"}, by("ann"; "User"; "u5"; "") + {state: "APPROVED"}]}}}}}' >"$DATA"
want='done true u0 17 "Bug a < b\nWhykept"
open false u1 2024 "xxxxx"
open false u2 3011 "<b>mi"
u3 hi
u5 APPROVED
1/51 2/2'
diff <(echo "$want") <(bash "$script" o r 1 --all | jq -r '
  (.threads[] | . as $t | .comments[]
    | "\($t.path) \($t.isResolved) \(.url) \(.body | length) \(.body | if length > 100 then .[:5] else . end | tojson)"),
  (.comments[] | "\(.url) \(.body)"), (.reviews[] | "\(.url) \(.state)"),
  "\(.commentsFetched)/\(.commentsTotal) \(.reviewsFetched)/\(.reviewsTotal)"')
echo ok
