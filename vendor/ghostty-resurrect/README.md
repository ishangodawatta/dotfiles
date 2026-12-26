# ghostty-resurrect

Save Ghostty windows, tabs, working directories and exact Codex or Claude Code conversation IDs, then reopen them after a restart.

This local version is based on [redareda9/ghostty-resurrect](https://github.com/redareda9/ghostty-resurrect), revision a568557c72ffcd47afb1f935fb4179c4b97f7493. It replaces the original directory/title/timestamp guesses with process and open-transcript evidence, and adds protected automatic backups. The upstream npm release does not contain these changes.

## Work Codex compatibility

The Work Codex 0.172.0 build was observed to fail capture with `expected one open main conversation, found 0; previous backup retained`. Its terminal client uses a shared server without holding the main transcript open; local metadata uses source `vscode` and paginated history. This **may be specific to the Work build**. It has not been reproduced or validated against public Codex, and does not establish that the conversation itself is missing.

Shared-server clients use an explicitly configured conversation ID in the terminal title, resolved uniquely in read-only local SQLite and checked against the transcript metadata. Work Codex can append a second UUID to the rollout filename; the first UUID must still match the conversation ID in its metadata. Storage location, schema, filename format and displayed ID are implementation details, not stable API guarantees. Empty or unidentifiable Codex conversations still block capture and retain the previous backup. Recheck the actual distribution and build before changing session matching; do not assume public CLI behaviour applies to Work Codex.

Configure the title in each relevant Codex home, merging into the existing section:

```toml
[tui]
terminal_title = ["app-name", "thread-id", "thread-name", "project-name"]
```

Already-open clients require the same selection through `/title`. Keep `app-name` first and `thread-id` second, and do not override the terminal title in Ghostty. This build truncates the ID to 29 characters plus `...`; ambiguous prefixes are rejected. Capture checks the title, PID, TTY and override again before saving. Duplicate-restore detection uses these verified live IDs too. Changing the title selection later can stop automatic backups, so check `ghostty-resurrect status` after doing so.

The shared-server integration has been checked with live capture, automatic backup and a missing-only restore dry run. A real quit/restart/resume test for this integration remains unperformed; public Codex compatibility remains unverified. Recovery checkpoints and machine-specific session history stay outside version control.

## Requirements

- macOS, Ghostty 1.4 or newer, Node.js 18 or newer.
- Automation permission for the invoking terminal or background service to control Ghostty.
- Codex or Claude Code available in the shell used by Ghostty.

There are no npm dependencies. Install this checkout by linking its executable into your PATH; keep the adjacent lib directory with it. The dotfiles integration supplies the executable link and a LaunchAgent.

## Usage

```sh
ghostty-resurrect backup                 # explicit checkpoint before a planned shutdown
ghostty-resurrect status                 # check the last backup and any recovery warning
ghostty-resurrect restore --missing      # reopen saved conversations that are not running
```

Register `ghostty-resurrect claude-hook` as a Claude Code `SessionStart` hook (all sources) so Claude conversations can be identified; see below.

Other commands are `show [name]`, `list`, `backup [name]`, `restore [name]` and `restore [name] --dry-run`. An ordinary restore refuses to duplicate a live conversation. The missing-only option also skips saved shell panes whose original terminal still exists.

An explicit `backup` accepts the current layout as the new checkpoint, including intentionally closed panes. Run it when you deliberately want to discard an older recovery layout. Named backups remain until you remove them.

## Exact conversation matching

Ghostty supplies each pane's foreground PID and TTY. The process tree handles launcher wrappers and app-server children. An agent's open main transcript supplies the exact conversation ID; shared-server Codex clients use the validated ID title described above. Codex sub-agent transcripts are excluded. Resumed and forked main conversations can be older than the running process. Several conversations can share a directory or descriptive title without being confused.

Codex restores into the project directory recorded in its transcript, which can differ from a stale shell-reported directory. Custom session stores are retained.

Claude Code appends to its transcript without holding it open, so lsof rarely sees it. The `claude-hook` command reads the `SessionStart` hook JSON on stdin, finds the nearest Claude ancestor process and records its PID, start time, conversation ID, transcript path and directory in `claude/<pid>.json` within the backup store. It prints nothing, because Claude adds hook output to the conversation, and always exits 0. Capture accepts a record only while that PID is a running Claude process with the same start time, read with the C locale because launchd and interactive shells format `ps` times differently. Records for exited processes are pruned on the next hook run. A conversation resumed from another directory keeps writing to its original project folder although the hook reports the current one, so capture locates the transcript by conversation ID and rejects duplicates. A Claude conversation with no transcript yet has nothing to resume and is saved as a shell in its directory. A `claude attach` client only views a background session hosted by the Claude daemon, which does not survive a restart, so its pane is saved as a shell in its directory too. Claude sessions started before the hook was installed have no record and block automatic capture until resumed once.

No timestamp or descriptive-title matching is used. A missing record or transcript evidence, disagreeing identity evidence, a process race or an ambiguous identity makes the capture fail and preserves the previous backup. The two title reads are not atomic, and a deliberately forged matching title cannot be distinguished from Codex output.

A successful restore verifies that the saved conversation IDs are open again. If startup is incomplete, it reports that fact and keeps the previous checkpoint protected; fix any prompts in the new panes and retry `restore --missing`.

## Automatic backup policy

Invoke `auto-backup` every 15 seconds from a LaunchAgent. It does not launch Ghostty when the app is closed.

- New or unchanged layouts are saved immediately when captured.
- Removing panes must remain stable for 60 seconds before replacing the checkpoint. This protects against windows closing one by one during shutdown.
- Losing all agent conversations never replaces a checkpoint containing agents automatically.
- A different Mac boot or Ghostty process cannot overwrite unrecovered conversations. Restore them or explicitly run `backup` to accept a fresh layout.
- Partially completed restores stay protected until the required conversations are running.

A newly opened session can be newer than the last scheduled capture. Run `backup` before a planned shutdown for an immediate checkpoint. Automatic backups do not guarantee preservation of changes made after the last successful capture.

Snapshots and the small current status files live in `~/.config/ghostty-resurrect/`, outside version control. The directory is private (0700), files are private (0600), writes use fsync plus atomic replacement, and macOS lockf serialises writers. Runtime status is replaced rather than accumulated as an unbounded log. `GHOSTTY_RESURRECT_DIR` selects an isolated backup store for testing. Legacy snapshots with guessed conversation identities are rejected.

## Recovery boundaries

Restoration reopens conversations and directories. It does not preserve running commands, process memory, unsaved editor buffers or terminal scrollback. Local jobs stop when the Mac shuts down. Remote jobs need their own persistence, such as tmux on the remote host.

Split panes are recreated as a left-to-right chain; nested geometry and window position/size are not preserved. Selected tabs are restored. Ghostty's own window-save-state can create additional empty windows alongside restored ones; the dotfiles setup disables that overlapping restoration.

Codex recovery was checked against live sessions and a stopped disposable conversation. Claude capture through the hook was verified against two live Claude Code 2.1.323 sessions, including one resumed from a different directory. A live restore of a closed disposable Claude conversation reopened it with `claude --resume` and verified it alongside two running conversations.

## Validation

```sh
npm test
```

The dependency-free Node tests cover native binaries, launcher trees, multiple sessions in one directory, old resumed sessions, sub-agents, uncertain identities, Claude hook records (PID reuse, resumed transcripts, empty conversations, locale-independent start times), interrupted writes, private file modes, shutdown transitions, new boots, incomplete restores and duplicate prevention. Shared-server coverage includes real temporary SQLite stores, title collisions and changes, mixed shell/Claude/Codex layouts, suffixed rollout filenames and duplicate detection without open transcripts. Fixtures use temporary directories and are permanently removed after each test.

## Licence

MIT; see LICENSE. Original work by Reda (@redareda9).
