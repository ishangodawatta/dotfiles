"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { run, sessionFromFile, resolvePane } = require("../lib/sessions");
const { titlePrefix, titleSession, verifyTitlePanes } = require("../lib/codex-title");

const idA = "01234567-1111-4222-8333-123456789abc";
const idB = "01234567-2222-4222-8333-123456789abc";
const title = (id, full = false) => `codex | ${full ? id : `${id.slice(0, 29)}...`} | project`;
const pane = (id = idA) => ({ pid: 10, tty: "/dev/ttys001", terminalId: "terminal-10", title: title(id), cwd: "/shell-cwd" });
const codexProcess = { pid: 10, ppid: 1, pgid: 10, tty: "ttys001", tool: "codex" };
const sql = (value) => `'${String(value).replace(/'/g, "''")}'`;

function fixture(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ghostty-title-test-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const home = path.join(dir, "it's a custom home");
  const sessions = path.join(home, "sessions", "2000", "01", "01");
  fs.mkdirSync(sessions, { recursive: true });
  const database = path.join(home, "state_5.sqlite");
  run("/usr/bin/sqlite3", ["-init", "/dev/null", database, "CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT, cwd TEXT, archived INTEGER);"]);
  const files = [path.join(home, "logs_2.sqlite"), path.join(home, "logs_2.sqlite-wal")];
  function add(id, { source = "vscode", parent, cwd = "/resumed-project", archived = 0 } = {}) {
    const file = path.join(sessions, `rollout-2000-01-01T00-00-00-${id}.jsonl`);
    fs.writeFileSync(file, `${JSON.stringify({ type: "session_meta", payload: { id, source, cwd: "/original-project", parent_thread_id: parent } })}\n`);
    run("/usr/bin/sqlite3", ["-init", "/dev/null", database, `INSERT INTO threads VALUES (${sql(id)}, ${sql(file)}, ${sql(cwd)}, ${archived});`]);
    return file;
  }
  return { dir, home, database, files, add, resolve: (p = pane(), open = files) => titleSession(p, open, (file) => sessionFromFile("codex", file), run) };
}

test("requires the explicit Codex ID field and accepts full or truncated UUIDs", () => {
  assert.equal(titlePrefix(title(idA)), idA.slice(0, 29));
  assert.equal(titlePrefix(title(idA, true)), idA);
  for (const value of ["project", `fix ${idA}`, `codex | task ${idA}`, `codex | ${idA.slice(0, 8)}...`, `codex | ${idA}suffix`]) {
    assert.equal(titlePrefix(value), null);
  }
});

test("resolves a shared-server pane without an open transcript and preserves its custom home", (t) => {
  const f = fixture(t);
  const file = f.add(idA);
  const result = resolvePane(pane(), [codexProcess], new Map([[10, { files: f.files }]]));
  assert.equal(result.sessionId, idA);
  assert.equal(result.sessionFile, file);
  assert.equal(result.sessionHome, f.home);
  assert.equal(result.cwd, "/resumed-project");
  assert.equal(result.identitySource, "title");
  assert.equal(result.processId, 10);
});

test("finds storage through the client's arg0 lock and deduplicates database aliases", (t) => {
  const f = fixture(t);
  f.add(idA, { source: "cli" });
  const alias = path.join(f.dir, "alias");
  fs.symlinkSync(f.home, alias);
  const lock = path.join(alias, "tmp", "arg0-macos", "codex-arg0test", ".lock");
  assert.equal(f.resolve(pane(), [lock, ...f.files]).sessionId, idA);
});

test("uses the newest state schema and rejects absent, corrupt or unrecognised storage", (t) => {
  const f = fixture(t);
  f.add(idA);
  fs.writeFileSync(path.join(f.home, "state_4.sqlite"), "obsolete database");
  assert.equal(f.resolve().sessionId, idA);
  assert.throws(() => f.resolve(pane(), []), /found 0/);
  assert.throws(() => f.resolve(pane(idB)), /found 0/);
  fs.writeFileSync(path.join(f.home, "state_6.sqlite"), "invalid database");
  assert.throws(() => f.resolve(), /sqlite3 failed/);
});

test("rejects prefix collisions including archived records instead of selecting the first", (t) => {
  const f = fixture(t);
  f.add(idA);
  f.add(`${idA.slice(0, 29)}fffffff`, { archived: 1 });
  assert.throws(() => f.resolve(), /found 2/);
  assert.equal(f.resolve({ ...pane(), title: title(idA, true) }).sessionId, idA);
});

test("rejects ambiguous stores and ignores another process's storage", (t) => {
  const a = fixture(t), b = fixture(t);
  a.add(idA); b.add(idA);
  assert.throws(() => a.resolve(pane(), [...a.files, ...b.files]), /found 2/);
  const files = new Map([[10, { files: a.files }], [20, { files: b.files }]]);
  assert.equal(resolvePane(pane(), [codexProcess], files).sessionHome, a.home);
});

test("rejects archived, sub-agent and mismatched transcript identities", (t) => {
  for (const options of [{ archived: 1 }, { source: { subagent: {} } }, { parent: idB }, { cwd: "relative" }]) {
    const f = fixture(t);
    f.add(idA, options);
    assert.throws(() => f.resolve(), /resumable main conversation/);
  }
  const f = fixture(t);
  const file = f.add(idA);
  fs.writeFileSync(file, `${JSON.stringify({ type: "session_meta", payload: { id: idB } })}\n`);
  assert.throws(() => f.resolve(), /Invalid Codex session metadata/);
  fs.unlinkSync(file);
  assert.throws(() => f.resolve(), /ENOENT/);
});

test("rejects title overrides and conflicting open-transcript evidence", (t) => {
  const f = fixture(t);
  f.add(idA);
  const other = f.add(idB);
  assert.throws(() => f.resolve({ ...pane(), titleOverride: title(idA) }), /overridden/);
  assert.throws(() => resolvePane(pane(), [codexProcess], new Map([[10, { files: [...f.files, other] }]])), /disagree/);
});

test("checks the selected conversation again without rejecting harmless title text changes", () => {
  const us = String.fromCharCode(31);
  const saved = { ...pane(), identitySource: "title" };
  const raw = (changes = {}) => {
    const p = { ...saved, ...changes };
    return ["P", p.cwd, p.title, p.terminalId, p.pid, p.tty, p.titleOverride || ""].join(us);
  };
  assert.doesNotThrow(() => verifyTitlePanes([saved], raw({ title: title(idA).replace("project", "renamed") }), us));
  for (const changes of [{ title: title(idB) }, { pid: 20 }, { tty: "/dev/ttys002" }, { titleOverride: "fixed" }, { terminalId: "replacement" }]) {
    assert.throws(() => verifyTitlePanes([saved], raw(changes), us), /changed during capture/);
  }
  assert.throws(() => verifyTitlePanes([saved], "", us), /changed during capture/);
});
