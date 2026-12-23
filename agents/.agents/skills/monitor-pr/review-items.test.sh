#!/usr/bin/env bash
# Tests review-items.sh --unanswered against a stub gh on PATH.
# Run: bash review-items.test.sh
set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/review-items.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export DATA="$tmp/pr.json"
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
echo ok
