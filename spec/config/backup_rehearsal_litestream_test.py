"""Exercise the local file replica runner using a synthetic Docker executable."""

import sys
import sqlite3
import subprocess
import tempfile
import unittest
from contextlib import closing
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts/backup_rehearsal/litestream.sh"
MOCK = """#!/usr/bin/env python3
import os, sys, shutil
from pathlib import Path
a = sys.argv[1:]
assert a[0] == '--host=unix:///var/run/docker.sock'
assert a[1] == '--config' and a[2].endswith('/client')
assert "DOCKER_HOST" not in os.environ
if a[3] == "stop":
    assert a[4:] == ["--time=5", "a"*64]
    (Path(a[2]).parent / "stopped").touch()
    sys.exit(0)
assert '--pull=never' in a and '--network=none' in a and '--read-only' in a
assert '--cap-drop=ALL' in a and '--security-opt=no-new-privileges' in a
assert 'litestream/litestream@sha256:f45ca298a567bef6edd23d43429b5f80721473a9a9719e467f11d7888999403e' in a
root = Path(a[2]).parent
if (root.parent / 'fail').exists():
    Path(a[a.index("--cidfile")+1]).write_text("a"*64)
    sys.exit(1)
if 'replicate' in a:
    assert a[-5:] == ['replicate','-once','-force-snapshot','/data/sample.db','file:///replica']
    shutil.copyfile(root/'writer/sample.db', root/'replica/test.ltx')
else:
    assert a[-4:] == ['restore','-o','/data/result.db','file:///replica']
    assert any(i.endswith('dst=/replica,readonly') for i in a)
    shutil.copyfile(root/'replica/test.ltx', root/'restore/result.db')
    if (root.parent/'change').exists():
        (root/'replica/unexpected').touch()
"""


class FileReplica(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp()).resolve()
        docker = self.root / "docker"
        docker.write_text(MOCK)
        docker.chmod(0o700)
        self.snapshot = self.root / "snapshot.sqlite3"
        with closing(sqlite3.connect(self.snapshot)) as db:
            db.execute("CREATE TABLE sample(id INTEGER PRIMARY KEY, value TEXT)")
            db.execute("INSERT INTO sample(value) VALUES('backup-rehearsal-committed-v1')")
            db.commit()
        self.snapshot.chmod(0o600)

    def invoke(self, answer="litestream"):
        return subprocess.run(["bash", SCRIPT, self.root], text=True, input=answer+"\n",
                              capture_output=True, env={"PATH": f"{self.root}:{Path(sys.executable).parent}:/usr/bin:/bin",
                                                        "DOCKER_HOST": "invalid"}).returncode

    def test_success_and_collision(self):
        self.assertEqual(self.invoke(), 0)
        self.assertNotEqual(self.invoke(), 0)

    def test_invalid_approval(self):
        self.assertNotEqual(self.invoke("no"), 0)
        self.assertFalse((self.root / "litestream").exists())

    def test_bad_permissions(self):
        self.root.chmod(0o755)
        self.assertNotEqual(self.invoke(), 0)

    def test_invalid_marker(self):
        with closing(sqlite3.connect(self.snapshot)) as db:
            db.execute("INSERT INTO sample DEFAULT VALUES")
            db.commit()
        self.assertNotEqual(self.invoke(), 0)
        self.assertFalse((self.root / "litestream").exists())

    def test_failed_launch(self):
        (self.root / "fail").touch()
        self.assertNotEqual(self.invoke(), 0)

        self.assertTrue((self.root / "litestream/stopped").exists())

    def test_changed_replica(self):
        (self.root / "change").touch()
        self.assertNotEqual(self.invoke(), 0)


if __name__ == "__main__":
    unittest.main()
