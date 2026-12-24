#!/bin/bash
# Run the Homebrew Ollama server from our own LaunchAgent, so that its model
# store is ~/src/models/ollama (OLLAMA_MODELS). `brew services` regenerates its
# plist from the formula on every start, which drops any added environment
# variable, so it is stopped here and this job replaces it. Re-running replaces
# the job.
#
# Usage: ./setup-ollama.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LABEL="local.ollama"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
MODELS="$HOME/src/models/ollama"

if [ ! -x /opt/homebrew/opt/ollama/bin/ollama ]; then
  echo "Ollama is not installed. Install it with: brew install ollama" >&2
  exit 1
fi

mkdir -p "$MODELS" "$HOME/Library/Logs" "$(dirname "$PLIST")"

if brew services list 2>/dev/null | grep -q '^ollama .*started'; then
  brew services stop ollama
fi

sed -e "s#__HOME__#$HOME#g" "$SCRIPT_DIR/launchagents/$LABEL.plist" > "$PLIST"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"

for _ in $(seq 1 30); do
  /opt/homebrew/opt/ollama/bin/ollama list >/dev/null 2>&1 && break
  sleep 1
done
echo "Installed $LABEL; models: $MODELS"
/opt/homebrew/opt/ollama/bin/ollama list
