#!/usr/bin/env python3
"""Collect the open UTC slot into the Mac's Proton Drive sync folder."""
import fcntl
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import re
import runpy
import stat
import subprocess
import sys
import tempfile
import threading
import time

INTERVAL = 43200
AGE = 336 * 3600
CONFIG = Path.home() / ".config/sway-proton"


def require(value):
    if not value:
        raise ValueError("invalid snapshot or configuration")


def command(root, address, login, slot):
    require(ipaddress.ip_address(address) in ipaddress.ip_network("100.64.0.0/10"))
    require(re.fullmatch("[a-z_][a-z0-9_-]*", login))
    require(type(slot) is int and slot >= 0 and slot % INTERVAL == 0)
    options = ["BatchMode=yes", "StrictHostKeyChecking=yes", "IdentitiesOnly=yes",
               "ClearAllForwardings=yes", "ConnectTimeout=15", "ServerAliveInterval=20",
               "ServerAliveCountMax=3", "GlobalKnownHostsFile=/dev/null", "UpdateHostKeys=no",
               f"UserKnownHostsFile={root / 'known_hosts'}"]
    args = ["/usr/bin/ssh", "-T", "-a", "-x", "-F", "/dev/null", "-i", str(root / "identity")]
    return args + [part for opt in options for part in ("-o", opt)] + [login+"@"+address, f"snapshot {slot}"]


def receive(stream, path, slot, identity, now):
    line = stream.readline(2049)
    require(len(line) <= 2048 and line.endswith(b"\n"))
    record = json.loads(line)
    require(isinstance(record, dict) and list(record) == [
        "slot", "identity", "created_at", "expires_at", "sha256", "receipt_sha256"])
    encode = lambda: json.dumps(record, separators=(",", ":")).encode()
    require(encode()+b"\n" == line)
    checksum = record.pop("receipt_sha256")
    require(hashlib.sha256(encode()).hexdigest() == checksum)
    require(record["identity"] == identity and re.fullmatch("[a-f0-9]{64}", identity))
    require(all(type(record[k]) is int for k in ("slot","created_at","expires_at")))
    require(record["slot"] == slot and slot % INTERVAL == 0)
    require(slot <= record["created_at"] <= now < slot+INTERVAL)
    require(record["expires_at"] == record["created_at"] + AGE)
    digest = hashlib.sha256()
    with path.open("xb") as out:
        os.fchmod(out.fileno(), 0o600)
        chunk = stream.read(65536)
        require(chunk.startswith(bytes.fromhex("3080060b2a864886f70d0109100117")))
        require(bytes.fromhex("060960864801650304012e") in chunk)
        while chunk:
            digest.update(chunk)
            out.write(chunk)
            chunk = stream.read(1024*1024)
        require(digest.hexdigest() == record["sha256"])
    return record


def folder(path):
    require(path.resolve(strict=True) == path and path.is_dir())
    require(path.stat().st_uid == os.getuid() and not path.stat().st_mode & 0o022)
    return path


def publisher():
    path = Path(__file__).absolute().with_name("publish.py")
    folder(path.parent)
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid() and not info.st_mode & 0o022)
    return runpy.run_path(str(path))["publish"]


def sync_root():
    root = (Path.home() / "ProtonDrive").resolve(strict=True)
    require(root.parent == Path.home() / "Library/CloudStorage" and root.name.startswith("ProtonDrive-"))
    folder(root)
    with os.scandir(root):
        if not os.access(root, os.R_OK | os.W_OK | os.X_OK):
            raise PermissionError()
        return root


def destination(root, child):
    require(child in ("Sway-Snapshots", "Sway-Synthetic-Trial"))
    target = root / child
    target.mkdir(mode=0o700, exist_ok=True)
    return folder(target)


def deliver(path, directory, record):
    slot = record["slot"]
    publish = publisher()
    return publish(path, directory / f"{slot}.cms", record["sha256"], slot+INTERVAL)


def collect(args, directory, slot, identity):
    with tempfile.TemporaryDirectory(dir=CONFIG) as work:
        path = Path(work) / f"{slot}.cms"
        with subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL) as proc:
            timer = threading.Timer(600, proc.kill)
            timer.start()
            try:
                if not proc.stdout.peek(1) and proc.wait() == 3:
                    return "waiting"
                record = receive(proc.stdout, path, slot, identity, int(time.time()))
                require(proc.wait() == 0)
            finally:
                timer.cancel()
                if proc.poll() is None:
                    proc.kill()
        return deliver(path, directory, record)


def file_stamp(directory, slot):
    info = (directory / f"{slot}.cms").lstat()
    require(stat.S_ISREG(info.st_mode) and info.st_size > 0)
    return f"{info.st_size}:{info.st_mtime_ns}"


def main():
    require(sys.flags.isolated and sys.flags.dont_write_bytecode and sys.argv[1:] in ([],["--check"]))
    os.umask(0o077)
    require(folder(CONFIG).stat().st_mode & 0o777 == 0o700)
    for name in ("config.json","known_hosts","identity"):
        info = (CONFIG / name).lstat()
        require(stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid() and info.st_nlink == 1)
        require(info.st_size > 0 and stat.S_IMODE(info.st_mode) == 0o600)
    config = json.loads((CONFIG / "config.json").read_bytes())
    require(set(config) == {"address","login","identity","drive"})
    publisher()
    root = sync_root()
    require(root.name == config["drive"] and re.fullmatch("[a-f0-9]{64}",config["identity"]))
    slot = int(time.time()) // INTERVAL * INTERVAL
    args = command(CONFIG, config["address"], config["login"], slot)
    if sys.argv[1:]:
        print("Local configuration present. No remote checks.")
        return
    with (CONFIG / "config.json").open("rb") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        directory = destination(root, "Sway-Snapshots")
        done = CONFIG / f"{slot}.queued"
        if done.exists():
            require(done.is_file() and not done.is_symlink())
            require(done.read_text() == file_stamp(directory, slot))
            print("Already queued for this UTC slot. Remote arrival unverified.")
            return
        status = collect(args, directory, slot, config["identity"])
        require(status in ("waiting","duplicate","published"))
        if status != "waiting":
            with done.open("x") as marker:
                marker.write(file_stamp(directory, slot))
        print(status, "Remote arrival unverified.")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        sys.exit("Collection stopped: " + type(exc).__name__)
