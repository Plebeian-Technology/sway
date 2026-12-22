#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $# -eq 1 ]] || { echo "STOP — expected one rehearsal directory."; exit 1; }
printf 'Type litestream to approve the isolated local Docker rehearsal: '
IFS= read -r answer && [[ "$answer" == litestream ]] || { echo "STOP — no approval."; exit 1; }
# @lat: [[litestream-restore#Verify the restore path by hand]]
python3 -I -B - "$1" "$(dirname "$0")/../../config/deploy.yml" <<'PY'
import hashlib
import os
import shutil
import signal
import sqlite3
import stat
import subprocess
import sys
from contextlib import closing
from pathlib import Path

IMAGE = "litestream/litestream@sha256:f45ca298a567bef6edd23d43429b5f80721473a9a9719e467f11d7888999403e"
ROOT = Path(sys.argv[1])
BASE = ROOT / "litestream"
CLIENT = BASE / "client"


def require(ok):
    if not ok:
        raise SystemExit("STOP — fixture, image or replica verification failed. Preserve this run.")


def check_db(path):
    require(stat.S_ISREG(path.lstat().st_mode))
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro&immutable=1", uri=True)) as db:
        require(db.execute("PRAGMA integrity_check").fetchall() == [("ok",)])
        require(db.execute("SELECT value FROM sample").fetchall() == [("backup-rehearsal-committed-v1",)])


def digest():
    files = {}
    for path in (BASE / "replica").rglob("*"):
        require(not path.is_symlink())
        if path.is_file():
            files[path] = hashlib.sha256(path.read_bytes()).digest()
    require(any(p.suffix == ".ltx" and p.stat().st_size for p in files))
    return files


def launch(folder, *args):
    flags = ",readonly" if folder == "restore" else ""
    docker = ["docker", "--host=unix:///var/run/docker.sock", "--config", str(CLIENT)]
    env = {"PATH": os.environ["PATH"], "HOME": str(CLIENT)}
    cid = CLIENT / (folder + ".cid")
    try:
        subprocess.run(docker + [
            "run", "--cidfile", str(cid), "--pull=never", "--network=none", "--read-only",
            "--cap-drop=ALL", "--security-opt=no-new-privileges",
            "--user", f"{os.getuid()}:{os.getgid()}",
            "--mount", f"type=bind,src={BASE / folder},dst=/data",
            "--mount", f"type=bind,src={BASE / 'replica'},dst=/replica{flags}",
            IMAGE, *args
        ], check=True, timeout=60, capture_output=True, env=env)
    except (subprocess.SubprocessError, KeyboardInterrupt):
        if cid.is_file() and not cid.is_symlink():
            value = cid.read_text().strip()
            if len(value) == 64 and all(c in "0123456789abcdef" for c in value):
                subprocess.run(docker + ["stop", "--time=5", value], check=True,
                               timeout=15, capture_output=True, env=env)
        raise SystemExit("STOP — Docker launch failed. Check the fixture container before retrying.")


def main():
    expected = "image: " + IMAGE.replace("@", ":0.5.15@")
    require([s.strip() for s in Path(sys.argv[2]).read_text().splitlines()
             if s.strip().startswith("image: litestream/") and "@sha256:" in s] == [expected])
    require(ROOT.is_absolute() and ROOT.resolve(strict=True) == ROOT and "," not in str(ROOT))
    require(ROOT.is_dir() and ROOT.stat().st_uid == os.getuid() and stat.S_IMODE(ROOT.stat().st_mode) == 0o700)
    source = ROOT / "snapshot.sqlite3"
    info = source.lstat()
    require(info.st_uid == os.getuid() and info.st_nlink == 1 and stat.S_IMODE(info.st_mode) == 0o600)
    check_db(source)
    BASE.mkdir(mode=0o700)
    for name in ("client", "writer", "replica", "restore"):
        (BASE / name).mkdir(mode=0o700)
    shutil.copyfile(source, BASE / "writer/sample.db")
    launch("writer", "replicate", "-once", "-force-snapshot", "/data/sample.db", "file:///replica")
    before = digest()
    launch("restore", "restore", "-o", "/data/result.db", "file:///replica")
    require(digest() == before)
    check_db(BASE / "restore/result.db")
    print("PASS Litestream file replica unchanged, integrity ok, one committed marker restored.")


signal.signal(signal.SIGTERM, signal.default_int_handler)
try:
    main()
except (OSError, sqlite3.Error, subprocess.SubprocessError):
    raise SystemExit("STOP — inspect local fixture and container state. Preserve files and use a fresh run.")
PY
