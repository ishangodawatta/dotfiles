#!/bin/bash
# Commit and push the Obsidian vault if anything changed.
#
# Run every 15 minutes by launchd (launchagents/local.vault-autopush.plist,
# installed by setup-vault-autopush.sh) so other machines, including the
# chears-agent context copy on the XPS, see notes soon after they are written.
#
# Order: bring the checkout up to date with autopull first (it merges other
# machines' pushes underneath the uncommitted notes, with agents resolving
# conflicts), then commit, then push. The commit is therefore always on top of
# upstream. If the push is refused because another machine pushed meanwhile,
# the auto-commit is undone (soft reset, files untouched) and the next run
# goes through autopull again. While autopull is waiting for the user on a
# conflict, nothing is committed or pushed; see `autopull list`.
#
# Safe to run by hand. It does nothing while a merge or rebase is in progress
# and never force-pushes.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VAULT="${VAULT_DIR:-$HOME/src/obsidian}"
LOG="${VAULT_AUTOPUSH_LOG:-$HOME/Library/Logs/vault-autopush.log}"
LOCK="${TMPDIR:-/tmp}/vault-autopush.lock"
AUTOPULL="${AUTOPULL_BIN:-$SCRIPT_DIR/autopull/autopull}"
AUTO_SUBJECT="chore: auto-sync vault"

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

# iCloud can leave conflict copies such as "main 2" among git's refs, and one
# bad ref makes every fetch fail. Git never allows a space in a ref name, so
# any such file is stray. Keep a copy outside the vault, then remove it.
STRAY_DIR="${VAULT_STRAY_DIR:-$HOME/.local/state/vault-autopush/stray-refs}"
while IFS= read -r -d '' stray; do
    kept="$STRAY_DIR/$(date '+%Y%m%d-%H%M%S')/${stray#"$gitdir"/}"
    if mkdir -p "$(dirname "$kept")" && cp -p "$stray" "$kept" \
        && cmp -s "$stray" "$kept" && rm "$stray"; then
        log "moved stray ref file '${stray#"$gitdir"/}' to $kept"
    else
        log "error: could not move stray ref file '$stray'"
    fi
done < <(find "$gitdir/refs" -type f -name '* *' -print0)

branch=$(git rev-parse --abbrev-ref HEAD)
upstream="origin/$branch"
if ! git fetch -q origin >> "$LOG" 2>&1; then
    log "error: fetch failed; next run retries"
    exit 1
fi

# Earlier versions of this script could leave unpushed auto-sync commits behind
# when upstream moved. Turn those back into uncommitted work so autopull can
# merge them; any other local commit is left alone and autopull reports it.
if ! git merge-base --is-ancestor "$upstream" HEAD; then
    ahead=$(git log --format=%s "$upstream..HEAD")
    if [ -n "$ahead" ] && ! printf '%s\n' "$ahead" | grep -qv "^$AUTO_SUBJECT ("; then
        git reset -q --soft "$(git merge-base HEAD "$upstream")"
        log "undid $(printf '%s\n' "$ahead" | wc -l | tr -d ' ') unpushed auto-sync commit(s) so they can be merged"
    fi
fi

if [ -x "$AUTOPULL" ]; then
    "$AUTOPULL" run "$VAULT" >> "$LOG" 2>&1 || log "error: autopull failed (see lines above)"
else
    log "error: autopull not found at $AUTOPULL"
fi

if ! git merge-base --is-ancestor "$upstream" HEAD; then
    log "not up to date with $upstream (autopull list shows anything waiting); not committing"
    exit 0
fi

# iCloud placeholders for files not downloaded on this Mac are not notes.
git add -A -- . ':(exclude)*.icloud' ':(exclude).*.icloud' >> "$LOG" 2>&1

committed=""
if ! git diff --cached --quiet; then
    count=$(git diff --cached --name-only | wc -l | tr -d ' ')
    if git commit -q -m "$AUTO_SUBJECT ($count files)" >> "$LOG" 2>&1; then
        committed=$(git rev-parse HEAD)
        log "committed $count files"
    else
        log "error: commit failed"
        exit 1
    fi
fi

if [ -n "$(git rev-list "$upstream..HEAD" 2>/dev/null)" ]; then
    if git push -q origin "$branch" >> "$LOG" 2>&1; then
        log "pushed $(git rev-parse --short HEAD)"
    else
        if [ -n "$committed" ] && [ "$(git rev-parse HEAD)" = "$committed" ]; then
            git reset -q --soft HEAD~1
            log "error: push refused; auto-commit undone, next run merges and retries"
        else
            log "error: push failed; next run retries"
        fi
        exit 1
    fi
fi
