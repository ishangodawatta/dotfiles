#!/bin/bash
# Install autopull on Linux: a systemd user timer per repository that pulls
# every 5 minutes and resolves conflicts with agents (see autopull/autopull).
# Re-running is safe. Escalations appear through the Claude Code SessionStart
# hook in the shared vault settings.json, or with `autopull list`.
#
# Usage: ./setup-autopull.sh [repo-name...]   (default: dotfiles obsidian,
#        each a checkout at ~/src/<name>)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UNIT_DIR="$HOME/.config/systemd/user"
REPOS=("$@")
[ ${#REPOS[@]} -eq 0 ] && REPOS=(dotfiles obsidian)

if [ "$(uname -s)" != "Linux" ]; then
  echo "autopull uses systemd user timers; Linux only." >&2
  exit 1
fi
for name in "${REPOS[@]}"; do
  git -C "$HOME/src/$name" rev-parse --git-dir >/dev/null
done
command -v claude >/dev/null || echo "Note: claude not on PATH; conflicts will escalate without agents."

mkdir -p "$UNIT_DIR" "$HOME/.local/bin"
ln -sfn "$SCRIPT_DIR/autopull/autopull" "$HOME/.local/bin/autopull"
cp "$SCRIPT_DIR/systemd/git-autopull@.service" "$SCRIPT_DIR/systemd/git-autopull@.timer" "$UNIT_DIR/"

# Replace the earlier single-unit version (git-autopull.timer), if present.
if [ -f "$UNIT_DIR/git-autopull.timer" ]; then
  systemctl --user disable --now git-autopull.timer 2>/dev/null || true
  rm -f "$UNIT_DIR/git-autopull.timer" "$UNIT_DIR/git-autopull.service"
fi

systemctl --user daemon-reload
for name in "${REPOS[@]}"; do
  systemctl --user enable --now "git-autopull@$name.timer"
done

echo "autopull installed for: ${REPOS[*]}"
echo "Logs:   journalctl --user -u 'git-autopull@*'"
echo "Status: autopull list"
