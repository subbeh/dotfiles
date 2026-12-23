---
name: factory
description: Run this repo's factory - take ready aven tasks labelled factory through intake, spec, build, checks and review to a PR draft you approve, refine or decline. `/factory init` sets a repo up.
argument-hint: "[init]"
disable-model-invocation: true
---

# Factory

This session runs the repo's factory: up to 2 **runs** at once, each a task
labelled `factory` moving through fixed stages in its own worktree. Stage
agents do the work in the background; `factory.py` holds the state; you, the
user, decide at the **review gate**. The factory never merges.

`<fx>` below is `python3 <skill-dir>/factory.py`, run from the repo. A run's
folder is `<run>` = `$XDG_WORKSPACE_DIR/agent_data/<repo>/factory/<ref>`
(`<repo>` as in **Agent files** of `CLAUDE.md`); its `state.json` gives the
run's `worktree`, `base`, `round`, `risk`, `security` and `escalated`.
Write `<fx>` out in full in each command; never store it in a shell variable
(zsh doesn't word-split it).

## Rules

- **One writer**: state moves only through `<fx>`. Read `state.json`, never
  write it; never hand-edit a stage file, run `aven edit` on a run's task, or
  touch a run's branch.
- **First line**: decide a run's next move from line 1 of its stage file
  (`head -1`). Only the review gate and the closing report read further.
- **Fresh agents**: every stage is a new background `Agent` call. A stage
  agent is never resumed or messaged, in this session or a later one.
- **Refusals**: `<fx>` exits 1 with `refused: <reason>`. Act on the reason
  as each step says; never work around it.

## 1. Set up

With the argument `init`, go to **Init** instead.

Run `<fx> sweep`, then `<fx> queue`. A refusal naming config.json or
`enabled` means the repo has no factory yet: show it and stop. A fresh session
resumes every open run from `queue`'s lines:

| Line | Do |
|---|---|
| `new <ref>` | `<fx> start <ref>`, then step 2 for `intake`. A refusal: report it and skip the ref |
| `resume <ref> <state>` | step 2 for `<state>`; first try its **Then**, and spawn the agent only when that fails because the stage file is missing or predates the stage |
| `wait <ref>` | `awaiting-you`: step 3. `pr-open`: nothing, `sweep` closes it |
| `hold <ref>` | nothing until a slot frees |

## 2. Move a run

Spawn the state's agent with `run_in_background`, the prompt holding only
`Run folder: <run>. Worktree: <worktree>. Base: <base>.` plus the extras
below. `Protected: <config.json protected, or none>.` is written
`<protected>`. When its report arrives, do **Then** at once. Run
`<fx> record <ref> <stage> --tokens <total_tokens> --ms <duration_ms>`
(`<stage>` is the state, or `security`) whenever its token and time numbers
arrive, even in a later notice: a missing or late usage notice never holds up
a run.

| State | Agent | Then |
|---|---|---|
| `intake` | `factory-intake`, plus `<protected>` | line 1 of intake.md: ACCEPT → `<fx> advance <ref> spec`; NEEDS-INFO → `needs-info`; REJECT → `rejected` |
| `spec` | `factory-spec`, plus `<protected>` | `<fx> advance <ref> build` |
| `build` | `factory-builder`, plus `Round: <round>.` and `<protected>` | `<fx> advance <ref> check` |
| `check` | none | `<fx> check <ref>`: it moves the run itself |
| `review` | none: Codex reviews. Run `<fx> review <ref> review` as a background command; with `security: true`, `<fx> review <ref> security` at the same time. When one is refused, see **Claude review** | once every review is back: any `VERDICT: CHANGES` → `<fx> advance <ref> build`, else `approve` |
| `approve` | `factory-approver` | `<fx> advance <ref> awaiting-you` |
| `awaiting-you` | none | step 3 |

**Claude review**: stands in for a Codex review that was refused (Codex missing,
out of quota, no verdict). Spawn `factory-reviewer` with `model: haiku` for
`risk=low`, else `sonnet`, plus `Hot spots: <config.json hot_spots, or none>.`;
for a refused `security`, spawn `factory-security`. Name the refusal in the
closing report. Codex records its own usage; a Claude review needs `record`.

After each move, take the run's new state through this step again. When
**Then** is refused for another reason, spawn the stage's agent once more
with the refusal appended to its prompt; a second refusal leaves the run
where it is, for the report.

## 3. Review gate

Ask as soon as a run reaches `awaiting-you`; the other run's agents keep
working. Name the task as `<REF> (<title>)` (see **Naming a task** in
[`../trackers.md`](../trackers.md)).

**A brief**, `escalated: false`: read pr.md against the personal-session rule
(nothing from outside the repo: task refs, local paths, hostnames, emails,
session names, other repos). When it breaks the rule, spawn
`factory-approver` again with what broke it before asking. Then ask with
`AskUserQuestion`, the question holding the brief's Decision and the path
`<run>/brief.md`, and these options, the brief's recommendation first:

- **Approve**: preview = the brief's Summary and Your call.
- **Approve as draft**: preview = pr.md, title first.
- **Refine**: what to change goes in the notes or in Other.
- **Decline**.

Trim each preview to about 15 lines under 80 columns.

**Escalated**, `escalated: true`: no brief exists. The question gives line 1
and the `## Summary` of whichever of checks.md, review.md and security.md
failed; the options are Refine and Decline.

Act on the answer:

- Approve: `<fx> approve <ref>`, with `--draft` for Approve as draft. On a
  refusal (a conflict merging the base, failing checks), show the reason and
  ask the gate again.
- Refine, or an Other answer: pass the text to `<fx> refine <ref>` on stdin
  (quoted heredoc); with no text, ask for it first. Then step 2 for `build`.
- Decline: `<fx> decline <ref>`.

## 4. Loop

After every move that ends or parks a run, run `<fx> queue` again and start
its `new` lines; its `resume` lines are runs already in hand. Between completions, wait for the next notice. Done when no
stage agent or review is running, every `awaiting-you` run has its answer, and `queue`
prints no `new` line.

Then print `<fx> status`, and name each run that ended this session with its
outcome: the PR URL, or for `needs-info` and `rejected`, line 1 and the
Summary of its intake.md.

## Init

`/factory init` writes the repo's config to `<dir>` =
`$XDG_WORKSPACE_DIR/agent_data/<repo>/factory` and enables the factory only
once its checks pass on the base branch. Rerun it after the checks change.

1. Find what verifies a change here: CI under `.github/workflows/`, then
   `Makefile`, `justfile`, `package.json` scripts, `CLAUDE.md`, `AGENTS.md`,
   `CONTRIBUTING.md`. Take the lint, type-check and test commands that need no
   secrets, prompts or live services.
2. Write `<dir>/checks.sh`: `#!/usr/bin/env bash`, `set -euo pipefail`, then
   those commands. It runs with cwd = a checkout of the branch under test.
3. Write `<dir>/config.json`, keeping an existing file's choices that still
   hold:
   - `base`: the default branch (`git symbolic-ref refs/remotes/origin/HEAD`).
   - `protected`: globs a run must never change: CI, release and deploy
     config, encrypted or secret files. `<fx> init` adds
     `.github/workflows/**` itself.
   - `hot_spots`: globs where a change needs a closer review: auth, money,
     migrations, the core files `git log` shows churning most.
   - `enabled`: `false`.
4. Run `<fx> init`. It runs checks.sh on the base branch and sets `enabled`
   from the result. On a refusal whose cause is checks.sh itself (a wrong
   command, a missing tool), fix the script and run it once more. A failure
   of the repo's own checks leaves the factory disabled.

Done when `<fx> init` has run. Show config.json and checks.sh, then either
`enabled` or the refusal's failure output.
