#!/usr/bin/python3
"""Run Flow Quota checks locally. This command never publishes or installs the app."""
import argparse
import fcntl
import json
import os
import platform
from pathlib import Path
import re
import statistics
import subprocess
import sys
import tempfile
import time

from quality_checks import coverage
from quality_checks.static import check, inventory, require

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / ".artifacts/quality"
SWIFT = ["scripts/test-macos.sh", "--force-resolved-versions"]
CRITICAL = ["alertWindowsAgreeAtExactGap", "qualityWorkloadPreservesDirectionalTotals",
            "onlyCurrentDaySurvives", "overBudgetMinuteNormalizes", "fallbackKeepsManualIntent"]


def run(label, command):
    start = time.monotonic()
    log = OUT / (label + ".log")
    print(f"→ {label}", flush=True)
    with log.open("w") as stream:
        rc = subprocess.run(command, stdout=stream, stderr=subprocess.STDOUT).returncode
    output = log.read_text(errors="replace")
    print(f"  {time.monotonic() - start:.1f}s  {log.name}  exit={rc}", flush=True)
    if rc:
        errors = [line for line in output.splitlines() if ": error:" in line or "✘" in line]
        print("\n".join(errors[:8] or output.splitlines()[-15:]), file=sys.stderr)
        raise ValueError(f"{label} failed, see {log}")
    return output


def python_tests():
    log = run("python", [sys.executable, "-m", "unittest", "discover", "-s", "scripts/tests"])
    count = re.search(r"^Ran (\d+) tests?", log, re.M)
    require(count and int(count[1]) > 0 and not re.search(r"skipped=\d+", log), "Empty or skipped Python tests")
    return int(count[1])


def swift_tests(filters):
    args = ["--filter", filters] if filters else ["--enable-code-coverage"]
    # The hosted runner can starve timer and cancellation tests when all suites share one process.
    if os.environ.get("GITHUB_ACTIONS") == "true":
        args.append("--no-parallel")
    log = run("swift", [*SWIFT, *args])
    swift = sum(map(int, re.findall(r"Test run with (\d+) tests? .*?passed", log)))
    xctest = sum(map(int, re.findall(r"Test Suite 'All tests' passed.*\n\s*Executed (\d+)", log)))
    require(swift + xctest > 0, "Empty test selection or unknown Swift test output")
    require(not re.search(r"(?:\bskipped\b|[1-9]\d* tests? disabled)", log, re.I), "Skipped test, inspect swift.log")
    for name in CRITICAL:
        require(re.search(r"Test " + name + r".* passed", log), "Missing required test: " + name)
    if not filters:
        require(xctest > 0, "XCTest did not run")
    return {"swift_testing": swift, "xctest": xctest}


def performance():
    # Keep these samples separate from the parallel test run and its coverage profile.
    os.environ["LLVM_PROFILE_FILE"] = os.devnull
    samples = []
    for index in range(3):
        log = run(f"workload-{index}", ["/usr/bin/time", "-l", *SWIFT, "--skip-build",
                                        "--filter", "qualityWorkloadPreservesDirectionalTotals"])
        times = re.search(r"FQ_TIMING store_ns=(\d+) window_ns=(\d+)", log)
        cpu = re.search(r"([\d.]+) user\s+([\d.]+) sys", log)
        memory = re.search(r"(\d+)\s+maximum resident set size", log)
        require(times and cpu and memory, "Missing workload measurements")
        samples.append({"store_ms": int(times[1]) / 1e6, "window_ms": int(times[2]) / 1e6,
                        "runner_cpu_s": float(cpu[1]) + float(cpu[2]), "runner_rss_mib": int(memory[1]) / 2**20})
    medians = {k: round(statistics.median(s[k] for s in samples), 2) for k in samples[0]}
    return {"median": medians, "samples": samples}


def checks(mode, base, result):
    full = mode in {"full", "release"}
    result["static"] = check(inventory(), release=mode == "release", details=full)
    print("static:", {k: result["static"][k] for k in ("files", "production_swift", "known_forced_operations")})
    if mode == "quick":
        return
    result["dependency_review"] = "Sparkle 2.10.1: GHSA-rw5q-p75w-q253, GHSA-hcv5-4ch5-x92m (docs/quality.md)"
    print("Review:", result["dependency_review"])
    patch = coverage.changes(base)
    if patch is not None:
        result["changed_files"] = sorted(patch)
    result["python"] = python_tests()
    # Restrict only when all edits are isolated in the leaf application target.
    only_app = patch and all(p.startswith(("macos/Sources/FlowQuotaApp/", "macos/Tests/FlowQuotaAppTests/"))
                             for p in patch)
    filters = "FlowQuotaAppTests|" + "|".join(CRITICAL) if mode == "incremental" and only_app else None
    result["tests"] = swift_tests(filters)
    print("tests:", result["tests"], "python:", result["python"])
    if filters:
        result["selection"] = filters
        return
    result["coverage"] = coverage.collect(OUT, patch)
    print("coverage:", result["coverage"])
    coverage.enforce(result["coverage"])
    if full:
        result["workload"] = performance()
        median = result["workload"]["median"]
        print("workload:", median)
        result["workload"]["warnings"] = []
        for key, baseline in {"store_ms": 30, "window_ms": 31}.items():
            if median[key] > 2 * baseline:
                result["workload"]["warnings"].append(key)
                print(f"WARNING: {key} exceeds twice the local reference, repeat on the same host")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["quick", "incremental", "full", "release"])
    parser.add_argument("--base", default="HEAD", help="commit to compare against in a Git checkout")
    args = parser.parse_args()
    os.chdir(ROOT)
    os.environ.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
    OUT.mkdir(parents=True, exist_ok=True)
    start = time.monotonic()
    result = {"mode": args.mode, "passed": False}
    try:
        # /usr/bin/python3 may inherit a Command Line Tools SDK even after selecting Xcode.
        os.environ["SDKROOT"] = subprocess.check_output(
            ["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
        if args.mode != "quick":
            result["environment"] = {
                "machine": platform.machine(), "macos": platform.mac_ver()[0],
                "xcode": subprocess.check_output(["xcodebuild", "-version"], text=True).splitlines(),
                "swift": subprocess.check_output(["xcrun", "swift", "--version"], text=True, stderr=subprocess.STDOUT).strip(),
                "python": platform.python_version(),
            }
        if args.mode == "quick":
            checks(args.mode, args.base, result)
        else:
            # Separate snapshots still share a WindowServer and test preferences.
            lock = Path(tempfile.gettempdir()) / f"flow-quota-ui-tests-{os.getuid()}.lock"
            with os.fdopen(os.open(lock, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600), "r+") as stream:
                fcntl.flock(stream, fcntl.LOCK_EX)
                checks(args.mode, args.base, result)
        result["passed"] = True
    except (OSError, ValueError, KeyError, SyntaxError, subprocess.SubprocessError) as error:
        print("FAIL:", error, file=sys.stderr)
        result["error"] = str(error)
        return 1
    finally:
        result["seconds"] = round(time.monotonic() - start, 2)
        report = OUT / (args.mode + ".json")
        report.write_text(json.dumps(result, indent=2, ensure_ascii=False) + "\n")
        trend = {key: result[key] for key in ("mode", "passed", "seconds")}
        trend["time"] = int(time.time())
        trend["coverage"] = result.get("coverage", {}).get("total")
        trend["workload"] = result.get("workload", {}).get("median")
        with (OUT / "runs.jsonl").open("a") as stream:
            stream.write(json.dumps(trend) + "\n")
        print(f"{args.mode} passed={result['passed']} {result['seconds']}s → {report}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
