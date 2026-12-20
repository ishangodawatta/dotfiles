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

# The job runs autopull (autopull/autopull) before committing. Check what it
# needs, with the same PATH the job gets from the plist.
JOB_PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin"
git_version=$(PATH="$JOB_PATH" git --version | sed -E 's/[^0-9]*([0-9]+)\.([0-9]+).*/\1 \2/')
read -r git_major git_minor <<< "$git_version"
if [ "$git_major" -lt 2 ] || { [ "$git_major" -eq 2 ] && [ "$git_minor" -lt 40 ]; }; then
  echo "autopull needs git 2.40 or newer first on the job's PATH ($JOB_PATH);" \
       "found $(PATH="$JOB_PATH" git --version). Install it with: brew install git" >&2
  exit 1
fi
if ! PATH="$JOB_PATH" python3 -c 'import sys; sys.exit(sys.version_info < (3, 8))' 2>/dev/null; then
  echo "autopull needs python3 3.8 or newer on the job's PATH ($JOB_PATH)." >&2
  exit 1
fi
if ! PATH="$JOB_PATH" command -v claude >/dev/null; then
  echo "Note: claude is not on the job's PATH; conflicts will escalate without agents."
fi

mkdir -p "$LOGDIR" "$(dirname "$PLIST")"

sed -e "s#__SCRIPT__#$SCRIPT_DIR/vault-autopush.sh#" \
    -e "s#__HOME__#$HOME#" \
    -e "s#__VAULT__#$VAULT#" \
    -e "s#__LOGDIR__#$LOGDIR#" \
    "$SCRIPT_DIR/launchagents/$LABEL.plist" > "$PLIST"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"

echo "Installed $LABEL (every 15 minutes, and at login)."
echo "Log: $LOGDIR/vault-autopush.log"
echo "Run now: launchctl kickstart gui/$(id -u)/$LABEL"
