"""Every new workspace gets the chief of staff (orchestrator) folder."""
import os
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIB = os.path.join(ROOT, "template", "skills", "add-teammate", "lib.sh")
WS = os.path.join(ROOT, "template", "skills", "add-teammate", "workspace")


def write_workspace(dest):
    script = (
        'set -e; . "$1"; os_write_workspace "$2" mia "Mia Lane" acme "Acme Co" "$3" >/dev/null'
    )
    env = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.com",
               GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.com")
    subprocess.run(["bash", "-c", script, "x", LIB, dest, WS], check=True, env=env,
                   capture_output=True, text=True)


class WorkspaceOrchestratorTests(unittest.TestCase):
    def test_new_workspace_has_filled_orchestrator_folder(self):
        with tempfile.TemporaryDirectory() as tmp:
            dest = os.path.join(tmp, "mia")
            write_workspace(dest)
            orch = os.path.join(dest, "orchestrator")
            for part in ("ORCHESTRATOR.md", "OPEN.md", "memory/MEMORY.md",
                         "logs/README.md", "briefs/README.md"):
                self.assertTrue(os.path.isfile(os.path.join(orch, part)), part)
            text = open(os.path.join(orch, "ORCHESTRATOR.md")).read()
            self.assertIn("person: mia", text)
            self.assertIn("Mia Lane", text)
            self.assertNotIn("{{", text)
            self.assertNotIn("{{", open(os.path.join(orch, "OPEN.md")).read())

    def test_existing_orchestrator_folder_is_kept(self):
        with tempfile.TemporaryDirectory() as tmp:
            dest = os.path.join(tmp, "mia")
            os.makedirs(os.path.join(dest, "orchestrator"))
            mine = os.path.join(dest, "orchestrator", "ORCHESTRATOR.md")
            with open(mine, "w") as f:
                f.write("mine\n")
            write_workspace(dest)
            self.assertEqual(open(mine).read(), "mine\n")
            self.assertFalse(os.path.exists(os.path.join(dest, "orchestrator", "OPEN.md")))


if __name__ == "__main__":
    unittest.main()
