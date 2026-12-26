#!/usr/bin/python3
"""Opt-in foreground save checks. Stop with Ctrl-C. No daemon or source changes."""
from pathlib import Path
import os
import subprocess
import sys
import time
from quality_checks.static import inventory

os.chdir(Path(__file__).resolve().parents[1])


def state():
    result = {}
    for path in inventory():
        try:
            item = path.lstat()
            result[str(path)] = (item.st_mtime_ns, item.st_size)
        except FileNotFoundError:
            continue
    return result


def watch():
    last = state()
    pending = None
    print("Watching project files. Stop with Ctrl-C.", flush=True)
    while True:
        time.sleep(0.5)
        current = state()
        if current != last:
            pending = time.monotonic()
            last = current
        elif pending and time.monotonic() - pending >= 0.8:
            pending = None
            result = subprocess.run([sys.executable, "scripts/quality.py", "quick"])
            print(f"Save check exit={result.returncode}", flush=True)


if __name__ == "__main__":
    try:
        watch()
    except KeyboardInterrupt:
        pass
