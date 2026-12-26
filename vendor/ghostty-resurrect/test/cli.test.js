"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { spawn, spawnSync } = require("node:child_process");
const cli = path.resolve(__dirname, "../bin/ghostty-resurrect");
const { resolveLayout, activeSessionIds, restoreSelection } = require(cli);

test("shared-server capture preserves mixed panes and prevents duplicate restores", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ghostty-resurrect-layout-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const ids = ["01234567-1111-4222-8333-123456789abc", "01234567-2222-4222-8333-123456789abc"];
  const sessionDir = path.join(dir, "sessions");
  fs.mkdirSync(sessionDir);
  const quote = (value) => `'${value.replace(/'/g, "''")}'`;
  const sql = ["CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT, cwd TEXT, archived INTEGER)"];
  for (const [index, id] of ids.entries()) {
    const suffix = index ? `_${ids[0]}` : "";
    const file = path.join(sessionDir, `rollout-date-${id}${suffix}.jsonl`);
    fs.writeFileSync(file, JSON.stringify({ type: "session_meta", payload: { id, cwd: "/project", source: "vscode" } }) + "\n");
    sql.push(`INSERT INTO threads VALUES (${quote(id)}, ${quote(file)}, '/project', 0)`);
  }
  const created = spawnSync("/usr/bin/sqlite3", ["-init", "/dev/null", path.join(dir, "state_5.sqlite"), sql.join(";")]);
  assert.equal(created.status, 0, created.stderr.toString());
  const us = String.fromCharCode(31);
  const row = (pid, title, cwd = "/stale") => ["P", cwd, title, `terminal-${pid}`, pid, `/dev/ttys00${pid}`, ""].join(us);
  const raw = [`W`, ["T", "1", "agents"].join(us), ...ids.map((id, i) => row(i + 1, `codex | ${id.slice(0, 29)}... | project`)),
    "W", ["T", "1", "shell"].join(us), row(3, "shell", "/shell-project"), ["T", "0", "Claude"].join(us), row(4, "Claude", "/claude-project")].join("\n");
  const claudeId = "01234567-3333-4222-8333-123456789abc";
  const inspected = {
    procs: [1, 2, 3, 4].map((pid) => ({ pid, ppid: 0, pgid: pid, tty: `ttys00${pid}`, tool: pid < 3 ? "codex" : pid === 4 ? "claude" : null })),
    files: new Map([1, 2].map((pid) => [pid, { files: [path.join(dir, "logs_2.sqlite")] }])),
    claude: new Map([[4, { sessionId: claudeId, sessionFile: `/claude/projects/p/${claudeId}.jsonl`, cwd: "/claude-project", transcriptExists: true }]]),
  };
  const windows = resolveLayout(raw, inspected, () => raw);
  const livePanes = windows.flatMap((w) => w.tabs.flatMap((tab) => tab.panes));
  assert.deepEqual(windows.map((w) => w.tabs.length), [1, 2]);
  assert.deepEqual(livePanes.map((p) => [p.tool, p.sessionId, p.cwd]), [
    ["codex", ids[0], "/project"], ["codex", ids[1], "/project"],
    ["shell", undefined, "/shell-project"], ["claude", claudeId, "/claude-project"],
  ]);
  const active = activeSessionIds(inspected.files, inspected.claude, livePanes);
  const terminals = new Set(livePanes.map((p) => p.terminalId));
  assert.equal(active.size, 3);
  const segmented = path.join(sessionDir, `rollout-date-${ids[1]}_${ids[0]}.jsonl`);
  assert.deepEqual([...activeSessionIds(new Map([[99, { files: [segmented] }]]))], [ids[1]]);
  assert.throws(() => restoreSelection({ windows }, active, terminals, false), /already running/);
  assert.deepEqual(restoreSelection({ windows }, active, terminals, true).windows, []);
  assert.throws(() => resolveLayout(raw, inspected, () => raw.replace(ids[0].slice(0, 29), ids[1].slice(0, 29))), /changed during capture/);
});

test("help and unsupported dry-run flags cannot write a backup", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ghostty-resurrect-cli-"));
  try {
    const options = { encoding: "utf8", env: { ...process.env, GHOSTTY_RESURRECT_DIR: path.join(dir, "absent") } };
    assert.equal(spawnSync(process.execPath, [cli, "backup", "--help"], options).status, 0);
    const invalid = spawnSync(process.execPath, [cli, "backup", "--dry-run"], options);
    assert.equal(invalid.status, 1);
    assert.match(invalid.stderr, /Unsupported option/);
    assert.deepEqual(fs.readdirSync(dir), []);
  } finally { fs.rmSync(dir, { recursive: true, force: true }); }
});

