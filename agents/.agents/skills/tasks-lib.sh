# shellcheck shell=bash
# Sourced by tasks-report.sh, tasks-board.sh, tasks-sessions.sh and
# github-items.sh: the aven workspace and the owner lookup.

# aven + Jira repos keep their tasks in the work workspace (see trackers-jira.md).
ws=
if common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) &&
  grep -q '^## Local orchestration: aven' "$(dirname "$common")/docs/agents/issue-tracker.md" 2>/dev/null; then
  ws=work
fi
av() { aven "$@" ${ws:+--workspace "$ws"}; }

# jq definitions, prefixed to a filter. On `aven context --json --full`:
# latest($p) is the first line of the last note starting with $p, $p stripped,
# and owner is the latest Orchestrated by note as {name, group} or null. Last
# by array order: two notes can share a created_at second. claims lists the
# Claimed by lines as {name, id, dir}, id null on one without it. On `agent-manager
# sessions --json`: live($o) lists the running, non-archived sessions named
# $o.name in group $o.group, or in its parent when $o.group is the session's own
# worker subgroup (<group>/<name>), which orchestrators have written by mistake.
# shellcheck disable=SC2016,SC2034 # jq source, used by the sourcing scripts
tasks_jq='
def latest($p): [.notes[].body | split("\n")[0] | strings | select(startswith($p)) | ltrimstr($p)] | last;
def owner: (latest("Orchestrated by ") | values | capture("^(?<name>.*?) in (?<group>.*)$")) // null;
def claims: [.notes[].body | split("\n")[0] | strings | capture("^Claimed by (?<name>.*?)(\\((?<id>[0-9a-f]+)\\))? in (?<dir>.*)$")];
def live($o): [.[] | select(.name == $o.name and (.group == $o.group or .group + "/" + .name == $o.group) and .running and (.archived | not))];
'
