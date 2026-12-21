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

# The job starts a small launcher rather than /bin/bash, so that Full Disk
# Access (needed for a vault in iCloud Drive) can go to that one program; see
# launchagents/vault-autopush-launcher.c. The installed copy is replaced only
# when the build differs, because a new build loses the macOS grant.
# -Wl,-S drops the debug map, which records the temporary build path and
# would otherwise make every build differ.
LAUNCHER="$HOME/.local/libexec/vault-autopush-launcher"
SCRIPT="$SCRIPT_DIR/vault-autopush.sh"
case "$SCRIPT" in
  *[\"\\]*) echo "Cannot build the launcher for a path containing \" or \\: $SCRIPT" >&2; exit 1 ;;
esac
if ! command -v cc >/dev/null || ! cc --version >/dev/null 2>&1; then
  echo "Building the launcher needs a C compiler. Install one with: xcode-select --install" >&2
  exit 1
fi
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
cc -O2 -Wall -Wextra -Werror -Wl,-S \
   -DVAULT_AUTOPUSH_SCRIPT="\"$SCRIPT\"" \
   -o "$build_dir/vault-autopush-launcher" \
   "$SCRIPT_DIR/launchagents/vault-autopush-launcher.c"
codesign --force --sign - --identifier "$LABEL" "$build_dir/vault-autopush-launcher"
if cmp -s "$build_dir/vault-autopush-launcher" "$LAUNCHER"; then
  launcher_new=0
else
  mkdir -p "$(dirname "$LAUNCHER")"
  install -m 0755 "$build_dir/vault-autopush-launcher" "$LAUNCHER"
  launcher_new=1
fi

sed -e "s#__LAUNCHER__#$LAUNCHER#" \
    -e "s#__HOME__#$HOME#" \
    -e "s#__VAULT__#$VAULT#" \
    -e "s#__LOGDIR__#$LOGDIR#" \
    "$SCRIPT_DIR/launchagents/$LABEL.plist" > "$PLIST"

# Note where the log ends, so the check below reads only this run's lines.
LOG="$LOGDIR/vault-autopush.log"
log_start=$(wc -c < "$LOG" 2>/dev/null || echo 0)
log_start=${log_start//[[:space:]]/}

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"

echo "Installed $LABEL (every 15 minutes, and at login)."
if [ "$launcher_new" -eq 1 ]; then
  echo "Installed a new launcher build: $LAUNCHER"
fi
echo "Log: $LOG"

# The job runs at load. Wait for that first run and report whether macOS let
# it into the vault. A fresh job counts its runs from zero, so "runs = 1" and
# not running means the first run has finished, however quickly.
job="gui/$(id -u)/$LABEL"
info=""
for _ in $(seq 1 60); do
  sleep 2
  info=$(launchctl print "$job" 2>/dev/null) || continue
  case "$info" in
    *"state = running"*) continue ;;
  esac
  case "$info" in
    *"runs = "[1-9]*) break ;;
  esac
done
case "$info" in
  *"state = running"*)
    echo "The first run is still going (agents may be resolving a conflict); see the log."
    exit 0 ;;
  *"runs = "[1-9]*) ;;
  *)
    echo "The job did not start within 2 minutes. Check: launchctl print $job" >&2
    exit 1 ;;
esac

# This run's log lines. If the script trimmed the log meanwhile, the offset no
# longer applies; fall back to the last lines.
log_now=$(wc -c < "$LOG" 2>/dev/null || echo 0)
log_now=${log_now//[[:space:]]/}
if [ "$log_now" -ge "$log_start" ]; then
  run_log=$(tail -c +"$((log_start + 1))" "$LOG" 2>/dev/null || true)
else
  run_log=$(tail -n 5 "$LOG" 2>/dev/null || true)
fi

exit_code=$(printf '%s\n' "$info" | sed -n 's/^[[:space:]]*last exit code = //p' | head -n 1)
if [ "$exit_code" = "0" ]; then
  echo "First run succeeded. It logs only when it commits, pushes or waits; see the log."
elif printf '%s\n' "$run_log" | grep -q 'Operation not permitted'; then
  cat <<EOF

macOS refused the job access to the vault. Give the launcher Full Disk Access:
  System Settings > Privacy & Security > Full Disk Access > +
  then press Cmd-Shift-G, paste the path below and choose Open:
  $LAUNCHER
Then run: launchctl kickstart $job
EOF
  open "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles" 2>/dev/null || true
  exit 1
else
  echo "The first run failed (exit code ${exit_code:-unknown}). Its log lines:" >&2
  printf '%s\n' "${run_log:-(none)}" >&2
  exit 1
fi
