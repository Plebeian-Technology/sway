"""Manage the current Mac user's scheduled collection of encrypted snapshots."""
import argparse
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import sys

LABEL = "tech.plebeian.sway.proton"


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def invoke(*args):
    result = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True,
                            text=True, timeout=45)
    return result.returncode, result.stdout


def secure(path, directory=False):
    info = path.lstat()
    kind = stat.S_ISDIR if directory else stat.S_ISREG
    require(path.is_absolute() and path.resolve() == path and kind(info.st_mode)
            and info.st_uid == os.getuid() and not info.st_mode & 0o022,
            "Unsafe path, owner or mode.")


class Agent:
    def __init__(self, home, script):
        self.path = home / "Library" / "LaunchAgents" / (LABEL + ".plist")
        self.domain = f"gui/{os.getuid()}"
        self.target = self.domain + "/" + LABEL
        self.command = [str(Path(sys.executable).resolve(strict=True)), "-I", "-B", str(script)]
        self.data = plistlib.dumps(dict(Label=LABEL, ProgramArguments=self.command,
                                        RunAtLoad=True, StartInterval=600, Umask=0o077))

    def ctl(self, op, *args):
        code, data = invoke("/bin/launchctl", op, *args)
        if op == "print" and code == 113:
            return ""
        require(code == 0, f"launchctl {op} failed. Review status.")
        return data

    def present(self):
        if not os.path.lexists(self.path):
            return False
        secure(self.path)
        require(self.path.read_bytes() == self.data, "Different agent configuration. Preserve it.")
        return True

    def status(self):
        present = self.present()
        overrides = self.ctl("print-disabled", self.domain)
        disabled = re.search(r'"' + re.escape(LABEL) + r'"\s*=>\s*(?:disabled|true)\b', overrides)
        info = self.ctl("print", self.target)
        if info:
            require(present and f"path = {self.path}" in map(str.strip, info.splitlines()),
                    "Another service owns the label.")
            code = re.search(r"last exit code = (-?\d+)", info)
            return ("loaded disabled" if disabled else "loaded") + ", last exit " + (
                code[1] if code else "unknown")
        if not present:
            return "absent"
        return "disabled" if disabled else "unloaded"

    def install(self):
        script = Path(self.command[-1])
        secure(script.parent, directory=True)
        secure(script)
        secure(self.path.parents[2], directory=True)
        secure(self.path.parents[1], directory=True)
        require(invoke(*self.command, "--check")[0] == 0, "Collector preflight failed.")
        self.path.parent.mkdir(mode=0o700, exist_ok=True)
        secure(self.path.parent, directory=True)
        state = self.status()
        require(not state.startswith("loaded"), "Already loaded. Check status.")
        self.ctl("disable", self.target)
        if state == "absent":
            with self.path.open("xb") as out:
                os.fchmod(out.fileno(), 0o600)
                out.write(self.data)
        require(self.present(), "Missing agent file.")
        bootstrapped = False
        try:
            self.ctl("enable", self.target)
            self.ctl("bootstrap", self.domain, str(self.path))
            bootstrapped = True
            require(self.status().startswith("loaded,"), "Load unconfirmed.")
        except (ValueError, OSError, subprocess.SubprocessError):
            self.ctl("disable", self.target)
            if bootstrapped:
                self.ctl("bootout", self.target)
            raise
        return "Loaded. Check status after the first run."

    def stop(self):
        state = self.status()
        require(state != "absent", "Agent absent.")
        self.ctl("disable", self.target)
        if state.startswith("loaded"):
            self.ctl("bootout", self.target)
        require(self.status() == "disabled", "Stop unconfirmed. Check status.")
        return "Stopped and disabled. Files retained."


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("status", "install", "stop"))
    action = parser.parse_args().action
    try:
        require(sys.platform == "darwin" and os.getuid() != 0, "Run as the Mac user.")
        job = Agent(Path.home(), Path(__file__).absolute().with_name("collect.py"))
        print(getattr(job, action)())
    except ValueError as error:
        sys.exit(f"STOP {error}")
    except (OSError, subprocess.SubprocessError, RuntimeError):
        sys.exit("STOP Agent operation incomplete. Check status and preserve files.")
