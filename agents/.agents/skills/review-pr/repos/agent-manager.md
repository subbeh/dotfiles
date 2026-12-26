# agent-manager

## Build and run

Build into the sandbox, then run every command through `agent-manager.sh` beside
this file, which gives it a home, config and tmux socket of its own:

```sh
go build -o <sandbox>/agent-manager .
bash <skill-dir>/repos/agent-manager.sh <sandbox>
```

`CLAUDE_CONFIG_DIR` stays inherited, so Claude sessions there use the user's
login and live Claude config. Start them in a folder Claude already trusts, such
as the repo's main checkout: a new one asks "Trust this folder?", and accepting
writes to that live config. Pass the task with `--prompt`. A throwaway `HOME` has no other CLI logins, so
another agent CLI asks to sign in.

## Scenarios without a real agent

With `--stub` after the sandbox, `claude` is a fake that rests at its prompt.
Start a manager, then spawn against it:

```sh
bash <skill-dir>/repos/agent-manager.sh <sandbox> --stub serve >><sandbox>/serve.log 2>&1 &
bash <skill-dir>/repos/agent-manager.sh <sandbox> --stub spawn --tool claude --name bravo --directory <sandbox>/home
```

- Set up a state the CLI cannot reach by writing to `<sandbox>/config/state.db`.
- A second `serve` on the same sandbox is refused: stop the first one before it.
- To read frames, run the TUI in an outer tmux with `TMUX_TMPDIR=<sandbox>/sock`,
  as Capturing a TUI frame in `.github/CONTRIBUTING.md` shows.

## Tests

Use `<sandbox>/t` as `TMUX_TMPDIR`, so clean up finds the sockets. The full
`internal/ui` and `internal/execution` packages take 7 to 10 minutes with `-race`.

## Test plan

Cover both keyboard and mouse.
