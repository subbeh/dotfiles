#!/usr/bin/env python3
"""Wait until one of your open PRs in the current GitHub repo changes.

Usage: tasks_prs_watch.py [--once]

Run it from the repo. It polls every 60 seconds and exits after the first pass
that finds something, printing one line per change:

  #<n> NOW WATCHED | MERGED | CLOSED
  #<n> COMMENT by <who> [rating=<n>/5] <url>
  #<n> REVIEW <state> by <who> <url>
  #<n> THREAD by <who> on <path> <url>      an unresolved review thread
  #<n> CI FAILED <check> at <sha>
  #<n> GREEN at <sha>[ (draft)]             every check passed
  #<n> CONFLICT at <sha> | BEHIND at <sha>  against the base branch
  #<n> APPROVED | CHANGES_REQUESTED at <sha>

Each line is printed once: what was reported is kept per repo in
~/.local/state/tasks-prs-watch. The first run in a repo takes the feedback
already there as read. Comment text is never printed, as it is untrusted.
--once does a single pass. Exit 1: GitHub failed five times in a row.
"""

import hashlib
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

BAD = {"FAILURE", "ERROR", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE"}
# Bot comments that never need action.
NOISE = ("audit-codequality: side-effects", "Claude Code is working", "### Reviewing PR #", "Quality Gate passed")
# shortcut: only the newest 30 comments and reviews, 50 threads and 100 checks count, page them if a PR outgrows that
QUERY = """query($q: String!) { viewer { login } search(type: ISSUE, first: 50, query: $q) { nodes { ... on PullRequest {
number createdAt isDraft mergeable mergeStateStatus reviewDecision headRefOid
comments(last: 30) { nodes { author { login } updatedAt url body } }
reviews(last: 30) { nodes { author { login } state submittedAt url } }
reviewThreads(last: 50) { nodes { isResolved comments(last: 10) { nodes { author { login } updatedAt url path } } } }
commits(last: 1) { nodes { commit { statusCheckRollup { state contexts(first: 100) { nodes {
  ... on CheckRun { name conclusion } ... on StatusContext { context state } } } } } } }
} } } }"""


def gh(*args):
    r = subprocess.run(["gh", *args], capture_output=True, text=True, timeout=60)
    if r.returncode:
        raise RuntimeError((r.stderr or r.stdout).strip()[:200])
    return r.stdout


def who(node):
    return (node["author"] or {}).get("login", "ghost")


def feedback(pr, me):
    """Yield (key, line, time) for each comment, review and open thread comment."""
    for c in pr["comments"]["nodes"]:
        body = c["body"]
        # Nighthawk posts its review as the user, so that one still counts.
        if any(n in body for n in NOISE) or (who(c) == me and "nighthawk-run-detail" not in body):
            continue
        rating = re.search(r"Rating:\s*(\d/5)", body)
        # Bots edit a comment in place: a review counts again on a new rating, any other comment on new text.
        text = rating[1] if rating else hashlib.sha256(body.encode()).hexdigest()[:12]
        line = f"COMMENT by {who(c)}{f' rating={rating[1]}' if rating else ''} {c['url']}"
        yield f"{c['url']} {text}", line, c["updatedAt"]
    for r in pr["reviews"]["nodes"]:
        if who(r) != me and r["submittedAt"]:
            yield f"{r['url']} {r['state']}", f"REVIEW {r['state']} by {who(r)} {r['url']}", r["submittedAt"]
    for t in pr["reviewThreads"]["nodes"]:
        for c in [] if t["isResolved"] else t["comments"]["nodes"]:
            if who(c) != me:
                line = f"THREAD by {who(c)} on {c['path']} {c['url']}"
                yield f"{c['url']} {c['updatedAt']}", line, c["updatedAt"]


def conditions(pr):
    """Yield the line for each state the PR is in now."""
    at = f"at {pr['headRefOid'][:9]}"
    rollup = pr["commits"]["nodes"][0]["commit"]["statusCheckRollup"] or {}
    for c in (rollup.get("contexts") or {}).get("nodes", []):
        if (c.get("conclusion") or c.get("state")) in BAD:
            yield f"CI FAILED {c.get('name') or c.get('context')} {at}"
    if rollup.get("state") == "SUCCESS":
        yield f"GREEN {at}{' (draft)' if pr['isDraft'] else ''}"
    if pr["mergeable"] == "CONFLICTING":
        yield f"CONFLICT {at}"
    if pr["mergeStateStatus"] == "BEHIND":
        yield f"BEHIND {at}"
    if pr["reviewDecision"] in ("APPROVED", "CHANGES_REQUESTED"):
        yield f"{pr['reviewDecision']} {at}"


def fetch(repo):
    """Return your login and your open PRs in the repo."""
    query = f"q=repo:{repo} is:pr is:open author:@me"
    data = json.loads(gh("api", "graphql", "-f", f"query={QUERY}", "-f", query))["data"]
    return data["viewer"]["login"], data["search"]["nodes"]


def poll(repo, state):
    """Run one pass. Returns the new state and the lines to print."""
    me, prs = fetch(repo)
    first = state is None
    state = state or {"open": [], "seen": []}
    seen, out, now = set(state["seen"]), [], set()
    for pr in prs:
        n = pr["number"]
        now.add(n)
        if n not in state["open"]:
            out.append(f"#{n} NOW WATCHED")
        for key, line, _ in feedback(pr, me):
            if key not in seen and not first:
                out.append(f"#{n} {line}")
            seen.add(key)
        for line in conditions(pr):
            if f"#{n} {line}" not in seen:
                out.append(f"#{n} {line}")
            seen.add(f"#{n} {line}")
    for n in sorted(set(state["open"]) - now):
        was = json.loads(gh("pr", "view", str(n), "-R", repo, "--json", "state"))["state"]
        if was == "OPEN":  # the search index lags
            now.add(n)
        else:
            out.append(f"#{n} {was}")
    return {"open": sorted(now), "seen": sorted(seen)}, out


def main(argv):
    repo = gh("repo", "view", "--json", "nameWithOwner", "-q", ".nameWithOwner").strip()
    home = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
    file = home / "tasks-prs-watch" / f"{repo.replace('/', '-')}.json"
    file.parent.mkdir(parents=True, exist_ok=True)
    fails = 0
    while True:
        try:
            state, out = poll(repo, json.loads(file.read_text()) if file.exists() else None)
        except (RuntimeError, subprocess.TimeoutExpired, json.JSONDecodeError) as e:
            fails += 1
            if fails == 5 or "--once" in argv:
                print(f"WATCH ERROR: {e}", flush=True)
                return 1
        else:
            fails = 0
            for line in out:
                print(line, flush=True)
            tmp = file.with_suffix(".tmp")
            tmp.write_text(json.dumps(state))
            tmp.replace(file)
            if out or "--once" in argv:
                return 0
        time.sleep(60)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
