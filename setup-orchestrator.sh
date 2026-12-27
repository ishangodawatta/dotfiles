#!/usr/bin/env bash
set -euo pipefail

host="$HOME/.ao/host/current/resources/daemon/ao"
if [[ ! -x "$host" ]]; then
  installer=$(mktemp)
  trap 'rm -f "$installer"' EXIT
  revision=d3eb90a81d179d9814e5ad280face59c8a16aed4
  digest=10866bf7dbd4fcfedc5ae0f1581d00a4c10274c2e5cb54f0dcb8d08ae940478f
  curl -fsSL "https://raw.githubusercontent.com/OrchestratorInc/agent-orchestrator/$revision/scripts/setup-self-hosted.sh" -o "$installer"
  printf '%s  %s\n' "$digest" "$installer" | sha256sum -c -
  bash "$installer" --install-only
fi

"$host" version
if ! systemctl --user is-active --quiet agent-orchestrator-serve.service; then
  "$host" service install
fi
"$host" service status
