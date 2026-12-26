# .files 
(but also, a little bit more)

Stuff might be broken, don't hate the player, hate the game.
Shout out to [Tom Cassar](https://github.com/tcassar/dotfiles) for the configs.

## Setup
Run `./setup-macos.sh` to install essential tools and applications.

## Config files
Copy `.config` files to `~`

### Tools
- Homebrew
- Ghostty
- tmux + tmux plugin manager (press <leader> once installed)
- neovim (don't use brew mirror, it's old)
- starship (prompt)
- a nerd font
- Karabiner (to remap keys)
- Rectangle - import via Rectangle > Settings > Import

## Ghostty recovery on macOS

Run `./setup-ghostty-recovery.sh` to install the bundled recovery command and a
LaunchAgent that captures the layout and exact conversation IDs every 15 seconds
and at login. The macOS setup script also runs this when Ghostty and Node.js are
available. Setup is idempotent and requires Ghostty 1.4+ and Node.js 18+.

In a new shell:

```sh
ghostty-save                      # immediate checkpoint before a planned shutdown
ghostty-restore                   # reopen missing conversations after restarting
ghostty-resurrect status          # check backup age and any errors
```

The restore alias expands to `ghostty-resurrect restore --missing`, which avoids
duplicating conversations that are already running. A new Ghostty shell displays
a reminder when recovery is pending. Recovery is started explicitly; automatic
backups start at login. If macOS requests Automation access to Ghostty, allow it
for this recovery workflow and check `ghostty-resurrect status` afterwards.

Claude Code does not keep its transcript open, so a `SessionStart` hook in the
shared vault `settings.json` runs `ghostty-resurrect claude-hook` to record which
conversation each Claude process is running. The hook command is a no-op on
hosts without `~/.local/bin/ghostty-resurrect`. Claude sessions started before
the hook was installed are not recorded and block automatic backups until they
are exited and resumed once.

If captures fail with `AppleEvent handler failed (-10000)`, the running Ghostty
predates its installed update and lacks the `pid`/`tty` scripting properties;
quit and reopen Ghostty after taking note of open conversations.

The patched dependency is vendored in
[`vendor/ghostty-resurrect`](vendor/ghostty-resurrect/README.md), including its MIT
licence and tests, so another machine receives the tested implementation without
depending on an uncommitted neighbouring checkout or the unfixed npm release.
The shared symlink helper installs `~/.local/bin/ghostty-resurrect`. The launch
template is [`launchagents/local.ghostty-resurrect.plist`](launchagents/local.ghostty-resurrect.plist).

Only the current checkpoint and small current status files are maintained in
`~/.config/ghostty-resurrect/`; these stay local and are not committed. Partial or
uncertain captures preserve the previous checkpoint. A new boot or Ghostty
instance cannot replace unrecovered conversations. Explicitly run `ghostty-save`
to accept a deliberately fresh layout instead. Intentional pane closures settle
for 60 seconds before automatic replacement.

Ghostty's native window restoration is disabled to avoid duplicate empty windows.
The recovery command restores conversations and directories, not running commands
or process memory; local jobs stop at shutdown. Split geometry is approximate.
A newly opened session can be newer than the last periodic capture, so take an
explicit checkpoint before a planned shutdown. See the bundled README for the
full behaviour and validation boundaries.

To stop scheduling backups, run
`launchctl bootout gui/$(id -u)/local.ghostty-resurrect` and remove
`~/Library/LaunchAgents/local.ghostty-resurrect.plist`. Restore
`window-save-state = always` in the Ghostty config if returning to native layout
restoration. Existing local snapshots are left available.

## Local model storage

Model weights live under `~/src/models`, and each tool is pointed there through
its own location setting rather than through symlinks:

| Tool | Setting | Location |
|---|---|---|
| Hugging Face (`hf`, `huggingface_hub`) and llama.cpp `-hf` | `HF_HUB_CACHE` in [`.zprofile`](.zprofile) | `~/src/models/huggingface/hub` |
| Ollama server | `OLLAMA_MODELS` in [`launchagents/local.ollama.plist`](launchagents/local.ollama.plist) | `~/src/models/ollama` |
| zvec-grep local embeddings | `ZVEC_GREP_MODEL_CACHE` in [`.zprofile`](.zprofile) | `~/src/models/zvec-grep` |
| Files fetched by hand | `hf download <repo> --local-dir ~/src/models/<org>/<repo>` | `~/src/models/<org>/<repo>` |

- Leave `LLAMA_CACHE` unset: llama.cpp gives it precedence over `HF_HUB_CACHE`,
  which would put `-hf` downloads in a second cache.
- `brew services` rewrites its Ollama plist from the formula on every start,
  dropping added variables, so [`setup-ollama.sh`](setup-ollama.sh) stops that
  service and runs `ollama serve` from the `local.ollama` LaunchAgent instead,
  keeping the formula's flash-attention and q8_0 KV-cache settings. Re-run it
  after reinstalling Ollama; the log is `~/Library/Logs/ollama.log`.
- Shells and agents started before the `.zprofile` change still use
  `~/.cache/huggingface/hub` until restarted.

## Vault auto-push on macOS

`vault-autopush.sh` commits and pushes the Obsidian vault (`~/src/obsidian`)
every 15 minutes and at login, so other machines see new notes without a manual
commit. The XPS reads the pushed vault for the chears-agent context copy.
Install or reinstall with `./setup-vault-autopush.sh`; the template is
[`launchagents/local.vault-autopush.plist`](launchagents/local.vault-autopush.plist).

- It first runs [autopull](#automatic-pulls-with-conflict-resolution)
  on the vault, which merges other machines' pushes underneath the uncommitted
  notes (agents resolve conflicts), then commits and pushes. The commit is
  always on top of upstream; it never rebases or force-pushes.
- While autopull waits for you on a conflict, nothing is committed or pushed.
  The shared Claude Code `SessionStart` hook reports it, or run `autopull list`.
- If the push is refused because another machine pushed meanwhile, the
  auto-commit is undone (soft reset, files untouched) and the next run merges
  and retries. Unpushed auto-sync commits left by older versions of the script
  are undone the same way; other local commits are left alone and reported.
- While a merge or rebase is in progress, it does nothing.
- `setup-vault-autopush.sh` refuses to install unless git 2.40 or newer and
  python3 3.8 or newer are on the job's `PATH` (`~/.local/bin`, Homebrew,
  then the system); `brew install git` if Apple's git is older.
- iCloud placeholders (`*.icloud`) are never committed.
- Log: `~/Library/Logs/vault-autopush.log` (trimmed to the last 500 lines).

**Full Disk Access (vault in iCloud Drive).** macOS refuses background jobs
access to iCloud Drive, and a job cannot show the permission prompt; the log
then shows `fatal: Unable to read current working directory: Operation not
permitted`. So the job does not start `/bin/bash` directly but a small launcher,
[`launchagents/vault-autopush-launcher.c`](launchagents/vault-autopush-launcher.c),
which runs `vault-autopush.sh` as its child; macOS attributes the job's file
access, including git, autopull and claude, to the launcher. Setup compiles it
(needs the Xcode command line tools), signs it ad hoc and installs it as
`~/.local/libexec/vault-autopush-launcher`, then waits for the first run. On
"Operation not permitted" it opens the settings pane and prints the path:

1. System Settings > Privacy & Security > Full Disk Access > **+**.
2. Press Cmd-Shift-G, paste `~/.local/libexec/vault-autopush-launcher`, Open.
3. `launchctl kickstart gui/$(id -u)/local.vault-autopush` and check the log.

This is needed once per Mac. The grant is tied to the exact build: setup
replaces the installed launcher only when a fresh build differs (a change to
the C file or to the dotfiles path), and then the grant must be given again.
The launcher only ever runs the script path compiled into it, but anything that
can edit `vault-autopush.sh` gets the same access; that is the user's own
account, as with Terminal.

## Shared Git hooks

`git-hooks/` holds hooks that run in every repository once
`core.hooksPath` points at it (the setup scripts offer this, or run
`git config --global core.hooksPath ~/src/dotfiles/git-hooks`). They apply to
commits from any agent and from you.

- `commit-msg`: Conventional Commit prefix (`feat`, `fix`, `chore`, `refactor`,
  `docs`, `style`, `test`, `perf`, `build`, `ci`) and a subject of 50 characters
  or fewer. Merge, revert and fixup subjects are exempt.
- `pre-commit`: runs `gitleaks` on the staged changes when it is installed.

AI attribution is turned off in the agents' own settings (`attribution` in the
shared Claude Code settings), not by a hook.

