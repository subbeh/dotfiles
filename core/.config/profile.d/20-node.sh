#!/bin/sh

export NODE_NO_WARNINGS=1
export NODE_REPL_HISTORY="$XDG_DATA_HOME"/node_repl_history

export NPM_CONFIG_PREFIX="$XDG_DATA_HOME/npm"
prepend_path "$NPM_CONFIG_PREFIX/bin"
export PATH
