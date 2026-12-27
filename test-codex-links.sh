#!/bin/bash
set -eu
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/setup-symlinks.sh"
sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT
export HOME="$sandbox"
vault="$HOME/src/obsidian/projects/agents"
mkdir -p "$vault/skills" "$HOME/.codex"
touch "$vault/AGENTS.md" "$vault/codex-config.toml" "$HOME/.codex/keep-local-config"
echo local > "$HOME/.codex/config.toml"
link_agent_config
link_agent_config
[[ ! -L "$HOME/.codex/config.toml" && $(cat "$HOME/.codex/config.toml") == local ]]
[[ "$HOME/.codex/AGENTS.md" -ef "$vault/AGENTS.md" ]]
[[ "$HOME/.agents/skills" -ef "$vault/skills" ]]
rm "$HOME/.codex/keep-local-config"
link_agent_config
[[ "$HOME/.codex/config.toml" -ef "$vault/codex-config.toml" ]]
[[ $(cat "$HOME/.codex/config.toml.bak") == local ]]
