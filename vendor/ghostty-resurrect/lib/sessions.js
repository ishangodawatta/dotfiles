"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { titleSession } = require("./codex-title");

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function run(command, args, options = {}) {
  const { allowedStatuses = [0], ...spawnOptions } = options;
  const result = spawnSync(command, args, {
    encoding: "utf8", maxBuffer: 8 * 1024 * 1024, timeout: 15000, ...spawnOptions,
  });
  if (result.error || !allowedStatuses.includes(result.status)) {
    throw new Error(`${command} failed: ${result.error?.message || result.stderr?.trim() || result.status}`);
  }
  return result.stdout;
}

function parseProcesses(output) {
  return output.split("\n").flatMap((line) => {
    const match = line.match(/^\s*(\d+)\s+(\d+)\s+(\d+)\s+(\S+)\s+(.+?)\s*$/);
    if (!match) return [];
    const [, pid, ppid, pgid, tty, command] = match;
    const name = path.basename(command);
    return [{ pid: +pid, ppid: +ppid, pgid: +pgid, tty, command,
      tool: name === "codex" || name === "claude" ? name : null }];
  });
}

// `claude attach <id>` only views a background session hosted by the Claude
// daemon; the conversation lives in another process and does not survive a
// restart. The command name cannot show this, so read the arguments too.
function markAttachClients(procs, output) {
  const attached = new Set();
  for (const line of output.split("\n")) {
    const match = line.match(/^\s*(\d+)\s+(.*)$/);
    if (match && /(?:^|\/)claude\s+attach(?:\s|$)/.test(match[2])) attached.add(Number(match[1]));
  }
  return procs.map((p) => (p.tool === "claude" && attached.has(p.pid) ? { ...p, attachClient: true } : p));
}

function processes() {
  const procs = parseProcesses(run("/bin/ps", ["-axww", "-o", "pid=,ppid=,pgid=,tty=,comm="]));
  const claude = procs.filter((p) => p.tool === "claude").map((p) => p.pid);
  if (!claude.length) return procs;
  // ps exits 1 when a listed process has already exited.
  return markAttachClients(procs, run("/bin/ps", ["-ww", "-o", "pid=,args=", "-p", claude.join(",")], { allowedStatuses: [0, 1] }));
}

function descendants(pid, procs) {
  const ids = new Set([pid]);
  let size;
  do {
    size = ids.size;
    for (const p of procs) if (ids.has(p.ppid)) ids.add(p.pid);
  } while (size !== ids.size);
  return ids;
}

function parseOpenFiles(output) {
  const result = new Map();
  let record, descriptor;
  for (const raw of output.split("\0")) {
    const field = raw.replace(/^\n+/, "");
    if (field[0] === "p") {
      record = { files: [], cwd: null };
      result.set(Number(field.slice(1)), record);
      descriptor = null;
    } else if (field[0] === "f") {
      descriptor = field.slice(1);
    } else if (field[0] === "n" && record) {
      if (descriptor === "cwd") record.cwd = field.slice(1);
      else record.files.push(field.slice(1));
    }
  }
  return result;
}

function openFiles(pids) {
  if (!pids.length) return new Map();
  // A selected child can exit during enumeration. Missing agent evidence is
  // rejected by resolveAgent, so a partial lsof listing cannot invent a match.
  return parseOpenFiles(run("/usr/sbin/lsof", ["-nP", "-a", "-p", pids.join(","), "-F0pfn"], { allowedStatuses: [0, 1] }));
}

// Metadata can contain long instructions. Bound reads without loading transcripts.
function readHeader(file) {
  const fd = fs.openSync(file, "r");
  try {
    const chunks = [];
    let length = 0;
    while (length < 2 * 1024 * 1024) {
      const chunk = Buffer.alloc(32768);
      const count = fs.readSync(fd, chunk, 0, chunk.length, null);
      if (!count) break;
      const end = chunk.subarray(0, count).indexOf(10);
      chunks.push(chunk.subarray(0, end < 0 ? count : end));
      length += count;
      if (end >= 0) return JSON.parse(Buffer.concat(chunks).toString("utf8"));
    }
    throw new Error(`Incomplete or oversized session metadata: ${file}`);
  } finally {
    fs.closeSync(fd);
  }
}

