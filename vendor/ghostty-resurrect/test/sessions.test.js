"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { parseProcesses, markAttachClients, parseOpenFiles, readHeader, codexSessionIdFromPath, sessionFromFile, startTime, claudeRegistry, resolvePane } = require("../lib/sessions");
const { resumeCmd, buildRestoreScript, activeSessionIds } = require("../bin/ghostty-resurrect");

const idA = "01234567-1111-4222-8333-123456789abc";
const idB = "01234567-2222-4222-8333-123456789abc";
const fileFor = (id) => `/sessions/2000/01/01/rollout-2000-01-01T00-00-00-${id}.jsonl`;
const agent = (pid, tty = "ttys001", extra = {}) => ({ pid, ppid: 1, pgid: pid, tty, tool: "codex", ...extra });
const pane = (pid = 10) => ({ pid, tty: "/dev/ttys001", terminalId: `terminal-${pid}`, cwd: "/stale-shell-cwd", title: "same title" });
const header = (file) => ({ type: "session_meta", payload: { id: file.includes(idA) ? idA : idB, cwd: "/project", source: "cli", forked_from_id: "old-session" } });

test("recognises standalone, native and npm-installed binaries without matching similar names", () => {
  const procs = parseProcesses("10 1 10 ttys001 codex\n11 1 11 ttys002 /Users/test/.local/bin/aarch64/codex\n12 1 12 ttys003 /node_modules/@openai/codex/vendor/bin/codex\n13 1 13 ?? /Applications/Some App.app/bin/claude\n14 1 14 ?? codex-helper\n15 1 15 ?? node");
  assert.deepEqual(procs.map((p) => p.tool), ["codex", "codex", "codex", "claude", null, null]);
});

test("maps same-directory, same-title conversations independently of process order", () => {
  const procs = [agent(10), agent(20, "ttys002")];
  const files = new Map([[10, { files: [fileFor(idA)] }], [20, { files: [fileFor(idB)] }]]);
  for (const order of [procs, [...procs].reverse()]) {
    assert.equal(resolvePane(pane(), order, files, header).sessionId, idA);
    assert.equal(resolvePane({ ...pane(20), tty: "/dev/ttys002" }, order, files, header).sessionId, idB);
  }
});

test("resumed and forked main sessions use transcript identity and project directory", () => {
  const result = resolvePane(pane(), [agent(10)], new Map([[10, { files: [fileFor(idA)] }]]), header);
  assert.equal(result.sessionId, idA);
  assert.equal(result.cwd, "/project");
});

test("segmented Codex filenames identify the thread rather than its segment", () => {
  const segmented = fileFor(idA).replace(".jsonl", `_${idB}.jsonl`);
  assert.equal(codexSessionIdFromPath(fileFor(idA)), idA);
  assert.equal(codexSessionIdFromPath(segmented), idA);
  for (const file of [segmented.replace(idB, "invalid"), segmented.replace(idB, idB.replace(/-/g, "a")),
    segmented.replace(".jsonl", `_${idB}.jsonl`), segmented.replace("rollout-", "other-"), `${segmented}.bak`]) {
    assert.equal(codexSessionIdFromPath(file), null);
  }
});

test("segmented Codex transcripts require matching main-thread metadata", () => {
  const segmented = fileFor(idA).replace(".jsonl", `_${idB}.jsonl`);
  for (const source of ["cli", "vscode"]) {
    const entry = { type: "session_meta", payload: { id: idA, source, cwd: "/project" } };
    assert.equal(sessionFromFile("codex", segmented, () => entry)?.sessionId, idA);
    assert.throws(() => sessionFromFile("codex", segmented, () => ({ ...entry, payload: { ...entry.payload, id: idB } })), /Invalid Codex session metadata/);
    assert.equal(sessionFromFile("codex", segmented, () => ({ ...entry, payload: { ...entry.payload, parent_thread_id: idB } })), null);
    assert.equal(sessionFromFile("codex", segmented, () => ({ ...entry, payload: { ...entry.payload, source: { subagent: {} } } })), null);
  }
  const files = new Map([[10, { files: [fileFor(idA), segmented] }]]);
  assert.equal(resolvePane(pane(), [agent(10)], files, header).sessionId, idA);
});

test("accepts both main Codex sources whilst excluding delegated sessions", () => {
  for (const source of ["cli", "vscode"]) {
    const metadata = () => ({ type: "session_meta", payload: { id: idA, source, cwd: "/project", forked_from_id: idB } });
    assert.equal(sessionFromFile("codex", fileFor(idA), metadata).sessionId, idA);
    assert.equal(sessionFromFile("codex", fileFor(idA), () => ({ ...metadata(), payload: { ...metadata().payload, parent_thread_id: idB } })), null);
  }
  for (const source of ["exec", { subagent: {} }, undefined]) {
    assert.equal(sessionFromFile("codex", fileFor(idA), () => ({ type: "session_meta", payload: { id: idA, source, cwd: "/project" } })), null);
  }
});

