"""Use LLVM's DA records for both module and patch line counts."""
from collections import defaultdict
from pathlib import Path
import re
import subprocess

from .static import DEPENDENCIES, require

# Measured on 91b1b2f. Allow two percentage points for rendering/toolchain variation.
BASELINE = dict(FlowQuotaCore=95.47, FlowQuotaStore=96.78, FlowQuotaPlatform=72.02,
                FlowQuotaAgent=71.17, FlowQuotaApp=77.27)


def changes(base):
    if not Path(".git").exists():
        return None
    oid = subprocess.check_output(["git", "rev-parse", "--verify", "--end-of-options",
                                   base + "^{commit}"], text=True).strip()
    patch = subprocess.check_output(["git", "-c", "core.quotePath=false", "diff", "--no-ext-diff",
                                     "--no-renames", "-U0", oid, "--"], text=True)
    names = subprocess.check_output(["git", "diff", "--name-only", "--no-renames", "-z", oid, "--"])
    added = defaultdict(set, {n: set() for n in names.decode().split("\0") if n})
    path = None
    for line in patch.splitlines():
        if line.startswith("diff --git "):
            path = None
        elif line.startswith("+++ b/"):
            path = line[6:].rstrip("\t")
            added[path]
        elif line.startswith("--- a/"):
            added[line[6:].rstrip("\t")]
        elif line.startswith("@@ ") and path:
            hunk = re.search(r"\+(\d+)(?:,(\d+))? @@", line)
            if hunk:
                start, size = int(hunk[1]), int(hunk[2] or 1)
                added[path].update(range(start, start + size))
    others = subprocess.check_output(["git", "ls-files", "-z", "--others", "--exclude-standard"])
    for name in others.decode().split("\0"):
        if name:
            added[name] = None  # all instrumented lines of a new source file
    return added


def parse_lcov(lines, patch):
    modules = defaultdict(dict)
    changed = {}
    path = None
    for line in lines:
        if line.startswith("SF:"):
            filename = Path(line[3:].strip()).resolve()
            path = str(filename.relative_to(Path.cwd())) if filename.is_relative_to(Path.cwd() / "macos/Sources") else None
        elif path and line.startswith("DA:"):
            number, count = map(int, line[3:].split(",")[:2])
            key = (path, number)
            module = modules[path.split("/")[2]]
            module[key] = module.get(key, False) or count > 0
            if patch and path in patch and (patch[path] is None or number in patch[path]):
                changed[key] = module[key]
    return modules, changed


def stats(lines):
    covered = sum(lines.values())
    return {"hit": covered, "lines": len(lines), "percent": round(100 * covered / len(lines), 2) if lines else None}


def collect(output, patch):
    debug = Path(".artifacts/tests/debug")
    binaries = sorted(debug.glob("*.xctest/Contents/MacOS/FlowQuota*Tests"))
    # Older SwiftPM combines tests into one bundle.
    require(binaries, "No test binaries for llvm-cov")
    cmd = ["xcrun", "llvm-cov", "export", "-format=lcov",
           "-instr-profile=" + str(debug / "codecov/default.profdata"), str(binaries[0])]
    cmd.extend("-object=" + str(binary) for binary in binaries[1:])
    trace = output / "coverage.info"
    with trace.open("w") as stream:
        subprocess.run(cmd, check=True, stdout=stream)
    with trace.open() as stream:
        modules, changed = parse_lcov(stream, patch)
    require(set(modules) == set(DEPENDENCIES), "Missing module coverage")
    result = {name: stats(lines) for name, lines in modules.items()}
    result["total"] = stats({key: hit for lines in modules.values() for key, hit in lines.items()})
    result["patch"] = stats(changed) if patch is not None else None
    result["uncovered_patch"] = sorted(f"{p}:{n}" for (p, n), hit in changed.items() if not hit)
    return result


def enforce(report):
    for name, baseline in BASELINE.items():
        value = report[name]["percent"]
        require(value is not None and value >= baseline - 2,
                f"{name} coverage {value}% below {baseline - 2:.2f}%")
    patch = report["patch"]
    if patch and patch["lines"] and not patch["hit"]:
        raise ValueError("No changed executable line was exercised")