function codexSessionIdFromPath(file) {
  const match = path.basename(file).match(/^rollout-.*-([0-9a-f-]{36})(?:_([0-9a-f-]{36}))?\.jsonl$/i);
  if (!match || !UUID.test(match[1]) || (match[2] && !UUID.test(match[2]))) return null;
  // A paginated transcript can append a segment UUID after the thread UUID.
  return match[1];
}

function sessionFromFile(tool, file, header = readHeader) {
  if (tool === "codex") {
    const sessionId = codexSessionIdFromPath(file);
    if (!sessionId) return null;
    const entry = header(file);
    const meta = entry.payload;
    if (entry.type !== "session_meta" || !meta || meta.id !== sessionId) {
      throw new Error(`Invalid Codex session metadata: ${file}`);
    }
    if (!["cli", "vscode"].includes(meta.source) || meta.parent_thread_id) return null;
    if (!path.isAbsolute(meta.cwd || "")) throw new Error(`Missing session directory: ${file}`);
    const boundary = file.lastIndexOf("/sessions/");
    if (boundary < 0) throw new Error(`Unknown Codex session storage: ${file}`);
    return { sessionId: meta.id, cwd: meta.cwd, sessionFile: file, sessionHome: file.slice(0, boundary) || "/" };
  }
  // An open main transcript is evidence; titles and file timestamps are not.
  const match = file.match(/\/projects\/[^/]+\/([0-9a-f-]{36})\.jsonl$/i);
  return match && UUID.test(match[1]) ? { sessionId: match[1], sessionFile: file, sessionHome: file.slice(0, file.lastIndexOf("/projects/")) || "/" } : null;
}

// ps formats lstart by locale; launchd jobs and interactive shells differ.
function startTime(pid) {
  return run("/bin/ps", ["-p", String(pid), "-o", "lstart="], { allowedStatuses: [0, 1], env: { ...process.env, LC_ALL: "C" } }).trim();
}

// A conversation resumed from another directory keeps writing to its original
// project folder, whilst the hook reports a path under the current directory.
function locateClaudeTranscript(session) {
  if (fs.existsSync(session.sessionFile)) return session;
  const projects = path.join(session.sessionHome, "projects");
  let folders;
  try { folders = fs.readdirSync(projects); } catch (error) { if (error.code === "ENOENT") return session; throw error; }
  const found = folders.map((folder) => path.join(projects, folder, `${session.sessionId}.jsonl`)).filter((file) => fs.existsSync(file));
  if (found.length > 1) throw new Error(`Claude conversation ${session.sessionId} has ${found.length} transcripts; previous backup retained`);
  return found.length ? { ...session, sessionFile: found[0] } : session;
}

// Claude Code appends to its transcript without holding it open, so lsof cannot
// see it between writes. A SessionStart hook records the conversation each
// Claude process is running; the process start time guards against PID reuse.
function claudeRegistry(dir, procs, started = startTime) {
  const result = new Map();
  let names;
  try { names = fs.readdirSync(dir); } catch (error) { if (error.code === "ENOENT") return result; throw error; }
  for (const name of names) {
    const match = name.match(/^(\d+)\.json$/);
    if (!match) continue;
    const pid = Number(match[1]);
    if (!procs.some((p) => p.pid === pid && p.tool === "claude")) continue;
    let record;
    try { record = JSON.parse(fs.readFileSync(path.join(dir, name), "utf8")); } catch (_) { continue; }
    if (record?.pid !== pid || !record.started || record.started !== started(pid)) continue;
    const reported = sessionFromFile("claude", record.transcriptPath || "");
    if (!reported || reported.sessionId !== record.sessionId) continue;
    const session = locateClaudeTranscript(reported);
    result.set(pid, { ...session, ...(path.isAbsolute(record.cwd || "") && { cwd: record.cwd }),
      transcriptExists: fs.existsSync(session.sessionFile) });
  }
  return result;
}

