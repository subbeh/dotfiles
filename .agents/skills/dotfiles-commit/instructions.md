# Dotfiles Commit Skill - Implementation Instructions

You are executing the dotfiles commit skill. Your goal is to intelligently group changed files and create well-formatted commits following the project's conventions.

## Phase 1: Analyze Repository State

Run these commands in parallel:
```bash
git status --porcelain
git diff --stat
git diff --cached --stat
git log -5 --oneline
```

From this, identify:
- Modified files (staged and unstaged)
- New files (untracked)
- Recent commit style/patterns

## Phase 2: Group Files Using AI Analysis

**Your task**: Analyze the changed files and their diffs to understand logical relationships. Group files that belong together in a single commit.

### CRITICAL: Analyze Actual Changes, Not Assumptions

**DO NOT**:
- Map changes to TODO items or completed tasks
- Assume what changed based on filenames
- Write commit messages based on what you think happened
- Group files just because they're in the same directory

**DO**:
- Read the actual diff for EVERY changed file: `git diff HEAD -- <file>` (plain `git diff` misses staged changes); read untracked files whole
- Understand the SCOPE and NATURE of changes (is it a small fix or a complete rewrite?)
- Look at line counts: 500+ lines changed often means major refactor/rewrite
- Read enough of the diff to understand what actually happened
- Base your commit message on what the diff shows, not what you assume

**Example mistake**: File `vifm/vifmrc` shows `+573 -237` lines changed → this is likely a major config rewrite, NOT just "add bat previewer". You MUST read the diff to understand the full scope.

### Grouping Heuristics

Use these patterns as guidance, but apply AI reasoning:

1. **Source directory grouping** - Files in the same source directory usually go together
2. **Related functionality** - Config + corresponding script (e.g., `.mate.yaml` + lifecycle script)
3. **Template + rendered** - Template file changes with their generated outputs
4. **Cross-cutting changes** - Theme/color updates that touch multiple sources
5. **New source additions** - New source directory + its `mate.yaml` registration
6. **Generated churn** - Auto-updated imports or lock files

### AI Analysis Process

For each changed file:
1. Note its `git hash-object -- <file>` (`deleted` for a deleted file), then read the diff to understand WHAT changed
2. Understand WHY it changed (new feature, bug fix, refactor, etc.)
3. Look for relationships with other changed files:
   - Do they implement the same feature?
   - Is one a dependency of the other?
   - Do they fix the same bug?
   - Are they part of the same refactor?

### Special Case Rules

**Cross-cutting changes**: If multiple source directories changed for ONE coherent reason (e.g., theme color update), group into ONE commit with scope `theme`.

**New source**: When adding a new source directory, group the directory + its `mate.yaml` registration into ONE commit: `feat(newsource): add newsource config`.

**Generated files**: Files with `#import` suffix that auto-sync should get their own `chore(<src>): sync <description>` commit, never mixed with real work.

## Phase 2.5: Cleanliness & Correctness Check

Before presenting a group, check it isn't half-finished. This catches mistakes before they're baked into a commit, not after.

**Scan the diff's added (`+`) lines** for:
- Debug/test leftovers: `console.log`, `print(`, `dbg!`, `debugger`, `binding.pry`, `pdb.set_trace`, stray `echo`/`set -x` added only for debugging
- Unresolved markers: `TODO`, `FIXME`, `XXX`, `WIP`, `not implemented`, `TBD`
- Merge conflict markers: `<<<<<<<`, `=======`, `>>>>>>>`
- Commented-out code next to the active code it was meant to replace (not an intentional, documented toggle)
- Placeholder/junk values: `lorem ipsum`, `foo`/`bar` test values, obviously-fake paths or secrets

**Run the project's own verifiers** on touched files (per AGENTS.md's "Verify before calling it done"):
- `mate eval <path>` (and `mate eval -p personal <path>` if profile-scoped) for every touched
  `#tmpl` - **except** one that calls `bitwarden(...)` (grep the raw source for
  `bitwarden "` or `{{ bitwarden` first). `mate eval` fully renders the template, which means
  it prints the real decrypted secret to stdout - directly into this transcript. For those,
  redirect instead of reading the output directly:
  ```bash
  mate eval '<path>' >/tmp/mate-eval-check.txt 2>&1; echo "exit: $?"
  grep -q '^Error' /tmp/mate-eval-check.txt && echo "template error - see details" || echo "renders OK"
  rm -f /tmp/mate-eval-check.txt
  ```
  This confirms the template renders without a syntax error, without ever letting the
  resolved secret reach the conversation. Never `cat`/`Read` that temp file.

