"""Tests for vault-autopush.sh with autopull. Run: python3 autopull/test_vault_autopush.py

Builds a bare remote, the vault checkout ("mac") and a second clone ("other")
that pushes, in a temporary directory with an isolated git configuration.
Agents are the stub from test_autopull, so no model is called.
"""

import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCRIPT = HERE.parent / "vault-autopush.sh"
sys.path.insert(0, str(HERE))
from test_autopull import STUB  # noqa: E402


class VaultAutopushTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        stub = self.root / "claude-stub"
        stub.write_text(STUB)
        stub.chmod(0o755)
        self.plan = self.root / "plan.json"
        self.calls = self.root / "calls.log"
        self.log = self.root / "autopush.log"
        # autopull runs under the same interpreter as the tests.
        shim = self.root / "autopull-shim"
        shim.write_text(f"#!/bin/sh\nexec {sys.executable} {HERE / 'autopull'} \"$@\"\n")
        shim.chmod(0o755)
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith(("GIT_", "AUTOPULL_", "VAULT_"))}
        self.env.update({
            "GIT_CONFIG_GLOBAL": str(self.root / "gitconfig"),
            "GIT_CONFIG_NOSYSTEM": "1",
            "AUTOPULL_STATE_DIR": str(self.root / "state"),
            "AUTOPULL_CLAUDE": str(stub),
            "AUTOPULL_BIN": str(shim),
            "STUB_PLAN": str(self.plan),
            "STUB_LOG": str(self.calls),
            "VAULT_AUTOPUSH_LOG": str(self.log),
            "VAULT_STRAY_DIR": str(self.root / "stray"),
            "TMPDIR": str(self.root),
        })
        (self.root / "gitconfig").write_text(
            "[user]\n name = t\n email = t@example.invalid\n"
            "[init]\n defaultBranch = main\n")
        self.set_plan(resolver=[], reviewer=[])
        self.remote = self.root / "remote.git"
        self.git(self.root, "init", "-q", "--bare", str(self.remote))
        self.other = self.root / "other"
        self.git(self.root, "clone", "-q", str(self.remote), str(self.other))
        self.write(self.other, "a.md", "# Notes\n\nline one\nline two\nline three\n")
        self.commit(self.other, "initial")
        self.git(self.other, "push", "-q", "origin", "main")
        self.vault = self.root / "mac"
        self.git(self.root, "clone", "-q", str(self.remote), str(self.vault))
        self.env["VAULT_DIR"] = str(self.vault)

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, cwd, *args):
        res = subprocess.run(["git", "-C", str(cwd), *args], capture_output=True,
                             text=True, env=self.env)
        if res.returncode:
            raise AssertionError(f"git {args}: {res.stderr}")
        return res.stdout.strip()

    def write(self, repo, path, text):
        (repo / path).parent.mkdir(parents=True, exist_ok=True)
        (repo / path).write_text(text)

    def commit(self, repo, msg):
        self.git(repo, "add", "-A")
        self.git(repo, "commit", "-q", "-m", msg)

    def push_other(self, files, msg="other machine"):
        for path, text in files.items():
            self.write(self.other, path, text)
        self.commit(self.other, msg)
        self.git(self.other, "push", "-q", "origin", "main")

    def set_plan(self, **plan):
        self.plan.write_text(json.dumps(plan))

    def autopush(self):
        return subprocess.run(["bash", str(SCRIPT)], capture_output=True, text=True,
                              env=self.env)

    def remote_file(self, path):
        return subprocess.run(["git", "--git-dir", str(self.remote), "show", f"main:{path}"],
                              capture_output=True, text=True, env=self.env).stdout

    def logtext(self):
        return self.log.read_text() if self.log.exists() else ""

    def ahead(self):
        return self.git(self.vault, "rev-list", "--count", "origin/main..HEAD")

    def test_new_note_is_committed_and_pushed(self):
        self.write(self.vault, "new.md", "hello\n")
        self.assertEqual(self.autopush().returncode, 0, self.logtext())
        self.assertEqual(self.remote_file("new.md"), "hello\n")
        self.assertIn("pushed", self.logtext())

    def test_stray_ref_file_is_moved_out_and_the_run_continues(self):
        # A conflict copy from a file-sync tool, naming a commit git cannot find.
        refs = self.vault / ".git" / "refs" / "remotes" / "origin"
        (refs / "main 2").write_text("1" * 40 + "\n")
        self.push_other({"b.md": "from the other machine\n"})
        self.write(self.vault, "new.md", "hello\n")
        self.assertEqual(self.autopush().returncode, 0, self.logtext())
        self.assertEqual(self.remote_file("new.md"), "hello\n")
        self.assertFalse((refs / "main 2").exists())
        kept = list((self.root / "stray").glob("*/refs/remotes/origin/main 2"))
        self.assertEqual([p.read_text() for p in kept], ["1" * 40 + "\n"])
        self.assertIn("moved stray ref file", self.logtext())

    def test_valid_refs_are_left_alone(self):
        self.git(self.vault, "branch", "feature/x-2")
        self.git(self.vault, "tag", "v2")
        before = self.git(self.vault, "for-each-ref")
        self.assertEqual(self.autopush().returncode, 0, self.logtext())
        self.assertEqual(self.git(self.vault, "for-each-ref"), before)
        self.assertFalse((self.root / "stray").exists())

    def test_upstream_change_is_merged_before_committing(self):
        self.write(self.vault, "new.md", "hello\n")
        self.push_other({"b.md": "from the other machine\n"})
        self.assertEqual(self.autopush().returncode, 0, self.logtext())
        self.assertEqual(self.remote_file("new.md"), "hello\n")
        self.assertEqual(self.remote_file("b.md"), "from the other machine\n")
        self.assertEqual(self.ahead(), "0")
        # Linear history: the auto-commit sits on top of the other machine's commit.
        self.assertEqual(self.git(self.vault, "log", "-2", "--format=%s").splitlines()[1],
                         "other machine")

    def test_old_unpushed_auto_commits_are_merged_and_pushed(self):
        self.write(self.vault, "old.md", "left behind\n")
        self.commit(self.vault, "chore: auto-sync vault (1 files)")
        self.push_other({"b.md": "from the other machine\n"})
        self.assertEqual(self.autopush().returncode, 0, self.logtext())
        self.assertIn("undid 1 unpushed auto-sync commit", self.logtext())
        self.assertEqual(self.remote_file("old.md"), "left behind\n")
        self.assertEqual(self.remote_file("b.md"), "from the other machine\n")

    def test_other_local_commits_are_not_rewritten(self):
        self.write(self.vault, "mine.md", "by hand\n")
        self.commit(self.vault, "docs: written by hand")
        mine = self.git(self.vault, "rev-parse", "HEAD")
        self.push_other({"b.md": "x\n"})
        self.autopush()
        self.assertIn(mine, self.git(self.vault, "rev-list", "HEAD"))
        self.assertEqual(self.remote_file("mine.md"), "")
        self.assertIn("not committing", self.logtext())

    def test_conflict_resolved_by_agents_then_pushed(self):
        self.write(self.vault, "a.md", "# Notes\n\nline one MAC\nline two\nline three\n")
        self.push_other({"a.md": "# Notes\n\nline one OTHER\nline two\nline three\n"})
        merged = "# Notes\n\nline one MAC and OTHER\nline two\nline three\n"
        self.set_plan(resolver=[{"files": {"a.md": merged}}], reviewer=[{"verdict": "approve"}])
        self.assertEqual(self.autopush().returncode, 0, self.logtext())
        self.assertEqual(self.remote_file("a.md"), merged)
        self.assertEqual(self.ahead(), "0")

    def test_escalated_conflict_commits_and_pushes_nothing(self):
        local = "# Notes\n\nline one MAC\nline two\nline three\n"
        self.write(self.vault, "a.md", local)
        self.push_other({"a.md": "# Notes\n\nline one OTHER\nline two\nline three\n"})
        head = self.git(self.vault, "rev-parse", "HEAD")
        self.set_plan(resolver=[{"verdict": "escalate"}], reviewer=[])
        self.autopush()
        self.assertEqual(self.git(self.vault, "rev-parse", "HEAD"), head)
        self.assertEqual((self.vault / "a.md").read_text(), local)
        self.assertIn("OTHER", self.remote_file("a.md"))
        self.assertIn("not committing", self.logtext())
        # A later run with a new unrelated note starts no agents and still waits.
        self.write(self.vault, "later.md", "written while waiting\n")
        self.autopush()
        self.assertEqual(len(self.calls.read_text().splitlines()), 1)
        self.assertEqual(self.git(self.vault, "rev-parse", "HEAD"), head)

    def test_refused_push_undoes_the_auto_commit(self):
        hook = self.remote / "hooks" / "pre-receive"
        hook.write_text("#!/bin/sh\necho refused >&2\nexit 1\n")
        hook.chmod(0o755)
        self.write(self.vault, "new.md", "hello\n")
        head = self.git(self.vault, "rev-parse", "HEAD")
        self.assertNotEqual(self.autopush().returncode, 0)
        self.assertIn("auto-commit undone", self.logtext())
        self.assertEqual(self.git(self.vault, "rev-parse", "HEAD"), head)
        self.assertEqual((self.vault / "new.md").read_text(), "hello\n")
        hook.unlink()
        self.assertEqual(self.autopush().returncode, 0, self.logtext())
        self.assertEqual(self.remote_file("new.md"), "hello\n")


