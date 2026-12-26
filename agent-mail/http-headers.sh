#!/bin/sh
set -eu
set +x

config_dir="${AGENT_MAIL_CONFIG_DIR:-$HOME/.config/mcp-agent-mail}"
remote_token_file="${AGENT_MAIL_REMOTE_TOKEN_FILE:-$config_dir/remote-token}"

if [ -e "$remote_token_file" ]; then
    if [ ! -r "$remote_token_file" ]; then
        printf '%s\n' "Agent Mail remote token file is not readable: $remote_token_file" >&2
        exit 1
    fi
    HTTP_BEARER_TOKEN=$(tr -d '\r\n' <"$remote_token_file")
else
    . "$config_dir/environment.sh"
fi

case "${HTTP_BEARER_TOKEN:-}" in
    ''|*[!A-Za-z0-9._~+/=-]*)
        printf '%s\n' 'Agent Mail bearer token is missing or invalid.' >&2
        exit 1
        ;;
esac

printf '{"Authorization":"Bearer %s"}\n' "$HTTP_BEARER_TOKEN"
