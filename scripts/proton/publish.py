"""Publish a verified CMS snapshot into a caller-selected local sync folder."""

import ctypes
import errno
import hashlib
import os
import re
import stat
import sys
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path
from typing import Literal

CHUNK_SIZE = 1024 * 1024
DATALESS = 0x40000000  # macOS file placeholder


def _before(deadline):
    if time.time() >= deadline:
        raise TimeoutError("Snapshot publication deadline reached")


def _check_directory(path, fd):
    info = os.fstat(fd)
    if (
        path.resolve(strict=True) != path
        or not os.path.samestat(info, path.lstat())
        or info.st_uid != os.getuid()
        or info.st_mode & 0o022
    ):
        raise ValueError("Unsafe snapshot directory")


@contextmanager
def _directory(path):
    if path.resolve(strict=True) != path:
        raise ValueError("Directory must be a resolved path")
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        _check_directory(path, fd)
        yield fd
    finally:
        os.close(fd)


def _stream(folder, name, deadline, output=None, *, private=False):
    before = os.stat(name, dir_fd=folder, follow_symlinks=False)
    if (
        not stat.S_ISREG(before.st_mode)
        or before.st_nlink != 1
        or before.st_size == 0
        or before.st_uid != os.getuid()
        or before.st_mode & (0o077 if private else 0o022)
        or getattr(before, "st_flags", 0) & DATALESS
    ):
        raise ValueError("Unsafe snapshot file")
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
    digest = hashlib.sha256()
    with os.fdopen(os.open(name, flags, dir_fd=folder), "rb") as reader:
        if not os.path.samestat(before, os.fstat(reader.fileno())):
            raise ValueError("Snapshot replaced before read")
        while chunk := reader.read(CHUNK_SIZE):
            _before(deadline)
            digest.update(chunk)
            if output is not None:
                output.write(chunk)
        after = os.stat(name, dir_fd=folder, follow_symlinks=False)
        if (
            not os.path.samestat(before, after)
            or before.st_mtime_ns != after.st_mtime_ns
            or reader.tell() != before.st_size
        ):
            raise ValueError("Snapshot changed during read")
    return digest.hexdigest()


def _copy(src, name, dst, pending, digest, deadline):
    _before(deadline)
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW
    with os.fdopen(os.open(pending, flags, 0o600, dir_fd=dst), "wb") as output:
        if _stream(src, name, deadline, output, private=True) != digest:
            raise ValueError("Source digest mismatch")
        output.flush()
        os.fsync(output.fileno())
    if _stream(dst, pending, deadline) != digest:
        raise ValueError("Staged digest mismatch")


def _move(src, name, dst, final):
    libc = ctypes.CDLL(None, use_errno=True)
    if sys.platform == "darwin":
        rename = libc.renameatx_np
        flag = 0x00000004  # RENAME_EXCL
    elif sys.platform == "linux" and hasattr(libc, "renameat2"):
        rename = libc.renameat2
        flag = 1  # RENAME_NOREPLACE
    else:
        raise OSError(errno.ENOTSUP, "Exclusive rename unavailable")
    rename.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint)
    rename.restype = ctypes.c_int
    if rename(src, os.fsencode(name), dst, os.fsencode(final), flag):
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error))


def _exists(folder, name):
    try:
        os.stat(name, dir_fd=folder, follow_symlinks=False)
    except FileNotFoundError:
        return False
    return True


# @lat: [[proton-snapshot-export#Twice-daily snapshot staging]]
def publish(
    source: Path, destination: Path, expected_sha256: str, deadline: int
) -> Literal["published", "duplicate"]:
    """Returns the local publication result after checking the final ciphertext."""
    match = re.fullmatch(r"([1-9][0-9]{0,11})\.cms", destination.name)
    if (
        not source.is_absolute()
        or not destination.is_absolute()
        or source.suffix != ".cms"
        or not match
        or int(match[1]) % 43200
        or source.parent == destination.parent
        or not isinstance(expected_sha256, str)
        or not re.fullmatch("[0-9a-f]{64}", expected_sha256)
        or type(deadline) is not int
    ):
        raise ValueError("Invalid snapshot publication arguments")
    _before(deadline)
    final = destination.name
    pending = f".{final}.pending"
    scratch = "/private/tmp" if sys.platform == "darwin" else "/tmp"
    with (
        _directory(source.parent) as src,
        _directory(destination.parent) as dst,
        tempfile.TemporaryDirectory(dir=scratch) as work,
        _directory(Path(work)) as stage,
    ):
        if _exists(dst, pending):
            raise FileExistsError("Pending ciphertext needs review")
        if _exists(dst, final):
            if _stream(src, source.name, deadline, private=True) != expected_sha256:
                raise ValueError("Source digest mismatch")
            result = "duplicate"
        else:
            _copy(src, source.name, stage, pending, expected_sha256, deadline)
            _check_directory(destination.parent, dst)
            _before(deadline)
            try:
                _move(stage, pending, dst, final)
                result = "published"
            except FileExistsError:
                result = "duplicate"
            except OSError as exc:
                if exc.errno != errno.EXDEV:
                    raise
                _check_directory(destination.parent, dst)
                _copy(stage, pending, dst, pending, expected_sha256, deadline)
                _check_directory(destination.parent, dst)
                _before(deadline)
                _move(dst, pending, dst, final)
                result = "published"
        if _stream(dst, final, deadline) != expected_sha256:
            raise FileExistsError("Destination digest mismatch")
        _check_directory(destination.parent, dst)
        _before(deadline)
        return result
