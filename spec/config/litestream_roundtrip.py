"""Run a local, network-disabled Litestream file replica rehearsal."""

import hashlib
import os
import sqlite3
import subprocess
import tempfile
import uuid
from contextlib import closing
from pathlib import Path

IMAGE = "litestream/litestream@sha256:f45ca298a567bef6edd23d43429b5f80721473a9a9719e467f11d7888999403e"


def run(root, folder, *args):
    replica_flags = ",readonly" if folder == "restore" else ""
    result = subprocess.run(
        [
            "docker", "--host=unix:///var/run/docker.sock", "--config", str(root / "client"),
            "run", "--rm", "--pull=never", "--network=none", "--read-only",
            "--cap-drop=ALL", "--security-opt=no-new-privileges",
            "--user", f"{os.getuid()}:{os.getgid()}",
            "--mount", f"type=bind,src={root / folder},dst=/data",
            "--mount", f"type=bind,src={root / 'replica'},dst=/replica{replica_flags}",
            IMAGE, *args,
        ],
        env={"PATH": os.environ["PATH"], "HOME": str(root)},
        capture_output=True,
        timeout=60,
    )
    if result.returncode:
        raise SystemExit(f"STOP — isolated Litestream {folder} failed ({result.returncode})")


def digest(directory):
    return {p.relative_to(directory): hashlib.sha256(p.read_bytes()).digest()
            for p in directory.rglob("*") if p.is_file()}


# @lat: [[litestream-restore#Verify the restore path by hand]]
def main():
    root = Path(tempfile.mkdtemp(prefix="litestream-fixture-", dir="/tmp")).resolve()
    for name in ("client", "writer", "replica", "restore"):
        (root / name).mkdir(mode=0o700)
    marker = uuid.uuid4().hex
    with closing(sqlite3.connect(root / "writer" / "sample.db")) as db:
        db.execute("PRAGMA journal_mode=WAL")
        db.execute("CREATE TABLE sample(id INTEGER PRIMARY KEY, marker TEXT)")
        db.executemany("INSERT INTO sample(marker) VALUES (?)", [("first",), (marker,)])
        db.commit()
        expected = db.execute("SELECT id, marker FROM sample ORDER BY id").fetchall()

    run(root, "writer", "replicate", "-once", "-force-snapshot",
        "/data/sample.db", "file:///replica")
    before = digest(root / "replica")
    run(root, "restore", "restore", "-o", "/data/result.db", "file:///replica")
    if not before or digest(root / "replica") != before:
        raise SystemExit("STOP — empty or modified replica")

    restored = root / "restore" / "result.db"
    with closing(sqlite3.connect(restored.as_uri() + "?mode=ro", uri=True)) as db:
        if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
            raise SystemExit("STOP — integrity failed")
        rows = db.execute("SELECT id, marker FROM sample ORDER BY id").fetchall()
        if len(rows) != 2 or rows != expected or rows[-1][1] != marker:
            raise SystemExit("STOP — row count or marker mismatch")
        try:
            db.execute("INSERT INTO sample DEFAULT VALUES")
        except sqlite3.OperationalError as error:
            if error.sqlite_errorcode != sqlite3.SQLITE_READONLY:
                raise
        else:
            raise SystemExit("STOP — read-only connection allowed writes")
    print("PASS — offline Litestream file replica unchanged, integrity ok, 2 rows and marker matched, SQLite write refused.")


if __name__ == "__main__":
    main()