**Scan for secrets directly** - run this per group, in one command. It stages into a temporary index, so
the real one, which other sessions may be using, stays as it is:
```bash
(
  set -o pipefail
  GIT_INDEX_FILE=$(mktemp -u); export GIT_INDEX_FILE
  trap 'rm -f "$GIT_INDEX_FILE"' EXIT
  git read-tree HEAD && git add -- <files> &&
    git diff --cached --no-textconv --no-ext-diff | gitleaks stdin --no-banner --redact --verbose
); echo "exit: $?"
```
Any non-zero exit is a finding, a failed scan included.
Don't use `gitleaks protect --staged`: the `#enc` textconv makes `age` warn on stderr, which cuts
the scan short while it still reports "no leaks" and exits 0.
`.git/hooks/pre-commit` runs the same scan and blocks a tool-call commit on a finding. Still run
gitleaks yourself before every commit, so a finding reaches the user before the commit fails.
The hook also runs the tests in `agents/.agents/skills/` and `agents/.claude.shared/hooks/` when
either is staged: fix a failure, don't bypass it. Pass `--no-verify` only after the user picked "False positive, commit anyway" below for
that finding. If gitleaks reports a leak, treat it as a hard stop, not a style nit:
ask before doing anything else, even if the match looks like a
false positive.

**If anything turns up**, stop before Phase 3 and ask:

```javascript
AskUserQuestion({
  questions: [{
    question: "Found <specific issue> in <file>. How do you want to proceed?",
    header: "Cleanliness check",
    multiSelect: false,
    options: [
      { label: "Show me", description: "Show the exact line(s) so I can decide" },
      { label: "Commit anyway", description: "It's intentional, proceed with this group" },
      { label: "Skip this group", description: "Leave it uncommitted so it can be fixed" },
      { label: "Quit", description: "Stop the commit workflow" }
    ]
  }]
})
```

A gitleaks finding uses the same tool, but drop "Commit anyway" as the easy default - put
"Show me" first and make the user explicitly confirm it's a false positive, since the cost
of a wrongly-dismissed real secret is much higher than a wrongly-dismissed TODO:

```javascript
AskUserQuestion({
  questions: [{
    question: "gitleaks flagged a possible secret in <file>: <redacted match>. How do you want to proceed?",
    header: "Secret scan",
    multiSelect: false,
    options: [
      { label: "Show me (Recommended)", description: "Show the exact match and surrounding context" },
      { label: "False positive, commit anyway", description: "Confirmed this isn't a real secret" },
      { label: "Skip this group", description: "Leave it uncommitted so it can be fixed" },
      { label: "Quit", description: "Stop the commit workflow" }
    ]
  }]
})
```

Only move a group to Phase 3 once it's clean, or the user has explicitly said to proceed anyway. A clean group needs no mention of this check when presented — only flag groups with findings.

## Phase 3: Present Groups for Review

For each group, show:

```
Group N: <Short description>
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Files:
  - path/to/file1
  - path/to/file2
  - path/to/file3

Reasoning:
<Explain WHY these files were grouped together. Be specific:
 - What feature/fix do they implement together?
 - What relationships exist between them?
 - Why do they belong in one commit vs. separate commits?>

Suggested commit:
<type>(<scope>): <subject>

[optional body explaining WHY]

[Task trailer, see Commit Message Guidelines]
```

**Then use AskUserQuestion** to prompt for action:

```javascript
AskUserQuestion({
  questions: [{
    question: "What would you like to do with this group?",
    header: "Action",
    multiSelect: false,
    options: [
      { label: "Commit", description: "Stage these files and create the commit" },
      { label: "Skip", description: "Skip this group and move to the next" },
      { label: "Show diff", description: "View the actual diff for these files" },
      { label: "Quit", description: "Stop the commit workflow" }
    ]
  }]
})
```

Free text in the dialog is the **Chat** action below.

**Important**: Your reasoning should be detailed enough that if the user disagrees, they understand your logic and can provide meaningful feedback.

## Phase 4: Handle User Actions

### Commit Action

1. Hash the group's files again and compare with Phase 2. If one differs, don't commit: another session may
   have edited it. Re-run Phase 2.5 on the group and present it again
2. Stage the group's new files by explicit path (never `git add -A` or `git add .`)
3. Create commit message following format:
   ```
   type(scope): subject
   
   [optional body]

   [Task trailer, see Commit Message Guidelines]
   ```
4. Commit by path, so files another session has staged stay out:
   `DOTFILES_COMMIT_SKILL=1 git commit -m "$(cat <<'EOF' ... EOF)" -- <files>`. When one file's changes are
   split over groups, that would take the whole file: apply the trimmed patch with `git apply --cached` and
   run the same command without `-- <files>`, only when `git diff --cached --name-only` lists nothing
   outside the group. The variable gets an agent's commit past the pre-commit hook: set it on this command
   only, never with `export`
5. Confirm `git show --stat HEAD` lists exactly the group's files
6. Move to next group

### Skip Action

- Add to skipped list
- Move to next group
- Show skipped groups in final summary

### Show diff Action

When user selects "Show diff":

1. Run `git diff HEAD -- <file>` for each file in the group
2. Display the diff output (showing actual line changes)
3. After showing the diff, present the same group again with AskUserQuestion
4. User can now make an informed decision (Commit/Skip/Quit, or free text)

