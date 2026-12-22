"""Local encrypted-file publication against isolated directories."""

import errno
import hashlib
import importlib.util
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("publisher", Path(__file__).with_name("publish.py"))
publisher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publisher)


class PublishTest(unittest.TestCase):
    def setUp(self):
        workspace = self.enterContext(tempfile.TemporaryDirectory())
        self.root = Path(workspace).resolve()
        folder = self.root / "provider"
        folder.mkdir(mode=0o755)
        self.source = self.root / "staged.cms"
        self.payload = os.urandom(8193)
        self.source.write_bytes(self.payload)
        self.source.chmod(0o600)
        self.digest = hashlib.sha256(self.payload).hexdigest()
        slot = 1893456000
        self.enterContext(patch.object(publisher.time, "time", return_value=slot + 60))
        self.destination = folder / f"{slot}.cms"
        self.deadline = slot + 43200
        self.pending = folder / f".{slot}.cms.pending"
        self.enterContext(patch.object(publisher, "CHUNK_SIZE", 4096))

    def publish(self):
        return publisher.publish(self.source, self.destination, self.digest, self.deadline)

    def test_publish_and_retry(self):
        self.assertEqual(self.publish(), "published")
        self.assertEqual(self.destination.read_bytes(), self.payload)
        self.assertEqual(self.source.read_bytes(), self.payload)
        self.assertNotEqual(self.destination.stat().st_ino, self.source.stat().st_ino)
        inode = self.destination.stat().st_ino
        self.assertEqual(self.publish(), "duplicate")
        self.assertEqual(inode, self.destination.stat().st_ino)
        self.assertEqual(list(self.destination.parent.iterdir()), [self.destination])

    def test_cross_device(self):
        move = publisher._move

        def cross(source_dir, name, dest_dir, final):
            if source_dir != dest_dir:
                raise OSError(errno.EXDEV, "simulated provider volume")
            self.assertFalse(self.destination.exists())
            self.assertEqual(self.pending.read_bytes(), self.payload)
            move(source_dir, name, dest_dir, final)

        with patch.object(publisher, "_move", cross):
            self.test_publish_and_retry()

    def test_cross_device_failed_rename_preserves_pending(self):
        def fail(src, name, dst, final):
            if src != dst:
                raise OSError(errno.EXDEV, "simulated provider volume")
            raise OSError(errno.ENOTSUP, "unsupported")

        with patch.object(publisher, "_move", fail), self.assertRaises(OSError):
            self.publish()
        self.assertFalse(self.destination.exists())
        self.assertEqual(self.pending.read_bytes(), self.payload)
        with self.assertRaises(FileExistsError):
            self.publish()

    def test_corrupt_write_after_rename(self):
        move = publisher._move

        def corrupt(*args):
            move(*args)
            self.destination.write_bytes(b"changed")

        with patch.object(publisher, "_move", corrupt), self.assertRaises(FileExistsError):
            self.publish()
        self.assertEqual(self.destination.read_bytes(), b"changed")

    def test_unsafe_source_mode(self):
        self.source.chmod(0o644)
        with self.assertRaises(ValueError):
            self.publish()

    def test_mismatched_source_before_provider_write(self):
        self.source.write_bytes(self.payload[:-1])
        with self.assertRaises(ValueError):
            self.publish()
        self.assertEqual(list(self.destination.parent.iterdir()), [])

    def test_existing_file_does_not_excuse_tampered_source(self):
        self.destination.write_bytes(self.payload)
        self.source.write_bytes(b"changed")
        with self.assertRaises(ValueError):
            self.publish()

    def test_competing_writer_wins(self):
        move = publisher._move

        def race(*args):
            self.destination.write_bytes(b"other")
            move(*args)

        with patch.object(publisher, "_move", race), self.assertRaises(FileExistsError):
            self.publish()
        self.assertEqual(self.destination.read_bytes(), b"other")

    def test_pending_blocks_retry(self):
        self.pending.write_bytes(b"partial")
        with self.assertRaises(FileExistsError):
            self.publish()
        self.assertFalse(self.destination.exists())
        self.assertEqual(self.pending.read_bytes(), b"partial")

    def test_symlink_rejected(self):
        self.destination.symlink_to(self.source)
        with self.assertRaises((OSError, ValueError)):
            self.publish()
        self.assertTrue(self.destination.is_symlink())

    def test_symlink_parent_rejected(self):
        alias = self.root / "alias"
        alias.symlink_to(self.destination.parent)
        self.destination = alias / self.destination.name
        with self.assertRaises(ValueError):
            self.publish()
        self.assertFalse(self.destination.exists())

    def test_writable_parent_rejected(self):
        self.destination.parent.chmod(0o777)
        with self.assertRaises(ValueError):
            self.publish()

    def test_linked_source_rejected(self):
        os.link(self.source, self.root / "linked")
        with self.assertRaises(ValueError):
            self.publish()

    def test_invalid_filename(self):
        for name in ("snapshot.cms", "43201.cms", "043200.cms", "43200.json"):
            with self.subTest(name=name), self.assertRaises(ValueError):
                publisher.publish(self.source, self.destination.with_name(name), self.digest, self.deadline)

    def test_expired(self):
        with patch.object(publisher.time, "time", return_value=self.deadline), self.assertRaises(
            TimeoutError
        ):
            self.publish()
        self.assertFalse(self.destination.exists())

    def test_expires_before_rename(self):
        clock = self.enterContext(patch.object(publisher.time, "time", return_value=self.deadline - 1))

        def expire(fd):
            clock.return_value = self.deadline

        with patch.object(os, "fsync", expire), self.assertRaises(TimeoutError):
            self.publish()
        self.assertFalse(self.destination.exists())

    def test_unsupported_exclusive_move(self):
        with patch.object(publisher, "_move", side_effect=OSError(errno.ENOTSUP, "unsupported")):
            with self.assertRaises(OSError):
                self.publish()
        self.assertFalse(self.destination.exists())


if __name__ == "__main__":
    unittest.main()
