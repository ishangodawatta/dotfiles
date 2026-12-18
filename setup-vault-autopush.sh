#!/bin/bash
# Install the launchd job that commits and pushes the Obsidian vault every
# 15 minutes (vault-autopush.sh). Re-running replaces the job.
#
# Usage: ./setup-vault-autopush.sh [vault-dir]   (default: ~/src/obsidian)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VAULT="${1:-$HOME/src/obsidian}"
LABEL="local.vault-autopush"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOGDIR="$HOME/Library/Logs"

git -C "$VAULT" rev-parse --git-dir >/dev/null
mkdir -p "$LOGDIR" "$(dirname "$PLIST")"

sed -e "s#__SCRIPT__#$SCRIPT_DIR/vault-autopush.sh#" \
    -e "s#__VAULT__#$VAULT#" \
    -e "s#__LOGDIR__#$LOGDIR#" \
    "$SCRIPT_DIR/launchagents/$LABEL.plist" > "$PLIST"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"

echo "Installed $LABEL (every 15 minutes, and at login)."
echo "Log: $LOGDIR/vault-autopush.log"
echo "Run now: launchctl kickstart gui/$(id -u)/$LABEL"