Every hook name is a link to `git-hooks/_dispatch`, which runs the global check
and then the repository's own hook in `.git/hooks/` (Git LFS, the pre-commit
framework), because setting `core.hooksPath` otherwise stops those running.

Per-repository switches:

- `git config hooks.conventional false`: skip the prefix and length check,
  for repositories with another convention.
- `git config hooks.global false`: skip all global checks; the repository's
  own hooks still run.

Limits:

- A repository with its own `core.hooksPath` (husky, for example) does not run
  these hooks.
- `pre-commit install` refuses to run while `core.hooksPath` is set. Use
  `GIT_CONFIG_GLOBAL=/dev/null pre-commit install`; the hook it installs is
  still called through the dispatcher.

Run the tests with `./git-hooks/test-hooks.sh`.

## Agent Stop hook

`agent-hooks/stop-check` runs when a Claude Code, Codex, or Antigravity CLI (`agy`) agent finishes a
turn. If the session left loose ends, it blocks the stop once and lists them so
the agent finishes or explains them:

- files the agent edited this session that are still uncommitted;
- commits made this session that are not pushed;
- new files in `~/Downloads` since the session started whose name appears in
  the session.

Other people's changes and your own downloads are not reported. Each item is
reported once per session, the hook never blocks twice in a row, and any error
lets the agent stop. Switches: `AGENT_STOP_CHECK_DISABLE=1`,
`AGENT_STOP_CHECK_DOWNLOADS=0`.

