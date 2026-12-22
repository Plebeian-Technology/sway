import hashlib
import io
import json
import os
import runpy
import tempfile
import unittest
import sys
import time
from unittest.mock import patch
from pathlib import Path

m = runpy.run_path(str(Path(__file__).with_name("collect.py")))
slot = 1893456000
identity = "a" * 64
cipher = bytes.fromhex("3080060b2a864886f70d0109100117060960864801650304012e") + b"test" * 100

def package(data=cipher, **changes):
    doc = dict(slot=slot, identity=identity, created_at=slot + 1,
               expires_at=slot + 1 + 336 * 3600, sha256=hashlib.sha256(data).hexdigest())
    doc.update(changes)
    encode = lambda: json.dumps(doc, separators=(",", ":")).encode()
    doc["receipt_sha256"] = hashlib.sha256(encode()).hexdigest()
    return encode() + b"\n" + data

class TestCollector(unittest.TestCase):
    def receive(self, data, now=slot + 300):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "snapshot.cms"
            meta = m["receive"](io.BytesIO(data), path, slot, identity, now)
            self.assertEqual(path.read_bytes(), cipher)
            return meta

    def test_receipt(self):
        self.assertEqual(self.receive(package())["created_at"], slot + 1)

    def test_rejections(self):
        for bad in (package()[:-1], package(identity="b"*64), package(data=b"plain"),
                    package(slot=slot-43200), package(expires_at=slot+999),
                    package(created_at=slot-1), package().replace(b'"identity"', b'"unknown"'),
                    package().replace(b'"slot"', b'"slot":0,"slot"'), b""):
            with self.assertRaises(ValueError):
                self.receive(bad)
        with self.assertRaises(ValueError):
            self.receive(package(), slot+43200)

    def test_transfer_and_retry(self):
        current = int(time.time()) // 43200 * 43200
        data = cipher[:15] + bytes.fromhex("a0803080") + cipher[15:]
        raw = package(data, slot=current, created_at=current, expires_at=current+336*3600)
        with tempfile.TemporaryDirectory() as work:
            root = Path(work).resolve()
            stage = root / "stage"
            stage.mkdir(mode=0o700)
            target = m["destination"](root, "Sway-Synthetic-Trial")
            server = Path(__file__).absolute().with_name("serve.py")
            args = [sys.executable, "-I", "-B", "-c",
                    "import sys,runpy,pathlib; sys.exit(runpy.run_path(sys.argv[1])['serve']("
                    "sys.argv[2],pathlib.Path(sys.argv[3]),sys.argv[4],sys.stdout.buffer))",
                    str(server), f"snapshot {current}", str(stage), identity]
            collect = m["collect"]
            with patch.dict(collect.__globals__, CONFIG=root):
                self.assertEqual(collect(args, target, current, identity), "waiting")
                for suffix, body in zip(("json","cms"),raw.split(b"\n",1)):
                    path = stage / f"{current}.{suffix}"
                    path.write_bytes(body)
                    path.chmod(0o600)
                self.assertEqual(collect(args, target, current, identity), "published")
                stamp = m["file_stamp"](target,current)
                self.assertEqual(collect(args, target, current, identity), "duplicate")
                self.assertEqual(stamp,m["file_stamp"](target,current))
                self.assertEqual((target / f"{current}.cms").read_bytes(), data)

    def test_command(self):
        args = m["command"](Path("/local"),"100.64.0.1","testuser",slot)
        self.assertIn("StrictHostKeyChecking=yes",args)
        self.assertIn("BatchMode=yes",args)
        self.assertEqual(args[-1],f"snapshot {slot}")
        for dest in ("example.com","127.0.0.1","100.128.0.1","-V"):
            with self.assertRaises(ValueError):
                m["command"](Path("/local"),dest,"testuser",slot)

if __name__ == "__main__":
    unittest.main()
