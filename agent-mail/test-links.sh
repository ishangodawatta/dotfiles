#!/bin/bash
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$SCRIPT_DIR/setup-symlinks.sh"

test_root=$(mktemp -d)
trap 'rm -rf "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

assert_links() {
  local config_dir="$1" file
  for file in README.md http-headers.sh; do
    [[ -L "$config_dir/$file" && -f "$config_dir/$file" ]] || fail "$file is not a working link"
    [[ "$(readlink "$config_dir/$file")" == "$SCRIPT_DIR/agent-mail/$file" ]] || fail "$file has the wrong target"
  done
  [[ -x "$config_dir/http-headers.sh" ]] || fail 'header helper is not executable'
  [[ "$(ls -ld "$config_dir" | cut -c 1-10)" == drwx------ ]] || fail 'configuration directory is not private'
}

# Default setup must leave the mailbox and client configuration alone.
(
  HOME="$test_root/default"
  CONFIG_DIRS=(ghostty)
  link_config_dirs
  [[ ! -e "$HOME/.config/mcp-agent-mail" ]] || fail 'default setup linked Agent Mail'
)
for installer in "$SCRIPT_DIR"/setup-{macos,debian}.sh; do
  grep -Fq '"${INSTALL_AGENT_MAIL:-false}" == true' "$installer" || fail "missing opt-in in $installer"
  if grep -Eq 'register-agy|claude mcp .*agent_mail|INSTALL_AGENT_MAIL=' "$installer"; then
    fail "automatic Agent Mail configuration in $installer"
  fi
done

new_config="$test_root/new machine/config"
link_agent_mail_config "$new_config"
assert_links "$new_config"
[[ ! -e "$new_config/environment.sh" ]] || fail 'linking created credentials'
printf '%s\n' 'PASS: fresh configuration without credentials or vault'

# Preserve machine-owned files and recoverable copies of replaced shared files.
existing_config="$test_root/existing machine/config"
mkdir -p "$existing_config"
printf '%s\n' 'local environment fixture' > "$existing_config/environment.sh"
chmod 600 "$existing_config/environment.sh"
printf '%s\n' 'local launcher fixture' > "$existing_config/launch.sh"
chmod 700 "$existing_config/launch.sh"
printf '%s\n' 'previous guide' > "$existing_config/README.md"
printf '%s\n' 'previous helper' > "$existing_config/http-headers.sh"
link_agent_mail_config "$existing_config"
assert_links "$existing_config"

for attempt in 1 2; do
  [[ "$(cat "$existing_config/environment.sh")" == 'local environment fixture' ]] || fail 'credentials changed'
  [[ "$(ls -l "$existing_config/environment.sh" | cut -c 1-10)" == -rw------- ]] || fail 'credential permissions changed'
  [[ "$(cat "$existing_config/launch.sh")" == 'local launcher fixture' && -x "$existing_config/launch.sh" ]] || fail 'local launcher changed'
  [[ "$(cat "$existing_config/README.md.bak")" == 'previous guide' ]] || fail 'guide backup changed'
  [[ "$(cat "$existing_config/http-headers.sh.bak")" == 'previous helper' ]] || fail 'helper backup changed'
  link_agent_mail_config "$existing_config"
  assert_links "$existing_config"
done
printf '%s\n' 'PASS: existing configuration preserved across repeated linking'

# The targeted CLI mode must not run any general setup or service operations.
link_agent_mail_config() { printf '%s\n' linked > "$test_root/targeted-mode"; }
link_shell_files() { fail 'targeted mode linked unrelated shell files'; }
link_config_dirs() { fail 'targeted mode linked unrelated configuration'; }
_symlinks_standalone_main --agent-mail
[[ "$(cat "$test_root/targeted-mode")" == linked ]] || fail 'targeted mode did not link Agent Mail'
if _symlinks_standalone_main --unknown >/dev/null 2>&1; then
  fail 'unknown option was accepted'
fi
printf '%s\n' 'PASS: targeted mode and option validation'

# Verify http-headers.sh prefers remote-token when present and falls back to environment.sh.
helper="$SCRIPT_DIR/agent-mail/http-headers.sh"
hdr_local="$test_root/headers-local"
mkdir -p "$hdr_local"
printf "HTTP_BEARER_TOKEN='local_tok_123'\n" > "$hdr_local/environment.sh"
[[ "$(AGENT_MAIL_CONFIG_DIR="$hdr_local" "$helper")" == '{"Authorization":"Bearer local_tok_123"}' ]] \
  || fail 'http-headers.sh did not read environment.sh'

printf 'remote_tok_456\r\n' > "$hdr_local/remote-token"
[[ "$(AGENT_MAIL_CONFIG_DIR="$hdr_local" "$helper")" == '{"Authorization":"Bearer remote_tok_456"}' ]] \
  || fail 'http-headers.sh did not prefer remote-token over environment.sh'

hdr_remote_only="$test_root/headers-remote-only"
mkdir -p "$hdr_remote_only"
printf 'remote_only_789\n' > "$hdr_remote_only/remote-token"
[[ "$(AGENT_MAIL_CONFIG_DIR="$hdr_remote_only" "$helper")" == '{"Authorization":"Bearer remote_only_789"}' ]] \
  || fail 'http-headers.sh failed when only remote-token exists'

hdr_bad="$test_root/headers-bad"
mkdir -p "$hdr_bad"
printf 'bad token with spaces\n' > "$hdr_bad/remote-token"
if AGENT_MAIL_CONFIG_DIR="$hdr_bad" "$helper" >/dev/null 2>&1; then
  fail 'http-headers.sh accepted an invalid remote token'
fi
printf '%s\n' 'PASS: http-headers.sh token selection and validation'

# Verify register-agy.sh writes agent_mail with 0600 permissions and preserves other servers.
agy_dir="$test_root/agy-config"
mkdir -p "$agy_dir"
printf '{"mcpServers":{"todoist":{"serverUrl":"https://ai.todoist.net/mcp","disabled":false}}}\n' > "$agy_dir/mcp_config.json"
AGENT_MAIL_CONFIG_DIR="$hdr_local" AGENT_MAIL_HEADERS_HELPER="$helper" AGY_CONFIG_DIR="$agy_dir" \
  "$SCRIPT_DIR/agent-mail/register-agy.sh"
[[ "$(ls -ld "$agy_dir" | cut -c 1-10)" == drwx------ ]] || fail 'agy config dir is not 0700'
[[ "$(ls -l "$agy_dir/mcp_config.json" | cut -c 1-10)" == -rw------- ]] || fail 'agy mcp_config.json is not 0600'
python3 - "$agy_dir/mcp_config.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["mcpServers"]["todoist"]["serverUrl"] == "https://ai.todoist.net/mcp"
am = data["mcpServers"]["agent_mail"]
assert am["serverUrl"] == "http://127.0.0.1:8765/mcp/"
assert am["headers"]["Authorization"] == "Bearer remote_tok_456"
assert am["disabled"] is False
PY
printf '%s\n' 'PASS: register-agy.sh updates mcp_config.json with mode 0600'
