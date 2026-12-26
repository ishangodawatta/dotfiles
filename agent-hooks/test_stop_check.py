"""Tests for agent-hooks/stop-check. Run: python3 agent-hooks/test_stop_check.py"""

import json
import os
import subprocess
import tempfile
import time
import unittest
from datetime import datetime, timezone
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent / "stop-check"


def iso(ts):
    return datetime.fromtimestamp(ts, timezone.utc).isoformat().replace("+00:00", "Z")


class StopCheckTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.downloads = self.root / "downloads"
        self.downloads.mkdir()
        self.state = self.root / "state"
        self.env = {
            k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "AGENT_STOP"))
        }
        self.env.update({
            "GIT_CONFIG_GLOBAL": str(self.root / "gitconfig"),
            "GIT_CONFIG_NOSYSTEM": "1",
            "AGENT_STOP_CHECK_DOWNLOADS_DIR": str(self.downloads),
            "AGENT_STOP_CHECK_STATE_DIR": str(self.state),
        })
        (self.root / "gitconfig").write_text(
            "[user]\n name = t\n email = t@example.invalid\n"
            "[init]\n defaultBranch = main\n[core]\n hooksPath = /dev/null\n")
        self.repo = self.make_repo("repo")
        self.start = time.time() - 5
        self.lines = [{"timestamp": iso(self.start), "cwd": str(self.repo), "type": "user"}]

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, repo, *args):
        subprocess.run(["git", "-C", str(repo), *args], check=True,
                       capture_output=True, env=self.env)

    def make_repo(self, name, remote=True):
        repo = self.root / name
        repo.mkdir()
        self.git(repo, "init", "-q")
        (repo / "base.txt").write_text("base\n")
        self.git(repo, "add", ".")
        self.git(repo, "commit", "-q", "-m", "chore: Base",
                 "--date", "2020-01-01T00:00:00Z")
        if remote:
            bare = self.root / f"{name}.git"
            subprocess.run(["git", "init", "-q", "--bare", str(bare)], check=True, env=self.env)
            self.git(repo, "remote", "add", "origin", str(bare))
            self.git(repo, "push", "-q", "-u", "origin", "main")
        return repo

    def edit(self, path, tool="Edit"):
        self.lines.append({"type": "assistant", "timestamp": iso(time.time()), "message": {
            "content": [{"type": "tool_use", "name": tool, "input": {"file_path": str(path)}}]}})

    def run_hook(self, session="s1", **extra):
        transcript = self.root / f"{session}.jsonl"
        transcript.write_text("\n".join(json.dumps(l) for l in self.lines) + "\n")
        payload = {"session_id": session, "transcript_path": str(transcript),
                   "cwd": str(self.repo), "hook_event_name": "Stop",
                   "stop_hook_active": False, **extra}
        out = subprocess.run(["python3", str(SCRIPT)], input=json.dumps(payload),
                             capture_output=True, text=True, env=self.env, timeout=30)
        self.assertEqual(out.returncode, 0, out.stderr)
        return json.loads(out.stdout) if out.stdout.strip() else None

    # --- uncommitted edits
    def test_clean_session_does_not_block(self):
        self.assertIsNone(self.run_hook())

    def test_own_uncommitted_edit_blocks(self):
        f = self.repo / "base.txt"
        f.write_text("changed\n")
        self.edit(f)
        result = self.run_hook()
        self.assertEqual(result["decision"], "block")
        self.assertIn("uncommitted:", result["reason"])
        self.assertIn("base.txt", result["reason"])

    def test_new_untracked_file_from_write_blocks(self):
        f = self.repo / "new.txt"
        f.write_text("x\n")
        self.edit(f, tool="Write")
        self.assertIn("new.txt", self.run_hook()["reason"])

    def test_other_peoples_changes_ignored(self):
        (self.repo / "base.txt").write_text("someone else\n")
        (self.repo / "other.txt").write_text("untracked by someone else\n")
        self.assertIsNone(self.run_hook())

    def test_committed_edit_not_reported_as_uncommitted(self):
        f = self.repo / "base.txt"
        f.write_text("changed\n")
        self.edit(f)
        self.git(self.repo, "commit", "-qam", "fix: Change")
        self.git(self.repo, "push", "-q")
        self.assertIsNone(self.run_hook())

    def test_codex_apply_patch_paths(self):
        f = self.repo / "base.txt"
        f.write_text("changed\n")
        patch = "*** Begin Patch\n*** Update File: base.txt\n@@\n-base\n+changed\n*** End Patch"
        self.lines.append({"type": "response_item", "payload": {
            "type": "function_call", "name": "apply_patch", "arguments": json.dumps({"input": patch})}})
        self.assertIn("base.txt", self.run_hook()["reason"])

    def codex_file_change(self, changes, status="completed", event="item_completed"):
        self.lines.append({"type": "event_msg", "payload": {
            "type": event, "item": {
                "type": "FileChange", "status": status, "changes": changes,
            },
        }})

    def test_codex_completed_file_change_paths(self):
        changed = self.repo / "base.txt"
        added = self.repo / "added.txt"
        changed.write_text("changed\n")
        added.write_text("new\n")
        (self.repo / "someone-elses.txt").write_text("unrelated\n")
        self.codex_file_change({
            str(changed): {"type": "update", "move_path": None},
            str(added): {"type": "add"},
        })
        result = self.run_hook()
        self.assertEqual(result["decision"], "block")
        self.assertIn(str(changed), result["reason"])
        self.assertIn(str(added), result["reason"])
        self.assertNotIn("someone-elses.txt", result["reason"])
        self.assertIsNone(self.run_hook())

    def test_codex_completed_deletion(self):
        deleted = self.repo / "base.txt"
        deleted.unlink()
        self.codex_file_change({str(deleted): {"type": "delete"}})
        self.assertIn(str(deleted), self.run_hook()["reason"])

    def test_codex_completed_move_reports_destination(self):
        source = self.repo / "base.txt"
        destination = self.repo / "renamed.txt"
        self.git(self.repo, "mv", "base.txt", "renamed.txt")
        self.codex_file_change({str(source): {
            "type": "update", "move_path": str(destination),
        }})
        self.assertIn(str(destination), self.run_hook()["reason"])

    def test_codex_unsuccessful_file_changes_ignored(self):
        changed = self.repo / "base.txt"
        changed.write_text("someone else's edit\n")
        changes = {str(changed): {"type": "update"}}
        for status in ("failed", "in_progress", "declined"):
            self.codex_file_change(changes, status=status)
        self.codex_file_change(changes, event="item_started")
        self.codex_file_change(changes)
        self.lines[-1]["payload"]["item"]["type"] = "CommandExecution"
        self.assertIsNone(self.run_hook())

    def test_codex_malformed_events_do_not_hide_valid_edits(self):
        changed = self.repo / "base.txt"
        changed.write_text("changed\n")
        for changes in (None, [], "invalid"):
            self.codex_file_change(changes)
        self.lines.append({"type": "event_msg", "payload": {
            "type": "item_completed", "item": None,
        }})
        self.codex_file_change({str(changed): {"type": "update"}})
        self.assertIn(str(changed), self.run_hook()["reason"])

    # --- unpushed commits
    def test_unpushed_session_commit_blocks(self):
        (self.repo / "base.txt").write_text("changed\n")
        self.git(self.repo, "commit", "-qam", "fix: Session commit")
        result = self.run_hook()
        self.assertIn("unpushed", result["reason"])
        self.assertIn("fix: Session commit", result["reason"])

    def test_old_unpushed_commit_ignored(self):
        (self.repo / "base.txt").write_text("old\n")
        self.git(self.repo, "add", ".")
        subprocess.run(["git", "-C", str(self.repo), "commit", "-qm", "fix: Old"], check=True,
                       env={**self.env, "GIT_COMMITTER_DATE": "2020-01-02T00:00:00Z"})
        self.assertIsNone(self.run_hook())

    def test_branch_without_upstream(self):
        self.git(self.repo, "checkout", "-qb", "topic")
        (self.repo / "base.txt").write_text("topic\n")
        self.git(self.repo, "commit", "-qam", "feat: Topic")
        self.assertIn("branch has no upstream", self.run_hook()["reason"])

    def test_repo_reached_only_through_cwd(self):
        other = self.make_repo("other")
        self.lines.append({"type": "user", "cwd": str(other)})
        (other / "base.txt").write_text("changed\n")
        self.git(other, "commit", "-qam", "fix: Other repo")
        self.assertIn("other", self.run_hook()["reason"])

    # --- downloads
    def mention(self, *names):
        self.lines.append({"type": "assistant", "message": {"content": [
            {"type": "text", "text": "Saved " + ", ".join(names)}]}})

    def test_unmentioned_download_ignored(self):
        (self.downloads / "users-own.jpeg").write_text("x")
        self.assertIsNone(self.run_hook())

    def test_new_download_blocks_and_partials_ignored(self):
        self.mention("ticket.pdf", "big.zip.crdownload", ".DS_Store")
        (self.downloads / "ticket.pdf").write_text("x")
        (self.downloads / "big.zip.crdownload").write_text("x")
        (self.downloads / ".DS_Store").write_text("x")
        reason = self.run_hook()["reason"]
        self.assertIn("ticket.pdf", reason)
        self.assertNotIn("crdownload", reason)
        self.assertNotIn(".DS_Store", reason)

    def test_downloads_check_can_be_turned_off(self):
        self.mention("ticket.pdf")
        (self.downloads / "ticket.pdf").write_text("x")
        self.env["AGENT_STOP_CHECK_DOWNLOADS"] = "0"
        self.assertIsNone(self.run_hook())

    # --- loop protection and robustness
    def test_reports_each_item_once(self):
        self.mention("a.pdf", "b.pdf")
        (self.downloads / "a.pdf").write_text("x")
        self.assertIsNotNone(self.run_hook())
        self.assertIsNone(self.run_hook())
        (self.downloads / "b.pdf").write_text("x")
        reason = self.run_hook()["reason"]
        self.assertIn("b.pdf", reason)
        self.assertNotIn("a.pdf", reason)

    def test_sessions_tracked_separately(self):
        self.mention("a.pdf")
        (self.downloads / "a.pdf").write_text("x")
        self.assertIsNotNone(self.run_hook(session="s1"))
        self.assertIsNotNone(self.run_hook(session="s2"))

    def test_never_blocks_when_stop_hook_active(self):
        self.mention("a.pdf")
        (self.downloads / "a.pdf").write_text("x")
        self.assertIsNone(self.run_hook(stop_hook_active=True))

    def test_disable_switch(self):
        self.mention("a.pdf")
        (self.downloads / "a.pdf").write_text("x")
        self.env["AGENT_STOP_CHECK_DISABLE"] = "1"
        self.assertIsNone(self.run_hook())

    def test_bad_input_fails_open(self):
        for payload in ("not json", "{}", json.dumps({"session_id": "x", "transcript_path": "/nope"})):
            out = subprocess.run(["python3", str(SCRIPT)], input=payload,
                                 capture_output=True, text=True, env=self.env, timeout=30)
            self.assertEqual(out.returncode, 0)
            self.assertEqual(out.stdout.strip(), "")

    # --- Antigravity CLI (--agent agy)
    def run_agy_hook(self, lines, session="conv-1", **extra):
        transcript = self.root / f"{session}.jsonl"
        transcript.write_text("\n".join(json.dumps(l) for l in lines) + "\n")
        payload = {
            "conversationId": session,
            "transcriptPath": str(transcript),
            "cwd": str(self.repo),
            "workspacePaths": [str(self.repo)],
            "hookEventName": "Stop",
            "continuationActive": False,
            "terminationReason": "NO_TOOL_CALL",
            "fullyIdle": True,
            **extra,
        }
        out = subprocess.run(
            ["python3", str(SCRIPT), "--agent", "agy"],
            input=json.dumps(payload),
            capture_output=True, text=True, env=self.env, timeout=30,
        )
        self.assertEqual(out.returncode, 0, out.stderr)
        return json.loads(out.stdout)

    def test_agy_clean_session_returns_stop(self):
        lines = [{"step_index": 0, "type": "USER_INPUT", "created_at": iso(self.start)}]
        self.assertEqual(self.run_agy_hook(lines), {"decision": "stop"})

    def test_agy_uncommitted_edit_with_json_quoted_path_continues(self):
        f = self.repo / "base.txt"
        f.write_text("changed\n")
        lines = [
            {"step_index": 0, "type": "USER_INPUT", "created_at": iso(self.start)},
            {
                "step_index": 1,
                "type": "PLANNER_RESPONSE",
                "created_at": iso(time.time()),
                "tool_calls": [{
                    "id": "call_1",
                    "name": "edit_file",
                    "args": {"Path": json.dumps(str(f))},
                }],
            },
        ]
        result = self.run_agy_hook(lines)
        self.assertEqual(result["decision"], "continue")
        self.assertIn("uncommitted:", result["reason"])
        self.assertIn("base.txt", result["reason"])
        # Second run dedups to stop.
        self.assertEqual(self.run_agy_hook(lines), {"decision": "stop"})

    def test_agy_unpushed_commit_in_workspace_path_continues(self):
        other = self.make_repo("other")
        (other / "base.txt").write_text("changed\n")
        self.git(other, "commit", "-qam", "fix: Agy commit")
        lines = [{"step_index": 0, "type": "USER_INPUT", "created_at": iso(self.start)}]
        result = self.run_agy_hook(lines, workspacePaths=[str(self.repo), str(other)])
        self.assertEqual(result["decision"], "continue")
        self.assertIn("fix: Agy commit", result["reason"])

    def test_agy_guards_continuation_termination_and_idle(self):
        f = self.repo / "base.txt"
        f.write_text("changed\n")
        lines = [
            {"step_index": 0, "type": "USER_INPUT", "created_at": iso(self.start)},
            {
                "step_index": 1,
                "type": "PLANNER_RESPONSE",
                "created_at": iso(time.time()),
                "tool_calls": [{"name": "write_file", "args": {"Path": json.dumps(str(f))}}],
            },
        ]
        self.assertEqual(self.run_agy_hook(lines, session="g1", continuationActive=True), {"decision": "stop"})
        self.assertEqual(self.run_agy_hook(lines, session="g2", terminationReason="USER_CANCELED"), {"decision": "stop"})
        self.assertEqual(self.run_agy_hook(lines, session="g3", terminationReason="ERROR"), {"decision": "stop"})
        self.assertEqual(self.run_agy_hook(lines, session="g4", fullyIdle=False), {"decision": "stop"})

    def test_agy_bad_input_and_disable_return_stop(self):
        for payload in ("not json", "{}"):
            out = subprocess.run(
                ["python3", str(SCRIPT), "--agent", "agy"],
                input=payload,
                capture_output=True, text=True, env=self.env, timeout=30,
            )
            self.assertEqual(out.returncode, 0)
            self.assertEqual(json.loads(out.stdout), {"decision": "stop"})
        self.env["AGENT_STOP_CHECK_DISABLE"] = "1"
        lines = [{"step_index": 0, "type": "USER_INPUT", "created_at": iso(self.start)}]
        self.assertEqual(self.run_agy_hook(lines, session="g5"), {"decision": "stop"})


if __name__ == "__main__":
    unittest.main()
