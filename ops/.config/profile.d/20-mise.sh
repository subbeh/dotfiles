#!/bin/sh

# For shells that don't run `mise activate`, such as agent-manager's SSH connections
prepend_path "$XDG_DATA_HOME/mise/shims"

export PATH
