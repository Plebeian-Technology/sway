import importlib.util
import os
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("agent", Path(__file__).with_name("agent.py"))
agent = importlib.util.module_from_spec(spec)
spec.loader.exec_module(agent)


class AgentTest(unittest.TestCase):
    def setUp(self):
        self.home = Path(tempfile.mkdtemp()).resolve()
        (self.home / "Library").mkdir()
        self.script = self.home / "collect.py"
        self.script.touch()
        self.loaded = self.disabled = False
        self.calls = []
        self.job = agent.Agent(self.home, self.script)
        mock = patch.object(agent, "invoke", self.fake)
        mock.start()
        self.addCleanup(mock.stop)

    def fake(self, *args):
        self.calls.append(args)
        if args[0] == "/bin/launchctl":
            op = args[1]
            if op == "print":
                if not self.loaded:
                    return 113, ""
                return 0, f"path = {self.job.path}\nstate = waiting\nlast exit code = 0"
            if op == "print-disabled":
                return 0, f'"{agent.LABEL}" => {"disabled" if self.disabled else "enabled"}'
            if op in ("bootstrap", "bootout"):
                self.loaded = op == "bootstrap"
            if op in ("enable", "disable"):
                self.disabled = op == "disable"
        return 0, ""

    def test_cycle(self):
        self.job.install()
        self.assertEqual(self.calls[0][-2:], (str(self.script), "--check"))
        plist = plistlib.loads(self.job.path.read_bytes())
        self.assertTrue(plist["RunAtLoad"])
        self.assertEqual(plist["StartInterval"], 600)
        args = plist["ProgramArguments"]
        self.assertTrue(Path(args[0]).is_absolute())
        self.assertEqual(args[1:], ["-I", "-B", str(self.script)])
        self.assertEqual(self.job.path.stat().st_mode & 0o777, 0o600)
        self.assertIn("loaded", self.job.status())
        self.job.stop()
        self.assertTrue(self.job.path.exists())
        self.assertIn("disabled", self.job.status())
        self.job.install()
        self.assertTrue(self.loaded and not self.disabled)

    def test_status_does_not_create(self):
        self.assertIn("absent", self.job.status())
        self.assertFalse(self.job.path.parent.exists())

    def test_refuses_unrelated_file(self):
        self.job.path.parent.mkdir()
        self.job.path.write_bytes(b"other")
        for op in (self.job.install, self.job.stop):
            with self.assertRaises(ValueError):
                op()
        self.assertEqual(self.job.path.read_bytes(), b"other")

    def test_rejects_symlink(self):
        self.job.path.parent.symlink_to(self.home)
        with self.assertRaises(ValueError):
            self.job.install()

    def test_failed_preflight(self):
        with patch.object(agent, "invoke", return_value=(1, "")):
            with self.assertRaises(ValueError):
                self.job.install()
        self.assertFalse(self.job.path.exists())

    def test_bootstrap_failure_disables(self):
        def fail(*args):
            return (1, "") if args[1] == "bootstrap" else self.fake(*args)
        with patch.object(agent, "invoke", fail):
            with self.assertRaises(ValueError):
                self.job.install()
        self.assertTrue(self.disabled and not self.loaded)


if __name__ == "__main__":
    unittest.main()
