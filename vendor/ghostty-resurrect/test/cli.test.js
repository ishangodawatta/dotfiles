"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { spawn, spawnSync } = require("node:child_process");
const cli = path.resolve(__dirname, "../bin/ghostty-resurrect");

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
