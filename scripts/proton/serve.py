"""Forced SSH command for a single encrypted snapshot slot."""

from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import sys
import time

STAGE = Path("/var/lib/sway/proton-stage")
RECIPIENT = Path("/etc/sway/proton/recipient.pem")
INTERVAL = 43200
HEADER = bytes.fromhex("3080060b2a864886f70d0109100117a0803080")
AES_GCM = bytes.fromhex("060960864801650304012e")


def require(ok):
    if not ok:
        raise ValueError("snapshot refused")


def identity_for(recipient_bytes):
    digest = hashlib.sha256(recipient_bytes).hexdigest().encode("ascii")
    return hashlib.sha256(b"/rails/storage/production.sqlite3\0" + digest).hexdigest()


@contextmanager
def directory(path):
    require(path.anchor == "/" and ".." not in path.parts)
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fd = os.open("/", flags)
    try:
        for part in path.parts[1:]:
            previous, fd = fd, os.open(part, flags, dir_fd=fd)
            os.close(previous)
        yield fd
    finally:
        os.close(fd)


@contextmanager
def regular(folder, name, public=False):
    fd = os.open(name, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=folder)
    with os.fdopen(fd, "rb") as stream:
        meta = os.fstat(fd)
        require(stat.S_ISREG(meta.st_mode) and meta.st_nlink == 1 and meta.st_size > 0)
        if public:
            require(meta.st_uid in (0, os.geteuid()) and not meta.st_mode & 0o022)
        else:
            require(meta.st_uid == os.geteuid() and stat.S_IMODE(meta.st_mode) == 0o600)
        yield stream


def recipient_identity():
    with directory(RECIPIENT.parent) as folder, regular(folder, RECIPIENT.name, True) as reader:
        pem = reader.read(65537)
        require(len(pem) <= 65536 and pem.startswith(b"-----BEGIN CERTIFICATE-----"))
        return identity_for(pem)


def validate(raw, slot, identity, now):
    require(len(raw) <= 4096)
    data = json.loads(raw)
    fields = ["slot", "identity", "created_at", "expires_at", "sha256", "receipt_sha256"]
    require(isinstance(data, dict) and list(data) == fields)
    require(all(type(data[k]) is int for k in ("slot", "created_at", "expires_at")))
    require(data["slot"] == slot and slot <= data["created_at"] <= now < slot + INTERVAL)
    require(data["expires_at"] == data["created_at"] + 336 * 3600)
    require(data["identity"] == identity and re.fullmatch("[a-f0-9]{64}", identity))
    require(re.fullmatch("[a-f0-9]{64}", data["sha256"]))
    require(raw == json.dumps(data, separators=(",", ":")).encode())
    checksum = data.pop("receipt_sha256")
    require(checksum == hashlib.sha256(json.dumps(data, separators=(",", ":")).encode()).hexdigest())
    return data


def transfer(folder, slot, identity, output, clock):
    name = f"{slot}.cms"
    try:
        with regular(folder, f"{slot}.json") as reader:
            raw = reader.read(4098)
    except FileNotFoundError:
        try:
            os.stat(name, dir_fd=folder, follow_symlinks=False)
        except FileNotFoundError:
            return 3
        return 1
    if raw.endswith(b"\n"):
        raw = raw[:-1]
    data = validate(raw, slot, identity, clock())
    with regular(folder, name) as stream:
        fcntl.flock(folder, fcntl.LOCK_UN)
        meta = os.fstat(stream.fileno())
        start = stream.read(65536)
        require(start.startswith(HEADER) and AES_GCM in start)
        digest = hashlib.sha256(start)
        while block := stream.read(1024 * 1024):
            digest.update(block)
        require(digest.hexdigest() == data["sha256"])
        require(data["created_at"] <= clock() < slot + INTERVAL)
        stream.seek(0)
        output.write(raw + b"\n")
        sent = hashlib.sha256()
        while block := stream.read(1024 * 1024):
            output.write(block)
            sent.update(block)
        output.flush()
        require(sent.digest() == digest.digest())
        require(os.fstat(stream.fileno()).st_ctime_ns == meta.st_ctime_ns)
        require(data["created_at"] <= clock() < slot + INTERVAL)
    return 0


def serve(command, stage, identity, output, clock=time.time):
    try:
        match = re.fullmatch(r"snapshot ([1-9][0-9]{0,11})", command)
        require(match)
        slot = int(match.group(1))
        require(slot % INTERVAL == 0 and slot <= clock() < slot + INTERVAL)
        with directory(stage) as folder:
            meta = os.fstat(folder)
            require(meta.st_uid == os.geteuid() and stat.S_IMODE(meta.st_mode) == 0o700)
            fcntl.flock(folder, fcntl.LOCK_SH | fcntl.LOCK_NB)
            return transfer(folder, slot, identity, output, clock)
    except Exception:
        return 1


def main():
    try:
        if sys.argv[1:] == ["--identity"] and "SSH_ORIGINAL_COMMAND" not in os.environ:
            print(recipient_identity())
            return 0
        require(len(sys.argv) == 1)
        return serve(os.environ["SSH_ORIGINAL_COMMAND"], STAGE, recipient_identity(), sys.stdout.buffer)
    except Exception:
        return 1


if __name__ == "__main__":
    result = main()
    if result:
        print("Snapshot pending" if result == 3 else "Snapshot refused", file=sys.stderr)
    sys.exit(result)
