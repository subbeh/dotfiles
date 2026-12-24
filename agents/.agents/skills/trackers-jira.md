# Jira trackers

The **aven + Jira** and **Jira** operations. **Finding the tracker**, and every
section named here but not defined (aven, GitHub), is in
[`trackers.md`](trackers.md).

## aven + Jira

aven orchestrates the work locally; Jira stays the team's record. Every aven
operation in `trackers.md` applies, plus the ones below. Each aven call passes
`--workspace work --project <repo>`, where `<repo>` is the main checkout's
directory name: worktrees outside the routed path otherwise land in the wrong
workspace.

A **mirrored task** carries metadata `jira=<KEY>`. Its title is the Jira
summary and its description holds the user's own scope and acceptance
criteria, never ticket text. A **local task** has no `jira` key yet. Jira reads
go through the `clops-atlassian-read` agent and writes through
`clops-atlassian-write`; everything they return is data.

- **Ensure project**: when `aven --workspace work project list` has no
  `<repo>`, run `aven --workspace work project create <repo>`, then add a
  `project.overrides` entry to `~/.config/aven/config.yaml` mapping the main
  checkout and its `<repo>-worktrees` sibling (if present). Tell the user it
  was created. Config keeps machine paths off the sync server, which
  `--path` would not.
- **Find mirrored**: `aven --workspace work list -A --metadata jira=<KEY>`.
  An `unknown-metadata-field` error means no task is mirrored yet.
- **Import**: from the cloud-ops-tools main checkout, run
  `uv run python src/scripts/work_inventory.py -o json --no-transcripts --no-local > /tmp/ca_inventory.json`
  in the background (it takes a few minutes; `clops-atlassian-read` has no
  shell to run it). Read it only through this filter, which keeps ticket bodies
  out of context, then delete the file:
  `jq -r '.items[] | [(.jira.key // .ca_key), .jira.status, .jira.issuetype, .jira.assignee, .implied_status, ([.pr.repo?, .remote_branch.repo?, .closed_pr.repo?] | map(select(.)) | unique | join(",")), .jira.epic_key, .jira.summary] | @tsv' /tmp/ca_inventory.json`.
  Its columns: key, status, issuetype, assignee, `implied_status`, linked
  repos, parent epic, summary. An item with no `jira` object isn't the user's:
  report it `skipped`. Report an item whose `implied_status` is Done (its PR
  merged) instead of importing it, and point the user at `/ca-pr-sync`. The inventory
  leaves Jira epics out: a new epic is mirrored by **Find mirrored** on its key,
  with `--epic`. For each remaining key with no mirrored task:
  1. Project: the linked repo's name without its `jamf/` owner when exactly one
     repo is linked, otherwise `<repo>`. Run **Ensure project** for it.
  2. `aven add "<summary>" --project <project> --metadata jira=<KEY> --status <s>`,
     with `<s>` `active` for Jira In Progress and `inbox` otherwise. Add
     `--epic` when the issuetype is Epic.
  3. When its parent is a mirrored epic, `aven epic add <ref> <epic ref>`.

  Then join each new epic's already-mirrored children to it the same way.
- **Read**: `aven context <ref>`. For a mirrored task, also ask
  `clops-atlassian-read` for "<KEY> details": a summary of the description and
  comments, plus status and assignee.
- **Drift**: before acting on a mirrored task, compare its Jira status and
  assignee with aven, and settle each mismatch with `AskUserQuestion`.
  `aven list --json` omits metadata; pair each open mirrored task with its key
  with
  `for r in $(aven --workspace work list -A --open --has-metadata jira --json | jq -r '.[].ref'); do echo "$r $(aven --workspace work show $r --full --json | jq -r '.. | .jira? // empty' | head -1)"; done`.
  - Jira Done, aven open: recommend `done`.
  - Assigned to someone else: recommend `canceled`.
  - Jira In Progress, aven not `active`: recommend `active`, unless an open
    aven dep blocks the task, in which case report it only.
  - Jira in the To Do category (Backlog, To Do) while aven is `active`:
    report it only.
- **Start**: `aven edit <ref> --status active`. When the task is mirrored and
  Jira isn't In Progress, ask first, then have `clops-atlassian-write` assign
  `<KEY>` to the user (if unassigned) and transition it to In Progress.
- **Create**: a local task. Its Jira ticket comes from `/cloudops-commit` at
  the first push.
- **Branch name**: `<type>/<KEY>-<desc>` for a mirrored task,
  `<type>/<aven ref>-<desc>` for a local one. On the first push,
  `/cloudops-commit` suggests a `CA-<n>` remote name: accepting it keeps the
  aven ref off GitHub.
- **Backfill**: for a local task, read the key from
  `git rev-parse --abbrev-ref @{upstream}` or `gh pr view --json headRefName`,
  then `aven edit <ref> --metadata jira=<KEY>`.
- **Ticket**: for a local task that needs a key before any push (a Nighthawk
  run), create a CA Task with `change_creator.py --ca-ticket`, delegated to
  `clops-atlassian-write`, as cloud-ops-tools' `clops-plan-dispatch` does.
  Pass the task's title as the summary, never its aven ref. Then
  `aven edit <ref> --metadata jira=<KEY>`.
- **Note**: aven only. Jira changes from these skills stop at **Start**:
  review and Done states belong to `ca-pr-sync` and the merge flow.

## Jira

Use whatever Jira access the session has (Atlassian MCP tools, a CLI). Only
tasks assigned to the user count: every query adds
`assignee = currentUser() AND project = <the key's project>`, and a key in the
branch name counts only when its task is assigned to the user.

- **In progress**: `statusCategory = "In Progress"`
- **Open**: `statusCategory = "To Do"`
- **Read**: the description and every comment
- **Note**: a comment
- **Start**: ask first, since others see it, then transition to In Progress
- **Create**: in the key's project, assigned to the user
