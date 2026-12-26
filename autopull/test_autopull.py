"""Tests for autopull. Run: python3 autopull/test_autopull.py

Each test builds a bare remote, the checkout under test and a second clone
that pushes upstream changes, all in a temporary directory with an isolated
git configuration. The agent command is a stub that follows a scripted plan,
so no model is called.
"""

import json
import os
import subprocess
import sys
import tempfile
import textwrap
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent / "autopull"

STUB = textwrap.dedent("""\
    #!/usr/bin/env python3
    import json, os, sys
    from pathlib import Path
    prompt = sys.stdin.read()
    role = "resolver" if "You are resolving" in prompt else "reviewer"
    plan_path = Path(os.environ["STUB_PLAN"])
    plan = json.loads(plan_path.read_text())
    step = plan[role].pop(0)
    plan_path.write_text(json.dumps(plan))
    with open(os.environ["STUB_LOG"], "a") as fh:
        fh.write(json.dumps({"role": role, "cwd": os.getcwd(),
                             "agent_env": os.environ.get("AUTOPULL_AGENT"),
                             "second": "Second attempt" in prompt}) + "\\n")
    for path, content in step.get("files", {}).items():
        target = Path(path) if os.path.isabs(path) else Path.cwd() / path
        if content is None:
            target.unlink()
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(content)
    if role == "resolver":
        verdict = {"verdict": step.get("verdict", "clean"), "summary": "stub",
                   "files": [{"path": p, "decision": "stub", "reason": "stub"}
                             for p in step.get("files", {})]}
    else:
        verdict = {"verdict": step["verdict"], "summary": "stub review",
                   "findings": [{"path": "a.md", "problem": "stub finding"}]
                   if step["verdict"] == "reject" else []}
    print(json.dumps({"type": "result", "total_cost_usd": 0,
                      "structured_output": verdict}))
""")


class AutopullTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith(("GIT_", "AUTOPULL_"))}
        stub = self.root / "claude-stub"
        stub.write_text(STUB)
        stub.chmod(0o755)
        self.plan = self.root / "plan.json"
        self.calls = self.root / "calls.log"
        self.env.update({
            "GIT_CONFIG_GLOBAL": str(self.root / "gitconfig"),
            "GIT_CONFIG_NOSYSTEM": "1",
            "AUTOPULL_STATE_DIR": str(self.root / "state"),
            "AUTOPULL_CLAUDE": str(stub),
            "STUB_PLAN": str(self.plan),
            "STUB_LOG": str(self.calls),
        })
        (self.root / "gitconfig").write_text(
            "[user]\n name = t\n email = t@example.invalid\n"
            "[init]\n defaultBranch = main\n")
        self.set_plan(resolver=[], reviewer=[])
        remote = self.root / "remote.git"
        self.git(self.root, "init", "-q", "--bare", str(remote))
        self.other = self.root / "other"
        self.git(self.root, "clone", "-q", str(remote), str(self.other))
        self.write(self.other, "a.md", "# Notes\n\nline one\nline two\nline three\n")
        self.write(self.other, "conf.json", '{"a": 1, "b": 2}\n')
        self.write(self.other, "keep.txt", "keep\n")
        self.commit(self.other, "initial")
        self.git(self.other, "push", "-q", "origin", "main")
        self.repo = self.root / "repo"
        self.git(self.root, "clone", "-q", str(remote), str(self.repo))

    def tearDown(self):
        self.tmp.cleanup()

    # helpers
    def git(self, cwd, *args):
        res = subprocess.run(["git", "-C", str(cwd), *args], capture_output=True,
                             text=True, env=self.env)
        if res.returncode:
            raise AssertionError(f"git {args}: {res.stderr}")
        return res.stdout.strip()

    def write(self, repo, path, text):
        target = repo / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)

    def commit(self, repo, msg):
        self.git(repo, "add", "-A")
        self.git(repo, "commit", "-q", "-m", msg)

    def push_upstream(self, files, msg="upstream change"):
        for path, text in files.items():
            if text is None:
                (self.other / path).unlink()
            else:
                self.write(self.other, path, text)
        self.commit(self.other, msg)
        self.git(self.other, "push", "-q", "origin", "main")
        return self.git(self.other, "rev-parse", "HEAD")

    def autopull(self, *args, check=True):
        res = subprocess.run([sys.executable, str(SCRIPT), *args], capture_output=True,
                             text=True, env=self.env)
        if check and res.returncode:
            raise AssertionError(f"autopull {args} failed: {res.stderr}")
        return res

    def run_pull(self):
        return self.autopull("run", str(self.repo))

    def set_plan(self, **plan):
        self.plan.write_text(json.dumps(plan))

    def agent_calls(self):
        if not self.calls.exists():
            return []
        return [json.loads(line) for line in self.calls.read_text().splitlines()]

    def head(self):
        return self.git(self.repo, "rev-parse", "HEAD")

    def records(self):
        d = self.root / "state" / "escalations"
        return [json.loads(p.read_text()) for p in sorted(d.glob("*.json"))] if d.exists() else []

    def status(self):
        return subprocess.run(["git", "-C", str(self.repo), "status", "--porcelain"],
                              capture_output=True, text=True, env=self.env).stdout.rstrip("\n")

    # tests
    def test_up_to_date_does_nothing(self):
        before = self.head()
        self.run_pull()
        self.assertEqual(self.head(), before)
        self.assertEqual(self.agent_calls(), [])

    def test_clean_checkout_fast_forwards(self):
        up = self.push_upstream({"new.txt": "new\n"})
        self.run_pull()
        self.assertEqual(self.head(), up)
        self.assertEqual(self.status(), "")

    def test_non_overlapping_local_work_is_kept_without_agents(self):
        self.write(self.repo, "keep.txt", "keep, edited locally\n")
        self.write(self.repo, "untracked.md", "mine\n")
        up = self.push_upstream({"a.md": "# Notes\n\nline one\nline two\nline three\nupstream\n"})
        self.run_pull()
        self.assertEqual(self.head(), up)
        self.assertEqual((self.repo / "keep.txt").read_text(), "keep, edited locally\n")
        self.assertEqual((self.repo / "untracked.md").read_text(), "mine\n")
        self.assertIn("upstream", (self.repo / "a.md").read_text())
        self.assertEqual(sorted(self.status().splitlines()),
                         [" M keep.txt", "?? untracked.md"])
        self.assertEqual(self.agent_calls(), [])
        self.assertTrue(self.git(self.repo, "for-each-ref", "refs/autopull/backup"))

    def test_identical_untracked_file_arriving_upstream_is_clean(self):
        # The case that blocked stash + pull + pop: the same new file locally and upstream.
        self.write(self.repo, "same.md", "identical\n")
        up = self.push_upstream({"same.md": "identical\n"})
        self.run_pull()
        self.assertEqual(self.head(), up)
        self.assertEqual(self.status(), "")
        self.assertEqual(self.agent_calls(), [])

    def test_conflict_resolved_reviewed_and_applied(self):
        self.write(self.repo, "a.md", "# Notes\n\nline one LOCAL\nline two\nline three\n")
        up = self.push_upstream({"a.md": "# Notes\n\nline one UPSTREAM\nline two\nline three\n"})
        merged = "# Notes\n\nline one LOCAL and UPSTREAM\nline two\nline three\n"
        self.set_plan(resolver=[{"files": {"a.md": merged}}], reviewer=[{"verdict": "approve"}])
        self.run_pull()
        self.assertEqual(self.head(), up)
        self.assertEqual((self.repo / "a.md").read_text(), merged)
        self.assertEqual(self.status(), " M a.md")
        roles = [c["role"] for c in self.agent_calls()]
        self.assertEqual(roles, ["resolver", "reviewer"])
        self.assertTrue(all(c["agent_env"] == "1" for c in self.agent_calls()))
        self.assertEqual(self.records()[-1]["status"], "auto-applied")
        self.assertFalse((self.root / "state" / "work").exists()
                         and any((self.root / "state" / "work").iterdir()))

    def test_one_retry_after_rejection_then_apply(self):
        self.write(self.repo, "a.md", "# Notes\n\nline one LOCAL\nline two\nline three\n")
        up = self.push_upstream({"a.md": "# Notes\n\nline one UPSTREAM\nline two\nline three\n"})
        self.set_plan(
            resolver=[{"files": {"a.md": "# Notes\n\nline one LOCAL\nline two\nline three\n"}},
                      {"files": {"a.md": "# Notes\n\nline one BOTH\nline two\nline three\n"}}],
            reviewer=[{"verdict": "reject"}, {"verdict": "approve"}])
        self.run_pull()
        calls = self.agent_calls()
        self.assertEqual([c["role"] for c in calls],
                         ["resolver", "reviewer", "resolver", "reviewer"])
        self.assertTrue(calls[2]["second"])
        self.assertEqual(self.head(), up)
        self.assertIn("BOTH", (self.repo / "a.md").read_text())

    def test_two_rejections_escalate_and_leave_checkout_alone(self):
        local = "# Notes\n\nline one LOCAL\nline two\nline three\n"
        self.write(self.repo, "a.md", local)
        base = self.head()
        self.push_upstream({"a.md": "# Notes\n\nline one UPSTREAM\nline two\nline three\n"})
        self.set_plan(resolver=[{"files": {"a.md": "x " * 20 + "\n"}},
                                {"files": {"a.md": "# Notes\n\nline one BOTH\nline two\nline three\n"}}],
                      reviewer=[{"verdict": "reject"}, {"verdict": "reject"}])
        self.run_pull()
        self.assertEqual(self.head(), base)
        self.assertEqual((self.repo / "a.md").read_text(), local)
        rec = self.records()[-1]
        self.assertEqual(rec["status"], "open")
        self.assertEqual(rec["reason"], "reviewer rejected twice")
        # Paused: a second run starts no agents.
        self.run_pull()
        self.assertEqual(len(self.agent_calls()), 4)
        # The hook reports it, and is silent inside agent runs.
        hook = json.loads(self.autopull("hook").stdout)
        self.assertIn(f"#{rec['id']}", hook["systemMessage"])
        self.assertIn("apply", hook["hookSpecificOutput"]["additionalContext"])
        agy_hook = json.loads(self.autopull("hook", "--agent", "agy").stdout)
        agy_msg = agy_hook["injectSteps"][0]["systemMessage"]
        self.assertIn(f"#{rec['id']}", agy_msg["metadata"]["user_markdown"])
        self.assertIn("apply", agy_msg["systemMessage"])
        quiet = subprocess.run([sys.executable, str(SCRIPT), "hook"], capture_output=True,
                               text=True, env=dict(self.env, AUTOPULL_AGENT="1"))
        self.assertEqual(quiet.stdout, "")
        agy_quiet = subprocess.run([sys.executable, str(SCRIPT), "hook", "--agent", "agy"],
                                   capture_output=True, text=True,
                                   env=dict(self.env, AUTOPULL_AGENT="1"))
        self.assertEqual(json.loads(agy_quiet.stdout), {})
        agy_disabled = subprocess.run([sys.executable, str(SCRIPT), "hook", "--agent", "agy"],
                                      capture_output=True, text=True,
                                      env=dict(self.env, AUTOPULL_DISABLE="1"))
        self.assertEqual(json.loads(agy_disabled.stdout), {})
        # The user applies the proposal.
        self.autopull("apply", str(rec["id"]))
        self.assertIn("BOTH", (self.repo / "a.md").read_text())
        self.assertEqual(self.records()[-1]["status"], "applied")
        self.assertEqual(self.autopull("hook").stdout, "")
        self.assertEqual(json.loads(self.autopull("hook", "--agent", "agy").stdout), {})

    def test_discard_stops_retries_until_something_changes(self):
        self.write(self.repo, "a.md", "# Notes\n\nline one LOCAL\nline two\nline three\n")
        self.push_upstream({"a.md": "# Notes\n\nline one UPSTREAM\nline two\nline three\n"})
        self.set_plan(resolver=[{"verdict": "escalate"}], reviewer=[])
        self.run_pull()
        rec = self.records()[-1]
        self.assertEqual(rec["reason"], "resolver escalated")
        self.autopull("discard", str(rec["id"]))
        self.run_pull()
        self.assertEqual(len(self.agent_calls()), 1)
        # An unrelated edit does not change the conflict: still no retry.
        self.write(self.repo, "keep.txt", "changed\n")
        self.run_pull()
        self.assertEqual(len(self.agent_calls()), 1)
        # Editing the conflicted file is a new situation: autopull tries again.
        self.write(self.repo, "a.md", "# Notes\n\nline one LOCAL v2\nline two\nline three\n")
        self.set_plan(resolver=[{"verdict": "escalate"}], reviewer=[])
        self.run_pull()
        self.assertEqual(len(self.agent_calls()), 2)

    def test_apply_uses_edits_made_in_the_worktree_after_escalation(self):
        self.write(self.repo, "a.md", "# Notes\n\nline one LOCAL\nline two\nline three\n")
        up = self.push_upstream({"a.md": "# Notes\n\nline one UPSTREAM\nline two\nline three\n"})
        self.set_plan(resolver=[{"verdict": "escalate"}], reviewer=[])
        self.run_pull()
        rec = self.records()[-1]
        self.assertIsNone(rec.get("result"))
        wt = self.root / "state" / "work" / next((self.root / "state" / "work").iterdir()).name
        # Markers still in place: apply refuses.
        refused = self.autopull("apply", str(rec["id"]), check=False)
        self.assertNotEqual(refused.returncode, 0)
        self.assertIn("conflict markers", refused.stderr)
        # The user's choice, written into the worktree, is applied.
        (wt / "a.md").write_text("# Notes\n\nline one UPSTREAM\nline two\nline three\n")
        self.autopull("apply", str(rec["id"]))
        self.assertEqual(self.head(), up)
        self.assertIn("UPSTREAM", (self.repo / "a.md").read_text())
        self.assertEqual(self.records()[-1]["status"], "applied")

    def test_invalid_json_fails_checks_without_review(self):
        self.write(self.repo, "conf.json", '{"a": 1, "b": 3}\n')
        self.push_upstream({"conf.json": '{"a": 2, "b": 2}\n'})
        self.set_plan(resolver=[{"files": {"conf.json": '{"a": 2, "b": 3,}\n'}}], reviewer=[])
        self.run_pull()
        self.assertEqual([c["role"] for c in self.agent_calls()], ["resolver"])
        rec = self.records()[-1]
        self.assertEqual(rec["reason"], "automatic checks failed")
        self.assertTrue(any("valid JSON" in n for n in rec["notes"]))

    def test_dropping_a_local_change_to_an_upstream_deletion_is_caught(self):
        self.write(self.repo, "keep.txt", "important local edit\n")
        self.push_upstream({"keep.txt": None})
        self.set_plan(resolver=[{"files": {"keep.txt": None}}], reviewer=[])
        self.run_pull()
        rec = self.records()[-1]
        self.assertEqual(rec["reason"], "automatic checks failed")
        self.assertTrue(any("changed locally" in n for n in rec["notes"]))
        self.assertEqual((self.repo / "keep.txt").read_text(), "important local edit\n")

    def test_local_commits_escalate_without_agents(self):
        self.write(self.repo, "keep.txt", "committed locally\n")
        self.commit(self.repo, "local commit")
        base = self.head()
        self.push_upstream({"new.txt": "new\n"})
        self.run_pull()
        self.assertEqual(self.head(), base)
        self.assertEqual(self.agent_calls(), [])
        self.assertEqual(self.records()[-1]["reason"], "local commits are not on upstream")

    def test_unrelated_edit_during_resolution_is_kept(self):
        self.write(self.repo, "a.md", "# Notes\n\nline one LOCAL\nline two\nline three\n")
        up = self.push_upstream({"a.md": "# Notes\n\nline one UPSTREAM\nline two\nline three\n"})
        # The stub also edits another file in the user's checkout, as if they kept working.
        self.set_plan(resolver=[{"files": {"a.md": "# Notes\n\nline one BOTH\nline two\nline three\n",
                                           str(self.repo / "keep.txt"): "edited meanwhile\n"}}],
                      reviewer=[{"verdict": "approve"}])
        self.run_pull()
        self.assertEqual(self.head(), up)
        self.assertEqual((self.repo / "keep.txt").read_text(), "edited meanwhile\n")
        self.assertIn("BOTH", (self.repo / "a.md").read_text())
        self.assertEqual(self.records()[-1]["status"], "auto-applied")

    def test_overlapping_edit_during_resolution_is_not_overwritten(self):
        self.write(self.repo, "a.md", "# Notes\n\nline one LOCAL\nline two\nline three\n")
        self.push_upstream({"a.md": "# Notes\n\nline one UPSTREAM\nline two\nline three\n"})
        later = "# Notes\n\nline one LOCAL, edited again\nline two\nline three\n"
        self.set_plan(resolver=[{"files": {"a.md": "# Notes\n\nline one BOTH\nline two\nline three\n",
                                           str(self.repo / "a.md"): later}}],
                      reviewer=[{"verdict": "approve"}])
        base = self.head()
        self.run_pull()
        self.assertEqual(self.head(), base)
        self.assertEqual((self.repo / "a.md").read_text(), later)
        self.assertEqual(self.records()[-1]["status"], "superseded")

    def test_unrelated_edits_do_not_restart_agents_while_escalated(self):
        self.write(self.repo, "a.md", "# Notes\n\nline one LOCAL\nline two\nline three\n")
        up = self.push_upstream({"a.md": "# Notes\n\nline one UPSTREAM\nline two\nline three\n"})
        self.set_plan(resolver=[{"verdict": "escalate"}], reviewer=[])
        self.run_pull()
        rec = self.records()[-1]
        self.write(self.repo, "new-note.md", "written while waiting\n")
        self.run_pull()
        self.assertEqual(len(self.agent_calls()), 1)
        self.assertEqual(self.records()[-1]["status"], "open")
        # Applying the user's choice keeps the note written meanwhile.
        wt = next((self.root / "state" / "work").iterdir())
        (wt / "a.md").write_text("# Notes\n\nline one UPSTREAM\nline two\nline three\n")
        self.autopull("apply", str(rec["id"]))
        self.assertEqual(self.head(), up)
        self.assertEqual((self.repo / "new-note.md").read_text(), "written while waiting\n")

    def test_interrupted_run_is_retried(self):
        self.write(self.repo, "a.md", "# Notes\n\nline one LOCAL\nline two\nline three\n")
        self.push_upstream({"a.md": "# Notes\n\nline one UPSTREAM\nline two\nline three\n"})
        self.set_plan(resolver=[{"verdict": "escalate"}], reviewer=[])
        self.run_pull()
        rec_path = self.root / "state" / "escalations" / "1.json"
        rec = json.loads(rec_path.read_text())
        rec["status"] = "working"
        rec_path.write_text(json.dumps(rec))
        self.set_plan(resolver=[{"verdict": "escalate"}], reviewer=[])
        self.run_pull()
        self.assertEqual(self.records()[0]["status"], "interrupted")
        self.assertEqual(len(self.agent_calls()), 2)

    def test_merge_in_progress_is_left_alone(self):
        self.push_upstream({"new.txt": "new\n"})
        gitdir = Path(self.git(self.repo, "rev-parse", "--absolute-git-dir"))
        (gitdir / "MERGE_HEAD").write_text(self.head() + "\n")
        before = self.head()
        self.run_pull()
        self.assertEqual(self.head(), before)


if __name__ == "__main__":
    unittest.main(verbosity=2)