test("follows a launcher and app-server child without selecting sub-agent transcripts", () => {
  const procs = [agent(10, "ttys001", { tool: null }), agent(11, "ttys001", { ppid: 10, pgid: 10 }), agent(12, "??", { ppid: 11, pgid: 10 })];
  const files = new Map([[12, { files: [fileFor(idA), fileFor(idB)] }]]);
  const metadata = (file) => file.includes(idA) ? header(file) : { type: "session_meta", payload: { id: idB, source: { subagent: {} }, parent_thread_id: idA } };
  assert.equal(resolvePane(pane(), procs, files, metadata).sessionId, idA);
});

test("never substitutes the newest conversation when evidence is missing or ambiguous", () => {
  assert.throws(() => resolvePane(pane(), [agent(10)], new Map(), header), /found 0/);
  assert.throws(() => resolvePane(pane(), [agent(10)], new Map([[10, { files: [fileFor(idA), fileFor(idB)] }]]), header), /found 2/);
  assert.throws(() => resumeCmd({ tool: "codex" }), /no valid conversation ID/);
  assert.throws(() => resumeCmd({ tool: "claude", sessionId: "$(touch unwanted)" }), /no valid conversation ID/);
});

test("rejects process races and terminal reuse", () => {
  assert.throws(() => resolvePane(pane(), [], new Map(), header), /disappeared/);
  assert.throws(() => resolvePane(pane(), [agent(10, "ttys099")], new Map(), header), /identity changed/);
});

test("a background agent does not turn a foreground shell into an agent pane", () => {
  const procs = [agent(10, "ttys001", { tool: null }), agent(11, "ttys001", { ppid: 10 })];
  assert.equal(resolvePane(pane(), procs, new Map(), header).tool, "shell");
});

test("a shell keeps its directory even with a stale Codex title", () => {
  const result = resolvePane({ ...pane(), title: `codex | ${idA} | project` }, [agent(10, "ttys001", { tool: null })], new Map());
  assert.equal(result.tool, "shell");
  assert.equal(result.cwd, "/stale-shell-cwd");
  assert.equal(result.sessionId, undefined);
});

test("recognises Claude attach clients only from their own arguments", () => {
  const procs = parseProcesses("10 1 10 ttys001 /Users/test/.local/bin/claude\n11 1 11 ttys002 claude\n12 1 12 ttys003 /Applications/Some App.app/bin/claude\n13 1 13 ttys004 codex");
  const args = "10 /Users/test/.local/bin/claude attach 7af325fd\n11 claude --resume attach\n12 /Applications/Some App.app/bin/claude attach\n13 codex attach";
  assert.deepEqual(markAttachClients(procs, args).map((p) => Boolean(p.attachClient)), [true, false, true, false]);
});

test("a Claude attach client is restored as a shell instead of blocking the backup", () => {
  const procs = [agent(10, "ttys001", { tool: "claude", attachClient: true })];
  const result = resolvePane(pane(), procs, new Map([[10, { files: [], cwd: "/attach-cwd" }]]), header);
  assert.equal(result.tool, "shell");
  assert.equal(result.cwd, "/attach-cwd");
  assert.equal(resolvePane(pane(), procs, new Map(), header).cwd, "/stale-shell-cwd");
});

test("parses NUL-delimited lsof paths without losing spaces or embedded newlines", () => {
  const files = parseOpenFiles("p10\0\nfcwd\0n/project with spaces\0\nf4\0n/path/with\nnewline\0\np20\0\nf3\0n/another\0\n");
  assert.deepEqual(files.get(10), { cwd: "/project with spaces", files: ["/path/with\nnewline"] });
  assert.deepEqual(files.get(20).files, ["/another"]);
});

test("Claude uses an open main transcript and excludes sub-agent paths", () => {
  assert.equal(sessionFromFile("claude", `/config/projects/encoded/${idA}.jsonl`).sessionId, idA);
  assert.equal(sessionFromFile("claude", `/config/projects/encoded/${idA}/subagents/agent-${idB}.jsonl`), null);
});

test("reads long metadata but rejects truncated or mismatched headers", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ghostty-resurrect-test-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const file = path.join(dir, "header.jsonl");
  const entry = { ...header(fileFor(idA)), padding: "x".repeat(100000) };
  fs.writeFileSync(file, `${JSON.stringify(entry)}\n${"not JSON".repeat(10000)}`);
  assert.equal(readHeader(file).payload.id, idA);
  fs.writeFileSync(file, '{"type":');
  assert.throws(() => readHeader(file), /Incomplete/);
  assert.throws(() => sessionFromFile("codex", fileFor(idA), () => header(fileFor(idB))), /Invalid/);
});

test("restores explicit IDs and escapes directories in generated AppleScript", () => {
  const script = buildRestoreScript({ windows: [{ tabs: [{ panes: [{ tool: "codex", sessionId: idA, cwd: '/project/"quoted"' }, { tool: "claude", sessionId: idB, cwd: "/project" }] }] }] });
  assert.match(script, new RegExp(`codex resume ${idA}`));
  assert.match(script, new RegExp(`claude --resume ${idB}`));
  assert.ok(script.includes('/project/\\"quoted\\"'));
  assert.doesNotMatch(script, /--last|--continue/);
});

