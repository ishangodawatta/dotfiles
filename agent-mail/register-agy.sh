#!/bin/sh
# Register or update the local Agent Mail MCP server (127.0.0.1:8765) in
# Antigravity CLI's ~/.gemini/config/mcp_config.json without printing the token
# or passing it on a command line.
#
# Reads the Authorization header from http-headers.sh (which prefers
# remote-token when present, otherwise environment.sh) and writes
# mcp_config.json with mode 0600 inside a mode 0700 directory.
set -eu
set +x

config_dir="${AGENT_MAIL_CONFIG_DIR:-$HOME/.config/mcp-agent-mail}"
helper="${AGENT_MAIL_HEADERS_HELPER:-$config_dir/http-headers.sh}"
agy_dir="${AGY_CONFIG_DIR:-$HOME/.gemini/config}"
agy_mcp="$agy_dir/mcp_config.json"
url="${AGENT_MAIL_URL:-http://127.0.0.1:8765/mcp/}"

if [ ! -x "$helper" ]; then
    printf '%s\n' "Agent Mail header helper is missing or not executable: $helper" >&2
    exit 1
fi

(umask 077; mkdir -p "$agy_dir")
chmod 700 "$agy_dir"

AGENT_MAIL_CONFIG_DIR="$config_dir" "$helper" | python3 -c '
import json
import os
import sys
import tempfile

mcp_path, url = sys.argv[1], sys.argv[2]
headers = json.load(sys.stdin)
if not isinstance(headers, dict) or not headers.get("Authorization"):
    sys.stderr.write("Agent Mail header helper returned no Authorization header.\n")
    sys.exit(1)

data = {}
if os.path.exists(mcp_path):
    with open(mcp_path, "r", encoding="utf-8") as fh:
        raw = fh.read().strip()
        if raw:
            data = json.loads(raw)
if not isinstance(data, dict):
    data = {}

servers = data.setdefault("mcpServers", {})
if not isinstance(servers, dict):
    servers = {}
    data["mcpServers"] = servers

servers["agent_mail"] = {
    "serverUrl": url,
    "headers": headers,
    "disabled": False,
}

parent = os.path.dirname(mcp_path)
fd, tmp_path = tempfile.mkstemp(prefix=".mcp_config.", dir=parent)
try:
    os.chmod(fd, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=2, sort_keys=True)
        fh.write("\n")
    os.replace(tmp_path, mcp_path)
    os.chmod(mcp_path, 0o600)
except Exception:
    try:
        os.unlink(tmp_path)
    except OSError:
        pass
    raise
' "$agy_mcp" "$url"
