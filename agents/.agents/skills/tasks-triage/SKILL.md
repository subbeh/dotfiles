---
name: tasks-triage
description: Triage the aven inbox, or one inbox task given by ref - optionally sync untracked GitHub or Jira work first, then rename, describe, prioritise and link each task and move it to todo or backlog.
disable-model-invocation: true
model: opus
---

# Triage

Turns every **inbox** task into one `/tasks-pickup` can start cold. Runs on aven
and aven + Jira: the other trackers have no inbox. Follow **Finding the
tracker** in [`../trackers.md`](../trackers.md); the commands behind each
**operation** below are in its aven section, and in
[`../trackers-jira.md`](../trackers-jira.md) on aven + Jira.

## 1. Load the inbox

With a ref as the argument, triage that task alone: skip the sync, **Read**
it, and stop when its status is not `inbox`. `/tasks-pickup` passes one when the
task it picked is still in the inbox.

Otherwise, decide whether to offer [`/tasks-sync`](../tasks-sync/SKILL.md)
first:

- **aven + Jira**: ask with `AskUserQuestion` whether to run it, and say its
  Jira inventory takes a few minutes.
- **aven with a GitHub repo**: run `bash <skill-dir>/../github-items.sh` from
  the repo (it only reads). Ask only when a row has `task=-`, `new` above 0 or a
  `drift`, and say in the question what was found, e.g. "2 issues no task
  tracks yet". Without such a row, don't ask. When the script fails, say so in
  one line and don't ask.

On yes, run the sync here and report how many tasks it added. Then run
**Inbox**. With no tasks, say so and stop. Run **All open** too: those are the
tasks and epics an inbox task may duplicate or link to.

Done when you hold every inbox ref (or the one ref) and the open-task list.

## 2. Triage each task

One task at a time, in the order **Inbox** lists them. **Read** it, then the
code it touches, until you can judge its scope. For a mirrored task, settle
**Drift** before drafting.

Run a **redundancy** check: search the repo for an existing implementation of
the behaviour the task asks for, by what it does rather than the task's wording
(keymaps, aliases, scripts, plugin defaults), and note where you looked. A hit
makes the draft `canceled`, with the description pointing at where it lives.
On a mirrored task, also tell the user its Jira ticket stays open: closing it is
theirs.

Draft:

- **Title**: `type(scope): subject`, like the tracker's other titles; the scope
  is the area of the repo it touches. A mirrored task keeps its Jira summary.
- **Description**: stands alone for a cold session: why, what is in scope, and
  acceptance criteria. Build it only from the task, its notes, the code, and
  the user's answers; every gap becomes a question. For a mirrored task, write
  the user's answers in your own words: ticket text stays in Jira. A research
  task's acceptance criterion is its findings, written into its own description.
- **Project** (aven + Jira): the one it was imported into; the user can move it to
  another repo's project.
- **Priority**: `urgent` to `none`, from its impact and what it blocks.
- **Status**: `todo` for soon, `backlog` for someday, `canceled` when the
  redundancy check found it already done.
- **Model and effort**: one `model-` and one `effort-` label (none for
  `model-haiku`), per [`../worker-sizing.md`](../worker-sizing.md), from the
  code you read in this step. Show both with a one-line reason, e.g.
  `model-opus, effort-high: new script with tests`. Create a missing label with
  `aven label create`.
- **Links**: a duplicate (propose cancelling one), a related task, a blocker,
  or an epic it belongs to.

Ask with `AskUserQuestion`: **Apply** (Recommended), **Edit**, **Skip**, with
the gap questions in the same call. The user sees only the question, so its
text carries the whole draft: each field's current and
proposed value, the full proposed description, and the redundancy result with
where you looked. `AskUserQuestion` refuses a field over about 2,000
characters and the user then sees nothing. When the draft doesn't fit, the
question keeps each field and one line per item, and names a file (in the
scratchpad) that holds the full draft. **Edit** takes the user's changes and asks again. **Skip**
leaves the task untouched in the inbox.

Done when every inbox task is applied or skipped.

## 3. Apply

For each applied task, first add a **note** holding its original title and
description, then **Edit** it (with `--project` when the project changed) and
**Link** it.

Done when `aven context <ref>` shows the new values on every applied task.

## 4. Report

Print one row per inbox task: ref, new title, priority, status, links, or
`skipped`.