Claude Code calls it from the shared vault `settings.json` (a no-op until
dotfiles is cloned at `~/src/dotfiles`). For Codex, add the same command as a
`Stop` hook in `~/.codex/hooks.json`; Codex asks to trust changed hooks on the
next run. Antigravity CLI (`agy`) calls it with `--agent agy` via
`agent-hooks/agy-hooks.json`, linked to `~/.gemini/config/hooks.json` by
`setup-symlinks.sh`. Tests: `python3 agent-hooks/test_stop_check.py`.

## Agent session-start context

`agent-hooks/session-start-context` runs when a Claude Code, Codex, or
Antigravity CLI (`agy`) session
starts. It lists up to eight open specs for the current repository from the
vault (`projects/specs/<repo>-*.md`; a worktree uses its main repository's
name), with specs matching the branch's ticket key first, then in-progress,
blocked, planning and stub. Completed, abandoned and done specs are left out.
With `--agent codex` or `--agent agy` it also points at the project's memory
index, which Claude
Code loads by itself. It emits nothing (or `{}` for `agy`) when nothing matches,
and any error fails open. Switch: `AGENT_SESSION_CONTEXT_DISABLE=1`.

Claude Code calls it from the shared vault `settings.json`; for Codex add it as
a `SessionStart` hook in `~/.codex/hooks.json` with `--agent codex`; for `agy`
it is wired via `agent-hooks/agy-hooks.json` linked to
`~/.gemini/config/hooks.json`. Tests:
`python3 agent-hooks/test_session_start_context.py`.

## Automatic pulls with conflict resolution

`autopull/autopull` keeps checkouts under `~/src` up to date unattended. On the
Mac the vault job runs it (see above); on Linux
`./setup-autopull.sh [repo...]` (default `dotfiles obsidian`) links it to
`~/.local/bin/autopull` and enables a systemd user timer per repository
(`systemd/git-autopull@.timer`, every 5 minutes). Each run:

1. Fetches; stops if the checkout already contains upstream.
2. Snapshots uncommitted work (tracked edits and untracked, non-ignored files)
   as a commit with a temporary index, without touching the checkout.
