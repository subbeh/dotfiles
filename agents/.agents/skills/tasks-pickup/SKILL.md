---
name: tasks-pickup
description: Run the repo's tasks (or one epic's), or start one task - under agent-manager this session orchestrates a worker session per task; a worker, or a session without agent-manager, works the task itself. Use when asked to start, pick up or work on a task under agent-manager.
---

# Pickup

Starts tasks nobody has begun; `/tasks-takeover` resumes one already in
progress. Under agent-manager this session is the project manager: it starts
each task in a **worker** session of its own, tracks their reports, closes
tasks once landed, and never edits the repo itself. Workers report back
through the protocol in [`../orchestration.md`](../orchestration.md). The
commands behind each **operation** below are in
[`../trackers.md`](../trackers.md), by tracker.

## 1. Set up

Follow **Finding the tracker** in `../trackers.md`. A ref passed as the
argument names its tracker by shape. When it is an aven ref, run
`aven context <ref>`: its notes and `epic=` field pick the mode.

Pick the mode, first match wins:

- **Worker**: the argument is a task whose latest `Orchestrated by` note names
  another session. Find it with
  `aven context <ref> --full | grep '^Orchestrated by' | tail -1`: without
  `--full` it leaves out older notes. Go to step 2.
- **Solo**: the tracker is not aven or aven + Jira, `agent-manager` is not on
  PATH, or `agent-manager sessions --json` has no `self` row. Go to step 2.
- **Orchestrator**: everything else. Take this session's name, group and
  directory from the `self` row. The **scope** is the epic passed as the
  argument (`epic=yes`; its children, `aven epic list <epic>`), or else the
  repo's project, leaving out every task in an epic: an epic is run on its
  own with `/tasks-pickup <epic ref>`. In epic scope, the decisions the
  epic's description records are settled, so never ask the user to make them
  again. Before anything else, read [`ORCHESTRATOR.md`](ORCHESTRATOR.md) in
  full: it holds steps 5–7, every rule for starting tasks, reporting and
  closing. Read it again whenever its text is no longer in your context, such
  as after a summary. With a task passed as the argument, run step 2 for it,
  then **Start a task**'s steps 1–3 for it; then go to step 5.
  Otherwise go straight to step 5.

Done when you hold the tracker and the mode, and as orchestrator also your own
name and group, the scope and `ORCHESTRATOR.md`.

When `../nighthawk.md` exists, read it for Nighthawk tasks and rows.

## 2. Pick the task

With a ref as the argument, use it. Otherwise print the open tasks as a table
(ref, priority, status, title; on aven + Jira also the `jira` key and the
epic):

- On aven and aven + Jira, run `bash <skill-dir>/../tasks-board.sh` from the
  repo. Its rows other than `status=active` and `os=other` make the table, in
  its order, with `jira` and `parent` for the last two columns. Mark rows with
  an owner or a `claimed` session, and recommend only `offer=yes` rows.
- On other trackers, run the tracker's **open** list: `todo` before
  `backlog`, then highest priority, then most recently updated. Mark a task
  whose latest **claim line** names another session that is still running
  (agent-manager `list_sessions`) as claimed, and leave it out of the
  recommendation.

Ask with `AskUserQuestion`: the top task first as
"(Recommended)", then the next three; "Other" takes any ref from the table.
With no candidates, say so and stop.

When the task's aven status is `inbox`, run [`/tasks-triage`](../tasks-triage/SKILL.md)
on that ref alone, here and before going on. Continue only when triage applied
it as `todo` or `backlog`; when it was skipped or `canceled`, say so and stop
without starting the task.

Done when you hold exactly one ref the user named or confirmed, triaged.

## 3. Read the task

**Read** the task, then the code it touches. For a mirrored task, settle
**Drift** first. Where it leaves scope or acceptance criteria unclear, collect
a question for the user.

Done when you can name the first concrete step, the files it touches, and every
open question.

## 4. Brief and start

**Start** the task, then add the **claim line** as a **note**. It records the
session, by id, and the worktree, which is how both are found again after a
rename and cleaned up once the task closes:

```sh
agent-manager sessions --json | jq -r '.[] | select(.self) | "Claimed by \(.name)(\(.id)) in \(.directory)"'
```

Without agent-manager it is `Claimed by interactive in <directory>`. When you
work in another worktree than the session's own directory, now or later, add a
claim line with that path. When
the work gets its own branch, name it per the tracker's **Branch name**, or put
the ref in it when the tracker has none: that is how `/tasks-takeover` finds the
task later. Record a PR with the tracker's **PR** operation, if it has one.
Then, in every mode, run
`bash <skill-dir>/../tasks-report.sh <ref> started "<one line>"`: the script,
not your reading of the notes, decides whether this session is a worker. Exit 2
means the task has no owner, so it reports nothing more. Otherwise it is a
worker: read [`../orchestration.md`](../orchestration.md) in full (when to
report, the one-PR rule, leases), and from then on report each state it lists.

Print the brief:

```text
Pickup: <ref> - <title>
Goal: <what done looks like, one line>
Next: <first step>
Open: <questions for the user, or none>
```

When **Open** is not none, settle it with `AskUserQuestion` first.

Then start on **Next**. The steps end here for a worker or solo session.
