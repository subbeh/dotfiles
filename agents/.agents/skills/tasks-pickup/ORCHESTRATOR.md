# Pickup: orchestrator

Steps 5–7 of `/tasks-pickup`, for orchestrator mode only. Steps 1–4 are in
[`SKILL.md`](SKILL.md); `<skill-dir>` is this file's directory.

## 5. Rebuild

Build the state from aven and agent-manager alone: this conversation's memory
of earlier rounds counts for nothing. Run the board from the repo, passing the
epic in epic scope:

```sh
bash <skill-dir>/../tasks-board.sh [<epic ref>]
```

Its first line holds the scope, the `inbox` count and the `/live/` leases (see
**Live Services** in `../orchestration.md`) with their holders. Every other
line is one open task in scope, in step 2's order, with its owner, worker session, the worker's status and the
latest `report`; the script's header comment lists every field.
`owned_elsewhere=yes` marks a task whose owner is another session that is
still running.

Then run `bash <skill-dir>/../tasks-sessions.sh`: its `close=yes` rows are
sessions and worktrees left over from closed tasks.

Done when you hold this round's board and leftovers.

## 6. Report and ask

Landing and waiting workers are the user's to track. In every reply, show them
as table rows only: never recap them in prose, list them as action items, tell
the user to attach, or end on a question about them. A `landing` report that
gives a rating has had its review (**Review before landing** in
`../orchestration.md`), so leave that diff to the user. When your review of any
other landing worker's diff finds something, send it to the worker with
`agent-manager send <id> "<points>"` (a review note, not a go-ahead) and
mention it in that row's last-report cell.

Print one table from the board's rows: ref, priority, title, aven status,
worker session, its model and effort, its state, last report, any `/live/` lease
it holds, and `owned by <name>` where that applies. Mention
it when more than 3 workers are `working` at once.

When the board's `inbox` count is above 0, first ask with `AskUserQuestion` whether to
triage it now. On yes, triage the inbox (step 7), then go back to step 5.

Ask with `AskUserQuestion`. Options come from the table, recommended in this
order:

1. A dead or errored worker.
2. A `done` or `canceled` report: close the task.
3. A `handover` report: start the successor.
4. Leftovers from closed tasks: **Clean up** in `../orchestration.md`.
5. Start the next task.

A `landing` or `waiting` report gets no option (see the top of this step).

Check a session (`agent-manager read`) and take over a task owned elsewhere go
last. A `review` report is parked
on teammates and gets no option: show its PR's CI and review state in the
table, and recommend the task again once the user reports the merge (ping its
worker to report `done`, then close it) or asks for a fix (ping its worker).

Act on the answer (step 7), then go back to step 5.

A user turn holding `[am-errored] <name> (<id>) errored` comes from
agent-manager's hook, not from the worker: run step 5 and offer the **Dead or
errored worker** action for that session first.

A user turn starting with `[tasks]` is a worker's ping. Get that task's row
alone with `bash <skill-dir>/../tasks-board.sh <ref>`, then compare the ping's
`<state>: <line>` with the row's `report` (`<state> - <line>`): when they
differ, the ping is stale, so acknowledge it in one line and stop there. A
current `landing` or `waiting` ping gets its table row and nothing else, per the
top of this step. Otherwise run step 5, continue here and recommend that task
first.

## 7. Actions

### Start a task

Show the board's `offer=yes` rows, in its order. Name each option's model and
effort: the task's `model-` and `effort-` labels, else the rule in
[`../worker-sizing.md`](../worker-sizing.md). Ask which ones with
`AskUserQuestion` and `multiSelect: true`, unless the task came as the argument.

Every task starts in its own worker session: run these steps once for each task
picked.

1. Write the ownership **note**: `Orchestrated by <your name> in <your group>`.
2. Pick the subgroup: `<your group>/<name>`, where `<name>` is the epic's slug
   in epic scope and your own session name in repo scope (e.g. `dotfiles/tasks`).
   The first time, run `agent-manager create-group <path> --directory <repo>`.
3. Spawn the worker:

```sh
agent-manager spawn --name <ref>-<slug> --group <subgroup> --directory <repo> --worktree --model <alias> --effort <level> --prompt "<entry>"
```

   Leave out `--worktree` when the group's own stored worktree setting is
   `off`:

