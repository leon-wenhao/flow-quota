#!/usr/bin/python3
"""Check the index or pushed commits without checking out over local edits."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def install(enable):
    configured = subprocess.run(["git", "config", "--get", "core.hooksPath"], cwd=ROOT,
                                text=True, capture_output=True)
    if configured.returncode not in (0, 1):
        raise SystemExit("Cannot read Git configuration")
    if configured.stdout.strip() == ".githooks":
        if not enable:
            git("config", "--local", "--unset", "core.hooksPath")
        return
    if configured.returncode == 0:
        raise SystemExit("Existing hooksPath preserved. Integrate the two hooks manually.")
    if not enable:
        return
    hooks = ROOT / git("rev-parse", "--git-path", "hooks")
    if hooks.is_dir() and any(not p.name.endswith(".sample") and os.access(p, os.X_OK)
                              for p in hooks.iterdir()):
        raise SystemExit("Existing executable hooks preserved. Integrate manually.")
    for name in ("pre-commit", "pre-push"):
        if not os.access(ROOT / ".githooks" / name, os.X_OK):
            raise SystemExit(f"Missing executable hook {name}")
    git("config", "--local", "core.hooksPath", ".githooks")


def snapshot(commit=None):
    mode = "full" if commit else "quick"
    start = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="fq-check-") as directory:
        root = Path(directory) / "tree"
        root.mkdir()
        env = os.environ.copy()
        if commit:
            env["GIT_INDEX_FILE"] = str(Path(directory) / "index")
            subprocess.run(["git", "read-tree", commit], cwd=ROOT, env=env, check=True)
        # No generated files in the tree, including files force-added despite .gitignore.
        names = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT, env=env)
        for name in names.decode().split("\0"):
            if {".artifacts", ".build", "__pycache__"} & set(Path(name).parts):
                raise SystemExit(f"Generated file in candidate: {name}")
        subprocess.run(["git", "checkout-index", "--all", "--prefix=" + str(root) + "/"],
                       cwd=ROOT, env=env, check=True)
        for key in git("rev-parse", "--local-env-vars").splitlines():
            env.pop(key, None)
        # Keep artifact downloads out of repeated pushes. Never share writable build outputs.
        cache = ROOT / ".artifacts/swiftpm/cache"
        if commit and cache.exists():
            shutil.copytree(cache, root / ".artifacts/swiftpm/cache", symlinks=True)
        target = commit or "index"
        print(f"Flow Quota {mode}: {target}", flush=True)
        if not (root / "scripts/quality.py").is_file():
            raise SystemExit("Candidate lacks the quality entry point")
        result = subprocess.run([sys.executable, "scripts/quality.py", mode], cwd=root, env=env)
        out = ROOT / ".artifacts/quality" / ("pre-push" if commit else "pre-commit")
        out.mkdir(parents=True, exist_ok=True)
        for name in (mode + ".json", "python.log", "swift.log"):
            source = root / ".artifacts/quality" / name
            if source.is_file():
                shutil.copyfile(source, out / name)
        print(f"{target} exit={result.returncode} {time.monotonic() - start:.1f}s → {out}", flush=True)
        if result.returncode:
            raise SystemExit(result.returncode)


def pre_push(rows):
    checked = set()
    for line in rows:
        _, oid, _, _ = line.split()
        if not oid.strip("0"):  # deletion
            continue
        commit = git("rev-parse", "--verify", "--end-of-options", oid + "^{commit}")
        if commit not in checked:
            snapshot(commit)
            checked.add(commit)


if __name__ == "__main__":
    action = sys.argv[1] if len(sys.argv) == 2 else None
    if action in ("install", "uninstall"):
        install(action == "install")
    elif action == "pre-commit":
        snapshot()
    elif action == "pre-push":
        pre_push(sys.stdin)
    else:
        sys.exit("Usage: quality_hooks.py install|uninstall|pre-commit|pre-push")
