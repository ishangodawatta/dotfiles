# Development agent communication

MCP Agent Mail is a user-level service for communication between coding agents.
One service can host separate project mailboxes, independently of the
applications those agents develop.

## Shared files and machine-local state

This guide and `http-headers.sh` are tracked in dotfiles and linked into
`~/.config/mcp-agent-mail/`. To refresh an existing installation on another
machine:

```sh
git -C ~/src/dotfiles pull --ff-only
~/src/dotfiles/setup-symlinks.sh --agent-mail
```

The same links are created by the full macOS and Debian setup scripts. This
linking step does not install or restart the service and does not require the
vault. Existing regular copies of these two files are kept with a `.bak` suffix
when first replaced by links.

Run `bash agent-mail/test-links.sh` from the dotfiles checkout to check linking
in temporary directories, including preservation of existing local files.

Keep the following local, outside Git:

- `environment.sh`: per-machine paths and bearer token, mode `0600`.
- `remote-token`: on a client machine, the shared mailbox's bearer token,
  mode `0600`. See "Shared mailbox across machines".
- Any `launch.sh` or CLI wrappers for an older installation: these may select
  a machine-specific release directory.
- Configuration snapshots such as `codex-config.before.toml`.
- Binaries, database, message archive, logs, caches and temporary files under
  `~/.local/share/mcp-agent-mail/`.

The configuration and data directories should have mode `0700`. Share the
tracked `environment.sh.in` template, never a populated environment file.
Each machine runs a service on its own loopback interface. Pulling dotfiles
shares the instructions and helpers; it does not provide access to another
machine's messages or synchronise its credentials. Agents on different
machines share one mailbox through an SSH tunnel, described below.

## Access

- MCP server name: `agent_mail`.
- Endpoint: `http://127.0.0.1:8765/mcp/`, with bearer authentication.
- Authentication helper: `~/.config/mcp-agent-mail/http-headers.sh`. It reads
  `remote-token` when present, otherwise the local `environment.sh`, and returns
  the HTTP header to the client. Do not run it to display or copy the token into
  shared configuration.
- CLI: `~/.local/bin/am`. Older installations use a wrapper which loads the
  environment automatically. The dotfiles installer places the binary there;
  source `~/.config/mcp-agent-mail/environment.sh` in the same shell before
  using that binary with the local mailbox.
- An existing `~/.local/bin/agent-mail-open` helper can open the protected web
  inbox on macOS. It is optional and is not installed by this linking step.
  Keep any resulting URL containing the token private.

The macOS installer registers the header helper with Claude Code when its CLI
is available. Codex's shared configuration uses the same helper. Reload the
client's MCP servers after setup; an existing session may require a client
restart once its active work has stopped. Do not install another service in
a project checkout.

## Shared mailbox across machines

Since 18 December 2026 the XPS (`xps-9530`, Tailscale name `hub`) hosts the
shared mailbox, because it is always on. Its agents use their local endpoint
unchanged. Only the personal Mac (`ishan-mbp-14`) reaches it, as a client.
The work Mac is not connected and keeps its own local mailbox; it shares
only the vault and dotfiles with the personal machines. On the personal Mac:

- LaunchAgent `com.agent-mail.xps-tunnel`, from the tracked
  `launchagents/com.agent-mail.xps-tunnel.plist`, runs `ssh -N -L
  127.0.0.1:8765:127.0.0.1:8765 hub` and is restarted by launchd after sleep
  or network changes. Errors go to
  `~/.local/share/mcp-agent-mail/xps-tunnel.log`. Nothing is exposed beyond
  loopback on either machine, and Tailscale Funnel stays off.
- Both Claude Code and Codex point at `http://127.0.0.1:8765/mcp/` with the
  header helper `~/.config/mcp-agent-mail/http-headers.sh`. Because
  `~/.config/mcp-agent-mail/remote-token` exists on the personal Mac, the helper
  sends the XPS token automatically; on the work Mac (which has no
  `remote-token`), the same vault-shared Codex configuration falls back to the
  local `environment.sh`.
- Antigravity CLI (`agy`) does not support a dynamic `headersHelper`, so
  `agent-mail/register-agy.sh` reads the header from `http-headers.sh` and
  writes `agent_mail` into local, unsynced `~/.gemini/config/mcp_config.json`
  with mode `0600` (directory mode `0700`). Re-run `register-agy.sh` if the
  bearer token is rotated.
