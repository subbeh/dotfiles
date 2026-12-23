#!/usr/bin/env bash
# Usage: review-items.sh <owner> <repo> <pr> [--unanswered]
# Prints the PR's open bot review feedback as JSON: botThreads (unresolved
# inline threads opened by a bot), botNotes (top-level bot
# comments/reviews not yet marked with your 👀) and humanThreads (URLs only).
# With --unanswered, prints threads instead: on a PR of yours (mine), the
# unresolved threads where you don't have the last word, each with the comments
# since yours. botReplied: you answered, and only bots wrote after that.
set -euo pipefail

# shellcheck disable=SC2016 # jq source
view='
  botThreads: [open | select(.comments.nodes[0] | bot)
    | {id, path, line, isOutdated, url: .comments.nodes[0].url,
       comments: [.comments.nodes[] | {who: .author.login, body}]}],
  humanThreads: [open | select(.comments.nodes[0] | bot | not) | .comments.nodes[0].url],
  botNotes: [($p.comments.nodes[], ($p.reviews.nodes[] | select(.state != "APPROVED")))
    | select(bot and (seen | not) and (.body | length > 0)) | {id, url, body}]'
# shellcheck disable=SC2016 # jq source
[[ ${4:-} != --unanswered ]] || view='
  mine: $p.viewerDidAuthor,
  threads: [select($p.viewerDidAuthor) | open | .recent.nodes as $all
    | ([$all[].viewerDidAuthor] | rindex(true)) as $answer
    | $all[($answer // -1) + 1:] as $new | select($new | length > 0)
    | {path, line, isOutdated, botReplied: ($answer != null and all($new[]; bot)),
       comments: [$new[] | {who: .author.login, url, body}]}]'

gh api graphql -f owner="$1" -f repo="$2" -F pr="$3" -f query='
query($owner: String!, $repo: String!, $pr: Int!) {
  repository(owner: $owner, name: $repo) {
    pullRequest(number: $pr) {
      viewerDidAuthor
      reviewThreads(first: 100) {
        totalCount
        nodes {
          id isResolved isOutdated path line
          comments(first: 20) { nodes { author { login __typename } body url } }
          recent: comments(last: 20) { nodes { viewerDidAuthor author { login __typename } body url } }
        }
      }
      comments(last: 50) {
        nodes { id author { login __typename } body url reactionGroups { content viewerHasReacted } }
      }
      reviews(last: 50) {
        nodes { id state author { login __typename } body url reactionGroups { content viewerHasReacted } }
      }
    }
  }
}' --jq '
.data.repository.pullRequest as $p
| def bot: .author.__typename == "Bot";
  def seen: any(.reactionGroups[]?; .content == "EYES" and .viewerHasReacted);
  def open: $p.reviewThreads.nodes[] | select(.isResolved | not);
{
  threadsFetched: ($p.reviewThreads.nodes | length),
  threadsTotal: $p.reviewThreads.totalCount,'"$view"'
}'