test("automatic capture skips a busy writer and the OS releases its lock on exit", { skip: process.platform !== "darwin" }, async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ghostty-resurrect-lock-"));
  const lock = path.join(dir, ".lock");
  const holder = spawn("/usr/bin/lockf", ["-k", lock, process.execPath, "-e", "process.stdout.write('ready'); setInterval(() => {}, 1000)"], { detached: true, stdio: ["ignore", "pipe", "pipe"] });
  const exited = new Promise((resolve) => holder.once("close", resolve));
  try {
    await new Promise((resolve, reject) => {
      const timeout = setTimeout(() => reject(new Error("Lock holder did not start")), 5000);
      holder.stdout.once("data", () => { clearTimeout(timeout); resolve(); });
      holder.once("error", (error) => { clearTimeout(timeout); reject(error); });
    });
    const result = spawnSync(process.execPath, [cli, "auto-backup"], {
      encoding: "utf8", env: { ...process.env, GHOSTTY_RESURRECT_DIR: dir, GHOSTTY_RESURRECT_LOCKED: "" }, timeout: 5000,
    });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.stderr, "");
    assert.deepEqual(fs.readdirSync(dir), [".lock"]);
  } finally {
    process.kill(-holder.pid, "SIGTERM");
    await exited;
    const released = spawnSync("/usr/bin/lockf", ["-t", "0", "-k", lock, "/usr/bin/true"]);
    fs.rmSync(dir, { recursive: true, force: true });
    assert.equal(released.status, 0);
  }
});

test("claude-hook records the parent Claude process silently and prunes exited ones", { skip: process.platform !== "darwin" }, () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ghostty-resurrect-hook-"));
  try {
    const store = path.join(dir, "store");
    const registry = path.join(store, "claude");
    const id = "01234567-1111-4222-8333-123456789abc";
    const transcriptPath = path.join(dir, "config", "projects", "encoded", `${id}.jsonl`);
    const input = JSON.stringify({ session_id: id, transcript_path: transcriptPath, cwd: "/project", hook_event_name: "SessionStart" });
    const env = { ...process.env, GHOSTTY_RESURRECT_DIR: store };
    fs.mkdirSync(registry, { recursive: true });
    fs.writeFileSync(path.join(registry, "999999.json"), "{}");
    // A node binary invoked through a link named claude stands in for Claude Code.
    const claude = path.join(dir, "claude");
    fs.symlinkSync(process.execPath, claude);
    const launcher = `const r = require("child_process").spawnSync(process.execPath, [${JSON.stringify(cli)}, "claude-hook"], { input: ${JSON.stringify(input)}, encoding: "utf8" });
      process.stdout.write(JSON.stringify({ pid: process.pid, status: r.status, stdout: r.stdout, stderr: r.stderr }));`;
    const run = JSON.parse(spawnSync(claude, ["-e", launcher], { encoding: "utf8", env }).stdout);
    assert.deepEqual([run.status, run.stdout, run.stderr], [0, "", ""]);
    assert.deepEqual(fs.readdirSync(registry), [`${run.pid}.json`]);
    const record = JSON.parse(fs.readFileSync(path.join(registry, `${run.pid}.json`), "utf8"));
    assert.deepEqual([record.pid, record.sessionId, record.transcriptPath, record.cwd], [run.pid, id, transcriptPath, "/project"]);
    assert.ok(record.started);
    assert.equal(fs.statSync(registry).mode & 0o777, 0o700);
    assert.equal(fs.statSync(path.join(registry, `${run.pid}.json`)).mode & 0o777, 0o600);

    // Without a Claude ancestor or valid input it writes nothing and still exits 0.
    for (const bad of [input, "not JSON", JSON.stringify({ session_id: id, transcript_path: "/elsewhere.jsonl" })]) {
      const other = spawnSync(process.execPath, [cli, "claude-hook"], { input: bad, encoding: "utf8", env });
      assert.deepEqual([other.status, other.stdout], [0, ""]);
      assert.match(other.stderr, /claude-hook:/);
    }
    assert.deepEqual(fs.readdirSync(registry), [`${run.pid}.json`]);
  } finally { fs.rmSync(dir, { recursive: true, force: true }); }
});