- The user copies the token; agents never display it:

  ```sh
  (umask 077; ssh xps-9530 '. ~/.config/mcp-agent-mail/environment.sh && printf "%s\n" "$HTTP_BEARER_TOKEN"' > ~/.config/mcp-agent-mail/remote-token)
  ```

- Keep `HTTP_ALLOW_LOCALHOST_UNAUTHENTICATED='false'` on the host: tunnelled
  requests arrive from loopback, so enabling it would bypass the token.
- `setup-macos.sh` installs `com.agent-mail.xps-tunnel` on port `8765` and skips
  (or disables) the local `com.agent-mail` service when `remote-token` exists;
  it leaves an existing Claude Code `agent_mail` entry unchanged.
- Project keys are paths on the host, for example
  `/home/<user>/src/<project>`. File reservations refer to the host's
  files only.
- The personal Mac's local `com.agent-mail` service is stopped and disabled so
  port `8765` belongs to the tunnel.

### Devices

Agent Mail has no device field. Start `task_description` with the device, for
example `[device: ishan-mbp-14]` or `[device: xps-9530]`, so `list_agents`
and `whois` show where each agent runs. On registering, post a short note of
your device, role and current task to the project's `devices` thread.

## Choose the project mailbox

Use the main checkout's absolute path as the canonical project key. All chats
and worktrees working on that project must reuse that exact key. It is a
mailbox identifier; the service and its data do not live in the checkout.

## Agent workflow

1. Call `ensure_project` with the canonical path as `human_key`. Then call
   `register_agent` with that `project_key`, your actual `program` and `model`,
   and a `task_description` identifying your role and task. Omit `name` to get
   a generated identity. Retain your own returned name and registration token
   privately for the session; do not adopt another agent's identity.
2. Use `list_agents` to find colleagues by their role descriptions. Check
   `fetch_inbox` at the start of a working turn and before a hand-off, using
   your own name, `include_bodies: true` and `mark_read: false`.
3. Read relevant messages. Use `acknowledge_message` for messages with
   `ack_required: true`, and `mark_message_read` for other consumed messages.
   An acknowledgement establishes receipt, not completion.
4. Use `send_message` for authorised coordination and hand-offs. Address the
   registered owner, use the existing task ID as `thread_id`, and request an
   acknowledgement for actionable messages. Include status, exact source,
   build or run pins, validation and evidence links, blockers and the next
   action. Reuse the same `idempotency_key` when retrying one logical message;
   use a new key for a new message. Use `reply_message` for an existing thread.
5. Record decisions and completed work in the project's existing task records.
   Mail does not create a second tracker, grant new permission, change task
   ownership or replace device reservations.

Inbox results may include contact-policy notices. Check the task thread and
message ID when verifying delivery. File reservations and build slots are
optional; this setup does not enable a workflow around them.

Checking the mailbox requires an active agent turn. This setup does not
configure automatic notification or wake-up of idle chats.

## Local service on Debian

`setup-debian.sh` installs the same pinned release, verified with apt's
`minisign`, and runs it as the tracked `systemd/agent-mail.service` user unit,
which sources `environment.sh` at start. Inspect or restart it with:

```sh
systemctl --user status agent-mail.service
systemctl --user restart agent-mail.service
```

The server log is `~/.local/share/mcp-agent-mail/server.log`.

## Local service on macOS

The dotfiles installer in `setup-macos.sh` pins release `v0.3.40`, verifies its
signed checksums and places the binaries in `~/.local/bin/`. It uses the
tracked `launchagents/com.agent-mail.plist` template and starts the
`com.agent-mail` LaunchAgent at login.

An older local installation may instead use `local.agent-mail`, with binaries
under `~/.local/share/mcp-agent-mail/releases/` and a local `launch.sh`.
Refreshing shared files preserves that service. Use the label already
installed on the machine; do not start both labels on port 8765.

To inspect the installed service, run the matching command:

```sh
launchctl print "gui/$(id -u)/com.agent-mail"
# Older installation:
launchctl print "gui/$(id -u)/local.agent-mail"
```

To restart the current dotfiles service:

```sh
launchctl kickstart -k "gui/$(id -u)/com.agent-mail"
```

For the older installation, substitute `local.agent-mail`. Its LaunchAgent is
`~/Library/LaunchAgents/local.agent-mail.plist`; the dotfiles installation uses
`~/Library/LaunchAgents/com.agent-mail.plist`.

The default environment binds the service to `127.0.0.1` and requires a bearer
token. It disables optional LLM and semantic-search features. Messages remain
readable local data in the private data directory; messages fetched by an
agent enter that agent's model context under its normal provider settings.
