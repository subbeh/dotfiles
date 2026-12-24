# Lifecycle scripts

`<order>-<name>.sh#<frequency>#<timing>[#tmpl][#profile:<name>]` — frequency
is `once`, `onchange`, `always`, `daily`, `weekly`, `monthly`, or omitted (manual
only); timing is `before` (default) or `after`. Order bands mirror `profile.d`:
`00` daemons/system, `50` installs, `60`–`70` plugin updates, `90` anything
interactive. Scripts must be idempotent — `once` can be replayed with
`mate scripts run` — and must not prompt for input.

```bash
#!/usr/bin/env bash
# description: Install/update foo plugins

set -euo pipefail

command -v foo &>/dev/null || exit 0
foo update
```