function resolveAgent(agent, procs, files, header = readHeader, claude = new Map(), pane = {}) {
  const ids = descendants(agent.pid, procs);
  const paths = new Set([...ids].flatMap((pid) => files.get(pid)?.files || []));
  const sessions = new Map();
  for (const file of paths) {
    const session = sessionFromFile(agent.tool, file, header);
    if (session) sessions.set(session.sessionId, session);
  }
  const recorded = agent.tool === "claude" && claude.get(agent.pid);
  // Disagreeing open-file and hook evidence counts as two identities.
  if (recorded) sessions.set(recorded.sessionId, { ...sessions.get(recorded.sessionId), ...recorded });
  const titled = agent.tool === "codex" && titleSession(pane, files.get(agent.pid)?.files || [],
    (file) => sessionFromFile("codex", file, header), run);
  if (titled) {
    if (sessions.size && !sessions.has(titled.sessionId)) {
      throw new Error("Codex title and open transcripts disagree; previous backup retained");
    }
    return { ...titled, tool: agent.tool, processId: agent.pid };
  }
  if (sessions.size !== 1) {
    const hint = agent.tool === "codex" ? '; configure tui.terminal_title = ["app-name", "thread-id", "project-name"] for shared-server sessions' : "";
    throw new Error(`${agent.tool} PID ${agent.pid}: expected one open main conversation, found ${sessions.size}; previous backup retained${hint}`);
  }
  return { ...sessions.values().next().value, tool: agent.tool, processId: agent.pid };
}

function resolvePane(pane, procs, files, header = readHeader, claude = new Map()) {
  const foreground = procs.find((p) => p.pid === pane.pid);
  if (!foreground) throw new Error(`Pane ${pane.terminalId}: foreground process disappeared; retry backup`);
  if (`/dev/${foreground.tty}` !== pane.tty) throw new Error(`Pane ${pane.terminalId}: terminal identity changed; retry backup`);
  const ids = descendants(foreground.pid, procs);
  const candidates = procs.filter((p) => ids.has(p.pid) && p.pgid === foreground.pgid && p.tool);
  const roots = candidates.filter((p) => !candidates.some((other) => other.pid !== p.pid && descendants(other.pid, procs).has(p.pid)));
  if (roots.length > 1) throw new Error(`Pane ${pane.terminalId}: ambiguous agent processes; previous backup retained`);
  if (!roots.length) return { ...pane, tool: "shell" };
  if (roots[0].attachClient) return { ...pane, tool: "shell", cwd: files.get(roots[0].pid)?.cwd || pane.cwd };
  const { transcriptExists, ...session } = resolveAgent(roots[0], procs, files, header, claude, pane);
  const cwd = session.cwd || files.get(roots[0].pid)?.cwd || pane.cwd;
  // A brand-new Claude conversation has no transcript until its first message,
  // so there is nothing to resume yet; reopen it as a shell in that directory.
  if (transcriptExists === false) return { ...pane, tool: "shell", cwd };
  return { ...pane, ...session, cwd };
}

function inspectProcesses(procs = processes(), claudeDir = null) {
  const ids = new Set();
  for (const p of procs) if (p.tool) for (const id of descendants(p.pid, procs)) ids.add(id);
  return { procs, files: openFiles([...ids]), claude: claudeDir ? claudeRegistry(claudeDir, procs) : new Map() };
}

module.exports = { UUID, run, parseProcesses, markAttachClients, processes, descendants, parseOpenFiles,
  openFiles, readHeader, codexSessionIdFromPath, sessionFromFile, startTime, claudeRegistry, resolveAgent, resolvePane, inspectProcesses };