```sh
agent-manager groups --json | jq -r '.[] | select(.path=="<subgroup>") | .worktree // ""'
```

   A subgroup with an empty value takes the
   nearest ancestor's non-empty value; empty all the way up means `--worktree`.
   Without a worktree the worker runs in the repo's checkout and shares it with
   the group's other workers, so each stages explicit paths and may
   `reserve_files` what it edits.

Leave out `--effort` for a `model-haiku` task: it lists no effort levels.

The name is kebab-case, 2–4 words, and starts with the lowercase ref; a task
whose PR is open names it `<ref>-#<n>-<slug>`. `<entry>`
is `/tasks-takeover <ref>` for an `active` task, otherwise
`/tasks-pickup <ref>`.

### Relay a decision

Before you send a worker a decision, check the user hasn't settled it in the
worker's own session since: **Read** the task's latest note and
`agent-manager read` the worker's screen. When they conflict, ask the user
instead of sending. Date the message: `As of <HH:MM>, the user chose <X>.`

A go-ahead to commit, push, merge or delete is never relayed: workers act on it
only when it's typed in their own session. Name the session to attach to instead.

After sending, run `agent-manager message-status <message id>`. `held` means
the worker is at a dialog, so tell the user to answer it there.

### Watch the open PRs

When the user asks to monitor their PRs, run
`python3 <skill-dir>/../tasks_prs_watch.py` from the repo in the background
(Bash `run_in_background`). It exits once something changed, printing one line
per change; its docstring lists them. Act on those lines, then start it again,
until the user says to stop.

- New feedback, failed CI or a merge conflict: report it. The PR's running
  worker already gets it as a `[pr-nudge]` message from `am-pr-nudge`, so
  send it nothing. Only in the devbox container, where that doesn't run, read it
  and send the worker the points with `agent-manager send`, as a review note, not
  a go-ahead.
- `MERGED`: the worker is nudged too and reports `done` (in the devbox, ping it
  to), then **Close a task**.
- `GREEN`, `BEHIND` and `APPROVED`: report them; the user decides.

### Close a task

In the worker's directory, `git status --porcelain` is empty, and its commits
are on `main` (`git merge-base --is-ancestor HEAD main`) or pushed
(`git branch -r --contains HEAD`). A worker in the main checkout shares it
with others: only paths the worker touched count for the first check, and the
second holds by construction. If either check
fails, report what is missing and stop. Work that goes through a PR is not
closable until the PR merges: leave the task and its worker running, idle: the
worker acts when pinged. When the task's latest `Hold` note is `Hold: <condition>`
(see **Clean up** in `../orchestration.md`), name the condition and ask whether it
is met; until it is, the task stays open. If both pass,
ask before you:

1. **Edit** the task to `done`, or to `canceled` after a `canceled` report.
2. Run **Clean up** in `../orchestration.md` for the ref; this go-ahead covers
   it. When a worktree stays, report that and stop.
3. In epic scope, when the epic has no open tasks left and its subgroup no
   sessions, offer `agent-manager delete-group <path>`. Repo scope never offers
   it: the next spawn recreates the subgroup.

After a `canceled` report, work that never landed doesn't block the close: name
it (files, commits, an open PR, live changes) and ask whether to drop it first.

When the `done` report says the task needs more PRs, skip step 1 and step 3:
the task stays open, and its next PR goes into **Start a task**'s options as
a new worker (`/tasks-takeover <ref>`, with a fresh worktree unless the group's is `off`).

### Start a successor

For a `handover` report: archive the worker (`agent-manager archive <id>`, which
also stops it): the successor needs its worktree, so no `delete`. Then spawn the successor in its
directory (its worktree, if it has one) with a new name, following the same rule
(`<ref>-#<n>-<slug>` while the task's PR is open):

```sh
agent-manager spawn --name <ref>-<slug> --group <subgroup> --directory <worker directory> --model <alias> --effort <level> --prompt "/tasks-takeover <ref>"
```

The successor takes the task's labels.

### Dead or errored worker

Ask whether to revive it (`agent-manager revive <id>`, which resumes its
conversation), start a successor as above, or leave it.

### Take over a task owned elsewhere

Ask first, then write a new ownership note naming you.

### Triage the inbox

Run [`../tasks-triage/SKILL.md`](../tasks-triage/SKILL.md) here, in this
session.