3. Merges in memory (`git merge-tree`). A clean merge that passes the
   automatic checks is applied with no agent involved.
4. Otherwise a resolver (`claude -p`, editing only a worktree under
   `~/.local/state/autopull/work/`) merges, the automatic checks run, and an
   independent read-only reviewer checks the result. A rejection gets one
   retry with the reviewer's findings; a second rejection, a resolver that
   declines, or failed checks escalate.
5. Applies by moving the branch to upstream and writing the merged files, so
   local work stays uncommitted on top (staged changes come back unstaged).
   The pre-apply state is kept as `refs/autopull/backup/<time>`.

Automatic checks: no conflict markers; JSON, Python and Markdown front matter
that parsed on either side still parse; no file both sides keep is deleted; no
local or upstream change dropped by a deletion; no file under half the size of
both sides. It never commits to your branch, rebases or pushes. Local commits
that are not on upstream escalate without agents.

Escalations are records under `~/.local/state/autopull/escalations/`. The
shared Claude Code `SessionStart` hook runs `autopull hook` (and `agy` runs
`autopull hook --agent agy` via `agent-hooks/agy-hooks.json`), which shows a
line when something waits and tells the session, so the agent raises it in its
first reply. To act yourself: `autopull list`, `autopull show N`, `autopull apply N`
(applies the record's worktree as it stands, after the checks, so edit it
first to choose what to keep) and `autopull discard N` (you will resolve it by
hand). A record is not retried until upstream or your copies of the files
upstream changed are different; edits to other files merge on top when it is
applied, so they neither restart the agents nor block `apply`. A record is
superseded automatically if the situation resolves itself.

Agents run with hooks and MCP servers off, a tool allowlist without `push`,
`reset`, `commit` or `stash`, and caps on turns, time and spend
(`AUTOPULL_BUDGET_USD`, default 5 per agent run). `AUTOPULL_MODEL` picks the
model (default `opus`); `AUTOPULL_DISABLE=1` turns autopull off. Logs:
`journalctl --user -u 'git-autopull@*'`. Tests (stubbed agents, no model
calls): `python3 autopull/test_autopull.py` and
`python3 autopull/test_vault_autopush.py`. Needs git 2.40 or newer and Python
3.8 or newer.

## AI tooling (Claude Code, OpenAI Codex, Google Antigravity)

Both Claude Code and Codex CLI are configured via an Obsidian vault at `~/src/obsidian/projects/agents/`. The setup scripts symlink the vault contents into `~/.claude/`, `~/.codex/`, and `~/.agents/` so all AI config (instructions, settings, skills, per-project memory) lives in one private location instead of being committed to this repo.

The macOS and Debian setup scripts also offer to install zvec-grep (`zg`) globally via npm, requiring Node.js 22 or newer, and configure its Codex and Claude Code integrations after the agent configuration is linked. Their Git global excludes setup includes `.zvec-grep/` to keep local search indexes out of commits.

All three scripts can register Todoist's hosted MCP server (`https://ai.todoist.net/mcp`) with Claude Code at user scope: macOS and Debian prompt for it, Windows does it whenever the `claude` CLI is present. The registration lives in `~/.claude.json` and the OAuth grant is stored locally, neither of which syncs between machines, so after setup run `/mcp` inside Claude Code once per machine to sign in. Both `setup-macos.sh` (`brew install --cask antigravity-cli`) and `setup-debian.sh` (`https://antigravity.google/cli/install.sh`) offer to install Google Antigravity CLI (`agy`) and register the shared MCP servers in `~/.gemini/config/mcp_config.json` (`zvec_grep`, `todoist`, `agent_mail`, plus `cua-driver` on macOS); sign in to Todoist from inside `agy`. `agent-mail/register-agy.sh` writes `agent_mail`'s bearer header into mode-`0600` `mcp_config.json` via `http-headers.sh` without exposing the token on the command line.

