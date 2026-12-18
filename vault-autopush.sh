#!/bin/bash
# Commit and push the Obsidian vault if anything changed.
#
# Run every 15 minutes by launchd (launchagents/local.vault-autopush.plist,
# installed by setup-vault-autopush.sh) so other machines, including the
# chears-agent context copy on the XPS, see notes soon after they are written.
#
# Safe to run by hand. It does nothing while a merge or rebase is in progress,
# never force-pushes, and leaves a local commit in place if the pull or push
# fails; the next run retries.

set -uo pipefail

VAULT="${VAULT_DIR:-$HOME/src/obsidian}"
LOG="${VAULT_AUTOPUSH_LOG:-$HOME/Library/Logs/vault-autopush.log}"
LOCK="${TMPDIR:-/tmp}/vault-autopush.lock"

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG"; }

# Keep the log short: the last 500 lines are enough to diagnose a failure.
trim_log() {
    [ -f "$LOG" ] || return 0
    local lines
    lines=$(wc -l < "$LOG")
    if [ "$lines" -gt 1000 ]; then
        tail -n 500 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
    fi
}

mkdir -p "$(dirname "$LOG")"
trap trim_log EXIT

# One run at a time; a slow push must not overlap the next run.
if ! mkdir "$LOCK" 2>/dev/null; then
    log "skip: another run holds $LOCK"
    exit 0
fi
trap 'rmdir "$LOCK"; trim_log' EXIT

cd "$VAULT" || { log "error: vault not found at $VAULT"; exit 1; }

gitdir=$(git rev-parse --git-dir 2>>"$LOG") || { log "error: cannot read git repository at $VAULT (see line above)"; exit 1; }
for marker in MERGE_HEAD rebase-merge rebase-apply CHERRY_PICK_HEAD; do
    if [ -e "$gitdir/$marker" ]; then
        log "skip: $marker in progress; resolve it by hand"
        exit 0
    fi
done

# iCloud placeholders for files not downloaded on this Mac are not notes.
git add -A -- . ':(exclude)*.icloud' ':(exclude).*.icloud' >> "$LOG" 2>&1

if ! git diff --cached --quiet; then
    count=$(git diff --cached --name-only | wc -l | tr -d ' ')
    if git commit -q -m "chore: auto-sync vault ($count files)" >> "$LOG" 2>&1; then
        log "committed $count files"
    else
        log "error: commit failed"
        exit 1
    fi
fi

branch=$(git rev-parse --abbrev-ref HEAD)
if ! git pull -q --rebase origin "$branch" >> "$LOG" 2>&1; then
    git rebase --abort >> "$LOG" 2>&1
    log "error: pull --rebase failed (conflict?); local commits kept, resolve by hand"
    exit 1
fi

if [ -n "$(git rev-list "origin/$branch..HEAD" 2>/dev/null)" ]; then
    if git push -q origin "$branch" >> "$LOG" 2>&1; then
        log "pushed $(git rev-parse --short HEAD)"
    else
        log "error: push failed; next run retries"
        exit 1
    fi
fi
