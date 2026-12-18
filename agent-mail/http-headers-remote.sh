#!/bin/sh
# Header helper for a client that reaches another machine's Agent Mail server
# through an SSH tunnel. Reads that server's bearer token from a private file
# kept only on this machine (mode 0600, never tracked).
set -eu
set +x

token_file="${AGENT_MAIL_REMOTE_TOKEN_FILE:-$HOME/.config/mcp-agent-mail/remote-token}"

if [ ! -r "$token_file" ]; then
    printf '%s\n' "Agent Mail remote token file is missing: $token_file" >&2
    exit 1
fi

token=$(tr -d '\r\n' <"$token_file")

case "$token" in
    ''|*[!A-Za-z0-9._~+/=-]*)
        printf '%s\n' 'Agent Mail remote token is missing or invalid.' >&2
        exit 1
        ;;
esac

printf '{"Authorization":"Bearer %s"}\n' "$token"