The macOS and Debian scripts can install [MCP Agent Mail](https://github.com/Dicklesworthstone/mcp_agent_mail_rust), a local coordination server for coding agents, on `127.0.0.1:8765`. It downloads a pinned release and verifies its minisign-signed checksums itself rather than running the upstream installer, which fails on macOS and rewrites every agent config it finds. Debian installs `minisign` from apt for the check. Each machine gets its own bearer token in `~/.config/mcp-agent-mail/environment.sh` (mode `0600`, generated from [`agent-mail/environment.sh.in`](agent-mail/environment.sh.in)). The `com.agent-mail` LaunchAgent (macOS) or `agent-mail.service` systemd user unit (Debian) reads that file, and [`agent-mail/http-headers.sh`](agent-mail/http-headers.sh) prefers `~/.config/mcp-agent-mail/remote-token` when present (for machines tunnelling `127.0.0.1:8765` to a shared mailbox) before falling back to `environment.sh`, so neither this repo nor the vault holds any token. Claude Code is registered with the helper as its `headersHelper`, and the vault-shared Codex config points `http_headers_helper` at the same script through `$HOME`.

The shared [Agent Mail guide](agent-mail/README.md) and authentication helper are
linked into `~/.config/mcp-agent-mail/` by `setup-symlinks.sh`, including on
machines where the service is already installed. After pulling dotfiles, run
`./setup-symlinks.sh --agent-mail` to refresh just those files. The local
`environment.sh`, service launcher and mailbox data are left in place.

### Bootstrap on a new machine

```
./setup-macos.sh /path/to/existing/obsidian/vault   # or ./setup-debian.sh
```

On Windows, run the dedicated agent configuration script after syncing the vault:

```powershell
.\setup-claude-code.ps1 "C:\path\to\obsidian\vault"
```

The scripts are idempotent — re-run any time to refresh symlinks.

### Vault layout

```
agents/
├── AGENTS.md             ← global instructions (linked to ~/.claude/CLAUDE.md, ~/.codex/AGENTS.md and ~/.gemini/config/AGENTS.md)
├── settings.json         ← Claude Code settings (linked to ~/.claude/settings.json)
├── codex-config.toml     ← Codex CLI config (linked to ~/.codex/config.toml)
├── plugins.txt           ← Claude Code plugin manifest (read by setup script on install)
├── bin/                  ← shared helper scripts (linked to ~/.agents/bin)
│   └── agent-notify
├── skills/               ← linked to ~/.claude/skills and ~/.agents/skills
│   ├── vault-claude-memory/
│   ├── clean-worktree/
│   └── ... (one dir per skill, each with SKILL.md)
└── <project>/            ← per-project state for Claude Code
    └── memory/           ← memory dir (linked to ~/.claude/projects/<key>/memory/)
```

### How the symlinks are wired

The setup scripts handle two layers of linking:

1. **Global config.** Claude configuration is linked into `~/.claude/`, Codex configuration into `~/.codex/`, shared helper scripts into `~/.agents/bin`, and the shared skill catalogue into both `~/.claude/skills` and the cross-agent `~/.agents/skills` location.
2. **Per-project memory.** A loop walks every immediate subdirectory of `agents/` and, for any subdir that contains a `memory/` child, creates a symlink to it under `~/.claude/projects/<key>/memory`. The `<key>` defaults to `-Users-<user>-src-<project>` (matching a git repo at `~/src/<project>/`), but if the vault subdir contains a `.project-root` file, its content is read as the actual project root and the key is derived from that — used for non-git projects like Drive folders. The path may be written `~`-relative or with `$HOME`; both are expanded before the key is derived, and a plain absolute path still works.

Per-project instructions are not vaulted. They live as a committed `AGENTS.md` at the repo root, alongside the code they describe, for every agent to read.

The loop skips `skills/` and dotdirs, and skips `src/` unless it carries a `.project-root` (otherwise the convention would resolve it to `~/src/src`). Adding a new vaulted project = create `agents/<newproject>/memory/` and re-run setup. No script edits required.

### Shared skill compatibility

- Keep shared `SKILL.md` frontmatter agent-neutral: use only `name` and `description`.
- Put Claude-only invocation visibility in `agents/settings.json` under `skillOverrides`.
- Put Codex-only invocation policy in each skill's `agents/openai.yaml`.
- Claude's `/skills` menu writes project-local overrides. Those higher-precedence settings can intentionally make one project's behaviour differ from the synced global default.

### Adding a new project

**Manual:** create the directory structure and re-run setup.

```bash
mkdir -p ~/src/obsidian/projects/agents/<repo>/memory
./setup-macos.sh /path/to/existing/obsidian/vault
```

**Skill:** use `vault-claude-memory` from inside the repo.

```bash
cd ~/src/<repo>
claude
# In the session: "/vault-claude-memory" or "vault this repo's memory"
```

The skill handles six cases automatically: already-vaulted no-op, fresh init, adopt existing vault content, migrate existing local memory, refuse on conflicting symlink, refuse on collision. See `agents/skills/vault-claude-memory/SKILL.md` for the decision table.

### Project naming convention

**Git repos under `~/src/`:** the vault subdir name MUST match the repo basename. The auto-discovery loop computes `~/.claude/projects/-Users-<user>-src-<name>/` as the destination key by convention. No extra files needed.

**Non-git projects (e.g. Drive folders):** the vault subdir name is the cwd basename. The `vault-claude-memory` skill writes a `.project-root` file alongside `memory/` containing the actual project root, so the setup script can derive the correct destination key on a fresh machine. The skill records it `~`-relative, so one vault serves hosts with different usernames and cross-OS sync needs no manual edit.

### Per-project state: Claude vs Codex

- **Claude Code:** memory lives in the vault as `agents/<project>/memory/`, wired by symlink. Instructions come from the repo's own `AGENTS.md`.
- **Codex CLI:** nothing per-project lives in the vault. Codex per-project state lives inside the repo itself as `.codex/config.toml` and `AGENTS.md` at the repo root, walked by Codex from repo root → cwd. The vault only hosts Codex's *global* config (`AGENTS.md`, `codex-config.toml`).

This asymmetry exists because Codex auto-writes per-project trust entries into its global config, while Claude maintains a separate per-project memory directory that is worth syncing across machines. Per-repo instructions are the one thing both tools read from the same place: the repo root.

### Failure modes

**Renaming the vault root silently breaks everything.** Every symlink under `~/.claude/`, `~/.codex/`, and `~/.agents/` becomes a dead pointer. Active sessions keep working from cached state, masking the breakage until next session start. The setup scripts run a broken-symlink check at the top of the linking phase and warn loudly. Recovery: re-run setup. The scripts are idempotent and will replace stale symlinks.

**Vault not mounted at setup time.** If `~/src/obsidian/projects/agents/` doesn't exist when you run setup (iCloud not yet synced, Syncthing paused, external drive unmounted), the script skips the linking phase entirely. Re-run setup once the vault is available.

**Codex auto-writes can pollute vaulted config.** Codex CLI writes back to `~/.codex/config.toml` (symlinked to `agents/codex-config.toml`) when you `cd` into a new project — adding `[projects."<path>"] trust_level = "trusted"` entries. These appear in the vaulted file. That is by design and intended; the file accumulates entries over time. There is an open OpenAI issue (openai/codex#15433) asking for trust state to be separable from global config.

**Existing local Codex config is not a blocker.** If `~/.codex/config.toml` already exists as a regular file when setup runs, the setup scripts back it up to `~/.codex/config.toml.bak` and then link `agents/codex-config.toml` in its place. If Codex or a manual edit later replaces the symlink with a real file, copy any wanted changes into the vaulted config and rerun setup to restore the symlink.

### Cross-machine sync

- The vault itself is synced by Obsidian / your sync provider of choice.
- The setup scripts must be re-run on each new machine to create the symlinks. The vault content is the source; symlinks are per-machine wiring.
- If a project's `memory/` already exists in the vault (synced from another machine), the auto-discovery loop adopts it without modification.

### Related references

- Claude Code memory docs: <https://code.claude.com/docs/en/memory>
- Open feature request to make memory project-local: anthropics/claude-code#25947
- Open feature request for configurable memory layout: anthropics/claude-code#28276
- Open Codex issue on separating trust state: openai/codex#15433
