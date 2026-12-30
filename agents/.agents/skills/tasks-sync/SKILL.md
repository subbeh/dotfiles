---
name: tasks-sync
description: Mirror the user's untracked GitHub issues and PRs, or Jira tickets where aven mirrors Jira, into aven's inbox, and settle drift and new comments on tasks already mirrored.
disable-model-invocation: true
---

# Sync

Brings work tracked outside aven into it, so `/tasks-triage` and `/tasks-pickup`
can see it. New tasks land in `inbox` for triage. The
commands behind each **operation** below are in
[`../trackers.md`](../trackers.md).

## 1. Find the tracker

Follow **Finding the tracker** in `../trackers.md`.

- **aven + Jira**: sync Jira (step 2).
- **aven**: sync GitHub (step 3) when `gh repo view` succeeds; otherwise say
  there is nothing to mirror and go to step 4.
- Any other tracker has no aven project to sync into: say so and stop.

Done when you know which step to run.

## 2. Jira

Run **Import**. Then settle **Drift** for each open mirrored task
(`aven list --open --has-metadata jira`), using the status and assignee the
inventory returned; ask `clops-atlassian-read` for the keys it left out.

Done when every assigned ticket is mirrored or reported, and every drift is
settled.

## 3. GitHub

Run **GitHub items**. For each row:

- Not mirrored (`task=-`): **Link** it to the task that tracks it, else
  **Mirror** it and **Relate** it. Then add its **Comments**, which notes the
  existing thread, and for a PR its **Threads**.
- Mirrored on an open task: add its new **Comments**, and for a PR its
  **Threads**.
- Mirrored on a `done` or `canceled` task (`drift=task_closed`): add its new
  **Comments** too, since a closed task's thread can still ask the user
  something, and report it as drift.

Then settle **GitHub drift** from the same rows.

Done when every item is mirrored, linked or reported, every open thread is
noted on its task, and every drift is settled.

## 4. Sessions and worktrees

Run **Clean up** in [`../orchestration.md`](../orchestration.md) for all tasks,
after the drift is settled, so tasks closed in this run count too.

An `active` task whose rows show no running session has no worker: say so in
its report row.

Done when every `close=yes` row is deleted or the user chose to keep it.

## 5. Report

Print one row per item: the task (`<REF> (<title>)`), the item (`issue #<n>`,
`PR #<n>` or the Jira key), and what happened: `imported` (plus
`, related <REF>` when **Relate** ran, or the candidate task **Link** found),
`linked`, `noted` (new comments, or someone else's PR for the issue),
`drift: <resolution>`, `skipped` (with why, e.g. a Jira item whose PR merged), or
`unchanged`. A PR with open **Threads**
adds how many, whether its worker was told, and each thread's URL and point:
`2 open threads, sent to <worker>`, `..., nothing new to send`, `..., no worker`
or `..., send failed: <why>`. When `threadsFetched` is below `threadsTotal`, say
some threads weren't seen. Below the table, list each session and worktree that
was deleted, and each one kept with what holds it. A second run with nothing new
shows only `unchanged` rows, still with their open threads.
