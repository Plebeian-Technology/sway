import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import serve


class SnapshotTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.stage = Path(scratch.name).resolve() / "stage"
        self.stage.mkdir(mode=0o700)
        self.slot = 1893456000
        self.command = f"snapshot {self.slot}"
        self.receipt = self.stage / f"{self.slot}.json"
        self.file = self.stage / f"{self.slot}.cms"
        self.identity = serve.identity_for(b"synthetic")
        self.payload = bytes.fromhex("3080060b2a864886f70d0109100117a0803080"
                                     "060960864801650304012e") + bytes(100)
        self.write()

    def write(self, **changes):
        fields = dict(slot=self.slot, identity=self.identity, created_at=self.slot,
                      expires_at=self.slot+336*3600, sha256=hashlib.sha256(self.payload).hexdigest())
        fields.update(changes)
        encode = lambda data: json.dumps(data, separators=(",", ":")).encode()
        fields["receipt_sha256"] = hashlib.sha256(encode(fields)).hexdigest()
        self.raw = encode(fields)
        self.receipt.write_bytes(self.raw)
        self.file.write_bytes(self.payload)
        for path in (self.file, self.receipt):
            path.chmod(0o600)

    def check(self, code=1, command=None, now=None):
        out = io.BytesIO()
        status = serve.serve(self.command if command is None else command, self.stage,
                             self.identity, out, lambda: self.slot if now is None else now)
        self.assertEqual(status, code)
        self.assertEqual(out.getvalue(), self.raw+b"\n"+self.payload if code == 0 else b"")

    def test_current_only(self):
        self.check(0)
        self.receipt.write_bytes(self.raw+b"\n")
        self.check(0, now=self.slot+43199)
        self.check(now=self.slot-1)
        self.check(now=self.slot+43200)
        for cmd in ("", "snapshot", "snapshot 0"+str(self.slot), "snapshot ../",
                    self.command+"\n", self.command+" ", self.command+"; true"):
            self.check(command=cmd)

    def test_absent_or_incomplete(self):
        self.receipt.unlink()
        self.check()
        self.file.unlink()
        self.check(3)
        self.write()
        self.file.unlink()
        self.check()

    def test_receipt(self):
        for changes in (dict(identity="0"*64), dict(slot=self.slot-1), dict(created_at=True),
                        dict(created_at=self.slot+1), dict(expires_at=self.slot+1),
                        dict(extra=1), dict(sha256="0"*64)):
            self.write(**changes)
            self.check()
        self.write()
        for raw in (self.raw[:-2]+b'0"}' if self.raw[-3] != 48 else self.raw[:-2]+b'1"}',
                    b'{"slot":0,'+self.raw[1:], self.raw+b"\n\n"):
            self.receipt.write_bytes(raw)
            self.check()

    def test_substitution(self):
        self.file.write_bytes(self.payload+b"x")
        self.check()
        self.payload = b"SQLite format 3\0" + bytes(4096)
        self.write()
        self.check()

    def test_access(self):
        with patch.object(serve.os, "geteuid", return_value=999999):
            self.check()
        for path in (self.file, self.receipt, self.stage):
            mode = path.stat().st_mode & 0o777
            path.chmod(mode|0o040)
            self.check()
            path.chmod(mode)
            saved = path.with_suffix(".saved")
            path.rename(saved)
            path.symlink_to(saved)
            self.check()
            path.unlink()
            saved.rename(path)
        link = self.stage / "link"
        os.link(self.file, link)
        self.check()

    def test_identity(self):
        import contextlib
        pem = b"-----BEGIN CERTIFICATE-----\nfixture\n"
        cert = self.stage / "cert"
        cert.write_bytes(pem)
        cert.chmod(0o644)
        expected = hashlib.sha256(b"/rails/storage/production.sqlite3\0"+hashlib.sha256(pem).hexdigest().encode()).hexdigest()
        out = io.StringIO()
        with patch.object(serve, "RECIPIENT", cert), patch.object(sys, "argv", ["serve.py", "--identity"]), \
                patch.dict(os.environ, {}, clear=True), contextlib.redirect_stdout(out):
            self.assertEqual(serve.main(), 0)
            self.assertEqual(out.getvalue(), expected+"\n")
            cert.chmod(0o666)
            self.assertEqual(serve.main(), 1)
            cert.chmod(0o644)
            os.environ["SSH_ORIGINAL_COMMAND"] = self.command
            self.assertEqual(serve.main(), 1)

    def test_window_closes_before_output(self):
        out = io.BytesIO()
        clock = iter([self.slot, self.slot, self.slot+43200])
        self.assertEqual(serve.serve(self.command,self.stage,self.identity,out,clock.__next__), 1)
        self.assertEqual(out.getvalue(), b"")

    def test_real_streamed_encryption(self):
        pem = subprocess.run(["openssl","req","-new","-nodes","-x509","-newkey","rsa:2048",
                              "-subj","/CN=fixture","-keyout",os.devnull],
                             capture_output=True, check=True).stdout
        cert = self.stage / "cert"
        cert.write_bytes(pem)
        self.payload = subprocess.run(["openssl","cms","-encrypt","-binary","-stream",
                                      "-aes-256-gcm","-outform","DER",cert],
                                      input=b"synthetic database",capture_output=True,check=True).stdout
        self.write()
        self.check(0)


if __name__ == "__main__":
    unittest.main()
