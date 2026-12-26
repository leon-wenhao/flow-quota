"""Offline checks for a checkout or an exported source tree. No source rewrites."""
import ast
from collections import Counter, defaultdict
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess

SOURCE = Path("macos/Sources")
DEPENDENCIES = {
    "FlowQuotaCore": set(),
    "FlowQuotaPlatform": {"FlowQuotaCore"},
    "FlowQuotaStore": {"FlowQuotaCore", "CSQLite"},
    "FlowQuotaAgent": {"FlowQuotaCore", "FlowQuotaStore", "FlowQuotaPlatform"},
    "FlowQuotaApp": {"FlowQuotaCore", "FlowQuotaPlatform", "Sparkle"},
}
PIN = ("sparkle", "https://github.com/sparkle-project/Sparkle", "2.10.1",
       "ab7d71291238df6e0492143b120c9b696a35f603")
SECRET = re.compile(rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----|"
                    rb"\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{60,}|AKIA[A-Z0-9]{16})\b|"
                    rb"https?://[^/\s:@]+:[^/\s@]+@")
BLOCKED = {".dmg", ".p12", ".pfx", ".key", ".sqlite", ".sqlite-wal", ".sqlite-shm", ".log"}


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def inventory():
    if Path(".git").exists():
        names = subprocess.check_output(
            ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"]).decode().split("\0")
        return sorted({Path(p) for p in names if p and (Path(p).is_file() or Path(p).is_symlink())})
    # Release archives and hook snapshots have no Git directory.
    result = []
    for directory, folders, files in os.walk("."):
        for name in list(folders):
            if name in {".artifacts", "__pycache__", ".git"}:
                folders.remove(name)
            elif (Path(directory) / name).is_symlink():
                raise ValueError(f"Unexpected symlink: {directory}/{name}")
        result.extend(Path(directory) / name for name in files)
    return sorted(result)


def safe_file(path):
    require(not path.is_symlink(), f"Review symlink before shipping: {path}")
    require(not set(path.parts) & {".artifacts", ".build", ".git"}, f"Generated/private path: {path}")
    require(path.suffix.lower() not in BLOCKED and not path.name.startswith(".env"),
            f"Private artifact: {path}")
    data = path.read_bytes()
    require(not SECRET.search(data), f"Potential credential in {path} (value withheld)")
    if path.suffix == ".py":
        ast.parse(data, filename=str(path))
    elif path.suffix == ".sh" or path.parent == Path(".githooks"):
        subprocess.run(["/bin/bash", "-n", str(path)], check=True)
    elif path.suffix in {".json", ".resolved"}:
        json.loads(data)
    elif path.suffix == ".plist":
        plistlib.loads(data)


def metadata(release):
    version_file = Path("macos/Configuration/version.env").read_text()
    env = dict(re.findall(r"^(FLOW_QUOTA_\w+)=(.+)$", version_file, re.M))
    version, build = env["FLOW_QUOTA_VERSION"], env["FLOW_QUOTA_BUILD"]
    info = plistlib.loads(Path("macos/Configuration/Info.plist").read_bytes())
    manifest = json.loads(Path("update-manifest.json").read_text())
    require(re.fullmatch(r"\d+\.\d+\.\d+", version) and re.fullmatch(r"[1-9]\d*", build)
            and (info["CFBundleShortVersionString"], info["CFBundleVersion"]) == (version, build)
            and (manifest["version"], manifest["build"]) == (version, int(build)), "Version/build drift")
    require(info["SURequireSignedFeed"] is True and info["SUVerifyUpdateBeforeExtraction"] is True,
            "Signed update verification must stay enabled")
    if release:
        require(Path(f"docs/releases/{version}.md").is_file(), "Missing release notes")
    pins = json.loads(Path("macos/Package.resolved").read_text())["pins"]
    actual = [(p["identity"], p["location"], p["state"]["version"], p["state"]["revision"]) for p in pins]
    require(actual == [PIN], "Dependency change requires review of revision, license and Sparkle audit")
    package = Path("macos/Package.swift").read_text()
    require(f'.package(url: "{PIN[1]}", exact: "{PIN[2]}")' in package, "Package/lock drift")
    canonical = Path("shared/test-vectors/quota-v1.json")
    fixture = Path("macos/Tests/FlowQuotaCoreTests/Fixtures/quota-v1.json")
    require(canonical.read_bytes() == fixture.read_bytes(), "Quota fixture drift")


def architecture(path, source):
    module = path.parts[2]
    imports = set(re.findall(r"^\s*(?:@\w+\s+|public\s+|internal\s+)*import\s+(\w+)", source, re.M))
    forbidden = (imports & (set(DEPENDENCIES) | {"CSQLite", "SQLite3", "Sparkle"})) - DEPENDENCIES[module]
    if module in {"FlowQuotaCore", "FlowQuotaStore", "FlowQuotaAgent"}:
        forbidden |= imports & {"AppKit", "SwiftUI", "Charts"}
    require(not forbidden, f"{path}: forbidden dependencies {sorted(forbidden)}")


def lint(paths):
    config = {"indentation": {"spaces": 4}, "rules": {"NeverForceUnwrap": True, "NeverUseForceTry": True}}
    run = subprocess.run(["xcrun", "swift-format", "lint", "-p", "--configuration", json.dumps(config),
                          *map(str, paths)], capture_output=True, text=True)
    if run.returncode:
        raise ValueError("swift-format failed: " + run.stderr[:500])
    known = Counter(json.loads(Path("scripts/quality_checks/lint-baseline.json").read_text()))
    hits = Counter()
    for line in (run.stderr + run.stdout).splitlines():
        match = re.match(r"(.+):(\d+):\d+: warning: \[(NeverForceUnwrap|NeverUseForceTry)\]", line)
        if not match:
            require(": error:" not in line, line)
            continue
        name, number, rule = match.groups()
        path = Path(name)
        statement = path.read_text().splitlines()[int(number) - 1].strip()
        key = f"{path}:{rule}:{hashlib.sha256(statement.encode()).hexdigest()[:16]}"
        hits[key] += 1
        require(hits[key] <= known[key], f"{path}:{number}: new {rule}")
    return sum(hits.values())


def review_hints(sources):
    # Heuristics only. Repeated snippets and branch counts are prompts for human review.
    windows, branches, symbols, uses = defaultdict(set), {}, {}, Counter()
    for path in sources:
        lines = path.read_text().splitlines()
        code = [s.strip() for s in lines if s.strip() and not s.strip().startswith("//")]
        for n in range(len(code) - 9):
            block = tuple(code[n:n + 10])
            if sum(map(len, block)) >= 240:
                windows[block].add(str(path))
        key = None
        for number, line in enumerate(lines, 1):
            if re.search(r"\b(func \w+|init)\(", line):
                key = f"{path}:{number}"
                branches[key] = 0
            if key and line.strip() == "}" and len(line) - len(line.lstrip()) <= 4:
                key = None
            if key and not line.lstrip().startswith("//"):
                branches[key] += len(re.findall(r"\b(?:if|guard|case|while|for|catch)\b|&&|\|\|", line))
            match = re.search(r"\bprivate (?:static )?func (\w+)", line)
            if match:
                symbols[match[1]] = f"{path}:{number}"
            uses.update(re.findall(r"\w+", line))
    pairs = Counter(tuple(sorted(group)) for group in windows.values() if len(group) > 1)
    return {"branch_candidates": Counter(branches).most_common(10),
            "duplicate_groups": pairs.most_common(10),
            "private_single_mentions": [loc for name, loc in symbols.items() if uses[name] == 1]}


def check(files, release=False, details=False):
    for path in files:
        safe_file(path)
    metadata(release)
    production = [p for p in files if SOURCE in p.parents and p.suffix == ".swift"]
    require({p.parts[2] for p in production} == set(DEPENDENCIES), "Missing or unexpected Swift module")
    large = {}
    for path in production:
        source = path.read_text()
        architecture(path, source)
        count = len(source.splitlines())
        if count > 300:
            large[str(path)] = count
    for folder in ("Sources", "Tests"):
        paths = [str(p) for p in files if p.parts[:2] == ("macos", folder) and p.suffix == ".swift"]
        require(paths, f"Missing {folder}")
        subprocess.run(["xcrun", "swiftc", "-frontend", "-parse", *paths], check=True)
    result = {"files": len(files), "production_swift": len(production), "over_300": large,
              "known_forced_operations": lint(production)}
    if details:
        result.update(review_hints(production))
    return result
