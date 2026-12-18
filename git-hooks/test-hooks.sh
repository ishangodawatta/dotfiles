#!/usr/bin/env bash
# Tests for the global Git hooks. Runs in throwaway repositories under a
# temporary directory, with an isolated global config, and removes them after.
#   ./git-hooks/test-hooks.sh

set -u

HOOKS_DIR=$(cd "$(dirname "$0")" && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/git-hooks-test.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# Isolate from the user's real Git config.
export GIT_CONFIG_GLOBAL="$WORK/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.name test
git config --global user.email test@example.invalid
git config --global init.defaultBranch main
git config --global core.hooksPath "$HOOKS_DIR"
git config --global core.excludesFile /dev/null

pass=0
failed=0
check() { # check <description> <expected: ok|fail> <command...>
    local desc=$1 expect=$2
    shift 2
    if "$@" >"$WORK/out" 2>&1; then got=ok; else got=fail; fi
    if [ "$got" = "$expect" ]; then
        pass=$((pass + 1))
    else
        failed=$((failed + 1))
        printf 'FAIL: %s (expected %s, got %s)\n' "$desc" "$expect" "$got"
        sed 's/^/    /' "$WORK/out"
    fi
}

new_repo() {
    rm -rf "$WORK/repo"
    git init -q "$WORK/repo"
    cd "$WORK/repo" || exit 1
}

commit() { echo "$RANDOM" >>file && git add file && git commit -q -m "$@"; }

# --- commit-msg
new_repo
check "conventional subject" ok commit "fix: Handle empty trace"
check "scoped, breaking subject" ok commit "feat(cli)!: Drop old flag"
check "missing prefix" fail commit "Update readme"
check "unknown prefix" fail commit "feature: Add thing"
check "subject over 50 chars" fail commit "docs: This subject line is far too long to be accepted"
check "subject exactly 50 chars" ok commit "docs: Subject that is exactly fifty characters ok."
check "merge subject exempt" ok commit "Merge branch 'topic'"
check "fixup subject exempt" ok commit "fixup! fix: Handle empty trace"
git config hooks.conventional false
check "prefix opt-out" ok commit "Update readme"
git config hooks.global false
check "all global checks off" ok commit "update stuff that is far too long for the subject limit"

# --- hand-over to the repository's own hooks
new_repo
cat >.git/hooks/pre-commit <<'EOF'
#!/bin/sh
echo local-pre-commit-ran >"$(git rev-parse --git-dir)/marker"
exit 0
EOF
chmod +x .git/hooks/pre-commit
check "local pre-commit hook runs" ok sh -c 'echo a >f && git add f && git commit -q -m "fix: Thing" && test -f .git/marker'
printf '#!/bin/sh\nexit 1\n' >.git/hooks/pre-commit
check "local pre-commit failure still blocks" fail sh -c 'echo b >>f && git add f && git commit -q -m "fix: Thing"'
rm .git/hooks/pre-commit
cat >.git/hooks/post-commit <<'EOF'
#!/bin/sh
echo ran >"$(git rev-parse --git-common-dir)/post-marker"
EOF
chmod +x .git/hooks/post-commit
check "local hook without a global check runs" ok sh -c 'echo c >>f && git add f && git commit -q -m "fix: Thing" && test -f .git/post-marker'
cat >.git/hooks/pre-push <<'EOF'
#!/bin/sh
cat >"$(git rev-parse --git-dir)/push-stdin"
EOF
chmod +x .git/hooks/pre-push
git init -q --bare "$WORK/remote.git"
git remote add origin "$WORK/remote.git"
check "pre-push receives stdin" ok sh -c 'git push -q origin main 2>/dev/null && grep -q refs/heads/main .git/push-stdin'
git worktree add -q "$WORK/wt" -b wt 2>/dev/null
check "worktree uses common hooks" ok sh -c 'cd "$0" && rm -f "$1/post-marker" && echo d >>f && git add f && git commit -q -m "fix: Thing" && test -f "$1/post-marker"' "$WORK/wt" "$WORK/repo/.git"

printf '%d passed, %d failed\n' "$pass" "$failed"
[ "$failed" -eq 0 ]