test("preserves an isolated session store without interpreting shell punctuation", () => {
  const cmd = resumeCmd({ tool: "codex", sessionId: idA, sessionHome: "/test/it's $(literal)" });
  assert.equal(cmd, `CODEX_HOME='/test/it'\\''s $(literal)' codex resume ${idA}`);
});

function claudeFixture(t, { transcript = true } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ghostty-resurrect-claude-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const registry = path.join(dir, "registry");
  const projects = path.join(dir, "config", "projects", "encoded");
  fs.mkdirSync(registry);
  fs.mkdirSync(projects, { recursive: true });
  const transcriptPath = path.join(projects, `${idA}.jsonl`);
  if (transcript) fs.writeFileSync(transcriptPath, "{}\n");
  const write = (pid, extra = {}) => fs.writeFileSync(path.join(registry, `${pid}.json`),
    JSON.stringify({ pid, started: "start-10", sessionId: idA, transcriptPath, cwd: "/claude-project", ...extra }));
  return { dir, registry, transcriptPath, write };
}
const claudeAgent = (pid = 10, extra = {}) => agent(pid, "ttys001", { tool: "claude", ...extra });
const started = (pid) => `start-${pid}`;

test("Claude uses the hook-recorded conversation when no transcript is held open", (t) => {
  const { dir, registry, write } = claudeFixture(t);
  write(10);
  const procs = [claudeAgent()];
  const claude = claudeRegistry(registry, procs, started);
  const result = resolvePane(pane(), procs, new Map(), header, claude);
  assert.equal(result.tool, "claude");
  assert.equal(result.sessionId, idA);
  assert.equal(result.cwd, "/claude-project");
  assert.equal(result.sessionHome, path.join(dir, "config"));
  assert.equal("transcriptExists" in result, false);
  assert.deepEqual([...activeSessionIds(new Map(), claude)], [idA]);
});

test("ignores hook records from reused PIDs, other tools and mismatched transcripts", (t) => {
  const { registry, write } = claudeFixture(t);
  write(10, { started: "an earlier process" });
  write(20);
  write(30, { started: "start-30", sessionId: idB });
  fs.writeFileSync(path.join(registry, "40.json"), "not JSON");
  const procs = [claudeAgent(), agent(20, "ttys002"), claudeAgent(30, { tty: "ttys003" }), claudeAgent(40, { tty: "ttys004" })];
  assert.equal(claudeRegistry(registry, procs, started).size, 0);
  assert.equal(claudeRegistry(path.join(registry, "absent"), procs, started).size, 0);
  assert.throws(() => resolvePane(pane(), procs, new Map(), header, claudeRegistry(registry, procs, started)), /found 0/);
});

test("a Claude conversation without a transcript yet is restored as a shell", (t) => {
  const { registry, write } = claudeFixture(t, { transcript: false });
  write(10);
  const procs = [claudeAgent()];
  const result = resolvePane(pane(), procs, new Map(), header, claudeRegistry(registry, procs, started));
  assert.equal(result.tool, "shell");
  assert.equal(result.cwd, "/claude-project");
  assert.equal(result.sessionId, undefined);
});

test("disagreeing open-transcript and hook evidence is ambiguous", (t) => {
  const { registry, write } = claudeFixture(t);
  write(10);
  const procs = [claudeAgent()];
  const claude = claudeRegistry(registry, procs, started);
  const open = (id) => new Map([[10, { files: [`/config/projects/encoded/${id}.jsonl`] }]]);
  assert.throws(() => resolvePane(pane(), procs, open(idB), header, claude), /found 2/);
  assert.equal(resolvePane(pane(), procs, open(idA), header, claude).sessionId, idA);
});

test("finds a resumed Claude transcript in its original project folder", (t) => {
  const { dir, registry, write } = claudeFixture(t);
  const projects = path.join(dir, "config", "projects");
  write(10, { transcriptPath: path.join(projects, "other-cwd", `${idA}.jsonl`) });
  const procs = [claudeAgent()];
  const result = resolvePane(pane(), procs, new Map(), header, claudeRegistry(registry, procs, started));
  assert.equal(result.tool, "claude");
  assert.equal(result.sessionFile, path.join(projects, "encoded", `${idA}.jsonl`));
  fs.mkdirSync(path.join(projects, "third"));
  fs.writeFileSync(path.join(projects, "third", `${idA}.jsonl`), "{}\n");
  assert.throws(() => claudeRegistry(registry, procs, started), /2 transcripts/);
});

test("process start times use one format whatever the caller's locale", { skip: process.platform !== "darwin" }, (t) => {
  const saved = process.env.LC_ALL;
  t.after(() => { if (saved === undefined) delete process.env.LC_ALL; else process.env.LC_ALL = saved; });
  process.env.LC_ALL = "en_GB.UTF-8";
  assert.match(startTime(process.pid), /^[A-Z][a-z]{2} [A-Z][a-z]{2} +\d+ \d\d:\d\d:\d\d \d{4}$/);
});
