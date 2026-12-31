#!/bin/sh

# Personal accounts share this dir; ccswap switches them: `ccswap add` once per account, then `ccswap switch`
export CLAUDE_CONFIG_DIR="$HOME/.claude.personal"
export CLAUDE_CODE_ENABLE_FUNCTION_HOOKS=1

# Ponytail's rules only for subagents that write or review code; the others have their own reply format
export PONYTAIL_SUBAGENT_MATCHER='^(claude|general-purpose|factory-(spec|builder|reviewer))$'
