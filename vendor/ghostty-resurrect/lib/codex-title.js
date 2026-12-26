"use strict";

const fs = require("node:fs");
const path = require("node:path");

// Codex 0.172 truncates the 36-character UUID to 29 characters plus "...".
// Require an explicit field, not an arbitrary UUID mentioned in a task name.
function titlePrefix(title) {
  const match = (title || "").match(/^codex \| ([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-(?:[0-9a-f]{12}|[0-9a-f]{5}\.\.\.))(?: \| |$)/);
  return match ? match[1].replace(/\.\.\.$/, "") : null;
}

function titleSession(pane, files, sessionFromFile, run) {
  const prefix = titlePrefix(pane.title);
  if (!prefix) return null;
  if (pane.titleOverride) throw new Error("Codex title is overridden in Ghostty; previous backup retained");
  // Identify storage from this client's open files, not the backup process's
  // environment. This also supports a separate CODEX_HOME for each terminal.
  const roots = new Set();
  for (const file of files) {
    if (/^logs_\d+\.sqlite(?:-shm|-wal)?$/.test(path.basename(file))) roots.add(path.dirname(file));
    const lock = file.match(/^(.*)\/tmp\/arg0[^/]*\/[^/]+\/\.lock$/);
    if (lock) roots.add(lock[1]);
  }
  const databases = new Set();
  for (const root of roots) {
    const versions = fs.readdirSync(root).filter((name) => /^state_\d+\.sqlite$/.test(name))
      .sort((a, b) => Number(b.match(/\d+/)[0]) - Number(a.match(/\d+/)[0]));
    if (versions.length) databases.add(fs.realpathSync(path.join(root, versions[0])));
  }
  const matches = [];
  for (const database of databases) {
    // prefix contains only validated UUID characters. Do not interpolate titles,
    // paths or user-supplied SQL. Two results are enough to reject ambiguity.
    const query = `SELECT id, rollout_path, cwd, archived FROM threads WHERE id >= '${prefix}' AND id < '${prefix}g' LIMIT 2;`;
    matches.push(...JSON.parse(run("/usr/bin/sqlite3", ["-init", "/dev/null", "-readonly", "-json", "-cmd", ".timeout 1000", database, query]) || "[]"));
  }
  if (matches.length !== 1) {
    throw new Error(`Codex title prefix: expected one stored conversation, found ${matches.length}; previous backup retained`);
  }
  const row = matches[0];
  const session = !row.archived && typeof row.rollout_path === "string" && sessionFromFile(row.rollout_path);
  if (!session || session.sessionId !== row.id || !row.id.startsWith(prefix) || !path.isAbsolute(row.cwd || "")) {
    throw new Error("Codex title does not identify a resumable main conversation; previous backup retained");
  }
  return { ...session, cwd: row.cwd, identitySource: "title" };
}

// Re-read the layout after resolving metadata. Switching tasks, reusing a pane
// or overriding a title during capture must not save a stale association.
function verifyTitlePanes(panes, raw, separator) {
  const current = new Map(raw.split("\n").filter((line) => line.startsWith(`P${separator}`))
    .map((line) => { const fields = line.split(separator); return [fields[3], fields]; }));
  for (const pane of panes.filter((p) => p.identitySource === "title")) {
    const fields = current.get(pane.terminalId);
    if (!fields || fields.length !== 7 || Number(fields[4]) !== pane.pid || fields[5] !== pane.tty
        || fields[6] || titlePrefix(fields[2]) !== titlePrefix(pane.title)) {
      throw new Error("Codex pane changed during capture; retry backup. Previous backup retained");
    }
  }
}

module.exports = { titlePrefix, titleSession, verifyTitlePanes };