LAUNCHER_SRC = HERE.parent / "launchagents" / "vault-autopush-launcher.c"


@unittest.skipUnless(shutil.which("cc"), "needs a C compiler")
class LauncherTest(unittest.TestCase):
    """The launcher built with a stand-in script path, as setup does."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.script = self.root / "stand-in.sh"
        self.out = self.root / "out"
        self.launcher = self.root / "launcher"
        subprocess.run(["cc", "-O2", "-Wall", "-Wextra", "-Werror",
                        f'-DVAULT_AUTOPUSH_SCRIPT="{self.script}"',
                        "-o", str(self.launcher), str(LAUNCHER_SRC)], check=True)

    def tearDown(self):
        self.tmp.cleanup()

    def run_with(self, body, **kw):
        self.script.write_text(body)
        env = dict(os.environ, OUT=str(self.out), VAULT_DIR="/some/vault")
        return subprocess.Popen([str(self.launcher)], env=env, **kw)

    def test_runs_the_script_with_bash_and_the_job_environment(self):
        proc = self.run_with('echo "$BASH_VERSION|$VAULT_DIR|$0" > "$OUT"\n')
        self.assertEqual(proc.wait(timeout=10), 0)
        bash_version, vault, script = self.out.read_text().strip().split("|")
        self.assertTrue(bash_version)
        self.assertEqual(vault, "/some/vault")
        self.assertEqual(script, str(self.script))

    def test_returns_the_script_exit_code(self):
        self.assertEqual(self.run_with("exit 3\n").wait(timeout=10), 3)

    def test_script_runs_as_a_child_not_in_place(self):
        proc = self.run_with('echo "$PPID" > "$OUT"\n')
        self.assertEqual(proc.wait(timeout=10), 0)
        self.assertEqual(int(self.out.read_text()), proc.pid)

    def test_sigterm_is_passed_to_the_script(self):
        proc = self.run_with(
            "trap 'echo term > \"$OUT\"; exit 7' TERM\n"
            'echo ready > "$OUT"\n'
            "while :; do sleep 0.1; done\n")
        deadline = time.monotonic() + 10
        while not (self.out.exists() and self.out.read_text() == "ready\n"):
            self.assertLess(time.monotonic(), deadline, "script did not start")
            time.sleep(0.05)
        proc.send_signal(signal.SIGTERM)
        self.assertEqual(proc.wait(timeout=10), 7)
        self.assertEqual(self.out.read_text(), "term\n")


if __name__ == "__main__":
    unittest.main(verbosity=2)