**Purpose**: Lets the user review the actual code changes before deciding whether to commit the group.

### Chat Action

When the user types free text instead of picking an option:

1. The user will provide feedback, questions, or instructions in natural language
2. They might:
   - Ask questions about the grouping: "Why did you group these together?"
   - Provide different instructions: "Move tmux files to a separate commit"
   - Request splits: "Split into two commits: one for config, one for scripts"
   - Request modifications: "Remove vifmrc from this group" or "Add git/config to this group"
3. Respond to their input:
   - Answer questions about your reasoning
   - If they provide regrouping instructions, parse them and re-analyze
   - Show updated groups with the same format as Phase 3
   - Use AskUserQuestion again for the updated/current groups
4. Continue the conversation until they're ready to Commit/Skip/Quit

### Quit Action

- Show summary of committed and skipped groups
- Exit

## Commit Message Guidelines

### Format

```
type(scope): subject

Optional body explaining WHY (not WHAT)
```

### Types

- `feat`: New feature or functionality
- `fix`: Bug fix
- `docs`: Documentation only
- `style`: Formatting, whitespace (no code change)
- `refactor`: Code restructuring (no behavior change)
- `perf`: Performance improvement
- `test`: Adding or updating tests
- `build`: Build system or external dependencies
- `ci`: CI configuration changes
- `chore`: Maintenance, generated files, other
- `pkg`: Package list changes in `.mate.yaml`

### Scope

- Source directory name: `tmux`, `nvim`, `git`, `work`, etc.
- `mate` for `mate.yaml` or `.mate/*` changes
- `theme` for cross-cutting theme/color changes
- No scope for root repo meta (`README.md`, `install.sh`)

### Subject

- Imperative mood: "add", "fix", "update" (NOT "adds", "fixed", "updating")
- Lowercase
- No trailing period
- Concise (≤50 chars ideal, ≤72 max)

### Body

- Use only when WHY is not obvious from subject
- Short bullet points
- Focus on motivation/reasoning, not what changed (the diff shows that)

### Examples

```
feat(nvim): add dashboard and tree split layout

fix(work): correct jpro status daemon script name

feat(theme): update color palette across all components
- Affects: kitty, tmux, nvim, waybar, rofi

chore(nvim): sync plugin lock file

pkg(git): add gitleaks for secret scanning
```

### Task trailer

A commit made from a task's agent-manager session ends with the trailer `Task: <ref>`, for example
`Task: DOT-WDGZ`. This is a deliberate exception for this repo to the rule in the aven primer and
`trackers.md` that keeps refs out of commits, so a task's commits can be found in the log. The repo is
public: only the ref goes in, never the task's title or text.

The session name starts with the ref. Print it once, before Phase 3:

```bash
name=$(agent-manager sessions --json | jq -r '.[] | select(.self) | .name')
[[ $name =~ ^([a-z][a-z0-9]*-[a-z0-9]{4})(-|$) ]] && aven show "${BASH_REMATCH[1]}" --json | jq -r --arg r "${BASH_REMATCH[1]}" 'select(.status == "active" and (.ref | ascii_downcase) == $r) | "Task: \(.ref)"'
```

No output (no agent-manager, no ref in the name, or no such active task): no trailer.

## Splitting Rules (from AGENTS.md)

**Default**: One commit per source directory

**Exceptions**:
1. Cross-cutting changes (theme, etc.) → ONE commit
2. New source + mate.yaml → ONE commit
3. Generated/import files → SEPARATE commit

**Never** split arbitrarily just to have more commits. Each commit should be a logical, coherent change.

## Safety Checks

Before committing:
1. **Never commit secrets** - run the Phase 2.5 gitleaks scan yourself; the `.git/hooks/pre-commit` hook is only the backstop (see Phase 2.5)
2. **Never commit generated files with real work** - they get separate commits
3. **Never use broad staging** - always explicit paths
4. **Verify scope matches** - scope should be the actual source directory name
5. **Run the Phase 2.5 cleanliness check** - no debug leftovers, unresolved markers, conflict artifacts, or failing verifiers

## Final Summary

After all groups processed, show:

```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Session Summary
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Committed (N):
  - <hash> <message>
  - <hash> <message>

Skipped (N):
  - <files>

Done.
```

## Error Handling

- If `git commit` fails, show the error and ask how to proceed
- If a file can't be staged, show error and skip that group
- If grouping results in 0 groups, report "No changes to commit"
- If the Phase 2.5 check finds an issue, never commit silently - always ask first
- Never pass `--no-verify` to work around a blocked commit; find out why it's blocked instead

## Notes

- You are analyzing changed files in the dotfiles repository only
- Work on the current branch (never switch branches); in a worktree, land on `main` afterwards as SKILL.md describes
- Never use `git commit -a` or `git add -A` or `git add .`
- Show your reasoning clearly so users can understand your grouping decisions
- Be ready to adapt based on user feedback in Edit Grouping
