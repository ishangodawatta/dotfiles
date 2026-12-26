"""Tests for agent-hooks/session-start-context.
Run: python3 agent-hooks/test_session_start_context.py"""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent / "session-start-context"


class SessionStartContextTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.vault = self.root / "vault"
        self.specs = self.vault / "projects/specs"
        self.specs.mkdir(parents=True)
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith(("GIT_", "AGENT_"))}
        self.env.update({"AGENT_VAULT_DIR": str(self.vault),
                         "GIT_CONFIG_GLOBAL": str(self.root / "gitconfig"),
                         "GIT_CONFIG_NOSYSTEM": "1"})
        (self.root / "gitconfig").write_text(
            "[user]\n name = t\n email = t@example.invalid\n"
            "[init]\n defaultBranch = main\n[core]\n hooksPath = /dev/null\n")
        self.repo = self.root / "myrepo"
        self.git(self.root, "init", "-q", str(self.repo))
        (self.repo / "f").write_text("x")
        self.git(self.repo, "add", ".")
        self.git(self.repo, "commit", "-qm", "chore: Init")

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, cwd, *args):
        subprocess.run(["git", "-C", str(cwd), *args], check=True,
                       capture_output=True, env=self.env)

    def spec(self, name, status, title=None):
        (self.specs / name).write_text(
            f"---\ntitle: {title or name}\nstatus: {status}   # comment\n---\n\nbody\n")

    def run_hook(self, cwd=None, args=(), payload=None):
        data = payload if payload is not None else json.dumps({"cwd": str(cwd or self.repo)})
        out = subprocess.run(["python3", str(SCRIPT), *args], input=data,
                             capture_output=True, text=True, env=self.env, timeout=30)
        self.assertEqual(out.returncode, 0, out.stderr)
        return out.stdout

    def test_lists_open_specs_and_skips_closed(self):
        self.spec("myrepo-a.md", "in-progress", "Alpha")
        self.spec("myrepo-b.md", "completed")
        self.spec("myrepo-c.md", "abandoned")
        self.spec("myrepo-d.md", "done-xps (PASS)")
        self.spec("otherrepo-e.md", "in-progress")
        out = self.run_hook()
        self.assertIn("myrepo-a.md [in-progress] Alpha", out)
        for name in ("myrepo-b", "myrepo-c", "myrepo-d", "otherrepo-e"):
            self.assertNotIn(name, out)

    def test_status_order(self):
        self.spec("myrepo-stub.md", "stub")
        self.spec("myrepo-plan.md", "planning")
        self.spec("myrepo-block.md", "blocked")
        self.spec("myrepo-prog.md", "in-progress")
        names = [l.split()[1] for l in self.run_hook().splitlines()[1:]]
        self.assertEqual(names, ["myrepo-prog.md", "myrepo-block.md",
                                 "myrepo-plan.md", "myrepo-stub.md"])

    def test_branch_ticket_first(self):
        self.spec("myrepo-a-other.md", "in-progress")
        self.spec("myrepo-UXPERF-4183-thing.md", "stub")
        self.git(self.repo, "checkout", "-qb", "UXPERF-4183/thing")
        first = self.run_hook().splitlines()[1]
        self.assertIn("myrepo-UXPERF-4183-thing.md", first)

    def test_cap_and_more_line(self):
        for i in range(12):
            self.spec(f"myrepo-s{i:02d}.md", "planning")
        lines = self.run_hook().splitlines()
        self.assertEqual(len(lines), 1 + 8 + 1)
        self.assertIn("+4 more open", lines[-1])

    def test_worktree_uses_main_repo_name(self):
        self.spec("myrepo-a.md", "in-progress")
        wt = self.root / "myrepo-123-feature"
        self.git(self.repo, "worktree", "add", "-q", "-b", "feature", str(wt))
        self.assertIn("myrepo-a.md", self.run_hook(cwd=wt))

    def test_subdirectory_of_repo(self):
        self.spec("myrepo-a.md", "in-progress")
        sub = self.repo / "deep/dir"
        sub.mkdir(parents=True)
        self.assertIn("myrepo-a.md", self.run_hook(cwd=sub))

    def test_memory_listed_for_codex_only(self):
        mem = self.vault / "projects/agents/myrepo/memory"
        mem.mkdir(parents=True)
        (mem / "MEMORY.md").write_text("- note\n")
        self.assertEqual(self.run_hook(), "")
        self.assertIn("MEMORY.md", self.run_hook(args=["--agent", "codex"]))

    def test_silent_outside_repo_or_without_match(self):
        self.assertEqual(self.run_hook(), "")
        plain = self.root / "plain"
        plain.mkdir()
        self.spec("plain-a.md", "in-progress")
        self.assertEqual(self.run_hook(cwd=plain), "")

    def test_missing_vault_and_bad_input_are_silent(self):
        self.env["AGENT_VAULT_DIR"] = str(self.root / "missing")
        self.assertEqual(self.run_hook(), "")
        self.assertEqual(self.run_hook(payload="not json"), "")

    def test_disable_switch(self):
        self.spec("myrepo-a.md", "in-progress")
        self.env["AGENT_SESSION_CONTEXT_DISABLE"] = "1"
        self.assertEqual(self.run_hook(), "")

    def test_agy_injects_specs_and_memory_as_protojson(self):
        self.spec("myrepo-a.md", "in-progress", "Alpha")
        mem = self.vault / "projects/agents/myrepo/memory"
        mem.mkdir(parents=True)
        (mem / "MEMORY.md").write_text("- note\n")
        raw = self.run_hook(args=["--agent", "agy"])
        parsed = json.loads(raw)
        steps = parsed["injectSteps"]
        self.assertEqual(len(steps), 1)
        msg = steps[0]["systemMessage"]["systemMessage"]
        self.assertIn("myrepo-a.md [in-progress] Alpha", msg)
        self.assertIn("MEMORY.md", msg)

    def test_agy_uses_workspace_paths_fallback(self):
        self.spec("myrepo-a.md", "in-progress", "Alpha")
        payload = json.dumps({"workspacePaths": [str(self.repo)]})
        parsed = json.loads(self.run_hook(args=["--agent", "agy"], payload=payload))
        msg = parsed["injectSteps"][0]["systemMessage"]["systemMessage"]
        self.assertIn("myrepo-a.md [in-progress] Alpha", msg)

    def test_agy_never_falls_back_to_process_cwd(self):
        self.spec("myrepo-a.md", "in-progress", "Alpha")
        out = subprocess.run(
            ["python3", str(SCRIPT), "--agent", "agy"],
            input="{}",
            cwd=str(self.repo),
            capture_output=True, text=True, env=self.env, timeout=30,
        )
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(json.loads(out.stdout), {})

    def test_agy_emits_empty_json_on_noop_disable_and_bad_input(self):
        self.assertEqual(json.loads(self.run_hook(args=["--agent", "agy"])), {})
        self.assertEqual(json.loads(self.run_hook(args=["--agent", "agy"], payload="not json")), {})
        self.spec("myrepo-a.md", "in-progress")
        self.env["AGENT_SESSION_CONTEXT_DISABLE"] = "1"
        self.assertEqual(json.loads(self.run_hook(args=["--agent", "agy"])), {})


if __name__ == "__main__":
    unittest.main()
