"""Offline shell integration: a concurrent edit cannot change the second build."""
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest

RELEASE = Path(__file__).resolve().parents[1] / "release-macos.sh"


@unittest.skipUnless(sys.platform == "darwin", "macOS release toolchain")
class ImmutableReleaseSourceTests(unittest.TestCase):
    def test_both_architectures_build_the_recorded_commit(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "repo"
            root.mkdir()
            (root / "scripts").mkdir()
            config = root / "macos/Configuration"
            config.mkdir(parents=True)
            (root / "docs/releases").mkdir(parents=True)
            shutil.copyfile(RELEASE, root / "scripts/release-macos.sh")
            (config / "version.env").write_text("FLOW_QUOTA_VERSION=1.2.3\nFLOW_QUOTA_BUILD=18\n")
            (config / "Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "1.2.3", "CFBundleVersion": "18"}))
            (root / "update-manifest.json").write_text(json.dumps({"version": "1.2.3", "build": 18}))
            (root / "source.txt").write_text("reviewed source\n")
            (root / ".gitignore").write_text(".artifacts/\n")
            (root / "docs/releases/1.2.3.md").write_text("# 1.2.3\n")
            (root / "scripts/quality.py").write_text(
                "import os, pathlib, sys\n"
                "assert sys.argv[1:] == ['release']\n"
                "assert pathlib.Path(__file__).resolve().parents[1] != pathlib.Path(os.environ['FQ_RELEASE_FIXTURE_ORIGINAL'])\n"
                "sys.exit(int(os.environ.get('FIXTURE_REJECT', '0')))\n")
            tools = root / "scripts/sparkle-tools.sh"
            tools.write_text("#!/bin/bash\nexit 0\n")
            tools.chmod(0o755)
            builder = root / "scripts/build-macos.sh"
            builder.write_text('''#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
arm=false
while (($#)); do
  case "$1" in
    --arm64) arm=true; shift ;;
    --dmg-output) output="$2"; shift 2 ;;
    *) shift ;;
  esac
done
cat "$root/source.txt" > "$output"
if $arm; then
  printf 'concurrent edit\\n' > "$FQ_RELEASE_FIXTURE_ORIGINAL/source.txt"
fi
''')
            builder.chmod(0o755)
            (root / "scripts/release_bundle.py").write_text('''import json, pathlib, sys
args = sys.argv[2:]
options = dict(zip(args[::2], args[1::2]))
pathlib.Path(options["--output"], "capture.json").write_text(json.dumps(options))
''')
            def git(*args):
                return subprocess.check_output(["git", "-C", str(root), *args], text=True).strip()
            git("init", "-q")
            git("config", "user.name", "Offline Fixture")
            git("config", "user.email", "fixture@example.invalid")
            git("add", ".")
            git("commit", "-qm", "Reviewed fixture")
            commit = git("rev-parse", "HEAD")
            output = Path(folder) / "bundle"
            rejected = subprocess.run(["bash", str(root / "scripts/release-macos.sh"), "--output-dir", str(output)],
                cwd=root / "scripts",
                env={**os.environ, "FQ_RELEASE_FIXTURE_ORIGINAL": str(root), "FIXTURE_REJECT": "7"},
                capture_output=True, text=True, timeout=30)
            self.assertEqual(rejected.returncode, 7, rejected.stderr)
            self.assertFalse(output.exists())
            result = subprocess.run(["bash", str(root / "scripts/release-macos.sh"), "--output-dir", str(output)],
                env={**os.environ, "FQ_RELEASE_FIXTURE_ORIGINAL": str(root)}, capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stderr)
            for architecture in ("arm64", "x86_64"):
                self.assertEqual((output / ("FlowQuota-1.2.3-" + architecture + ".dmg")).read_text(), "reviewed source\n")
            captured = json.loads((output / "capture.json").read_text())
            self.assertEqual(captured["--source-commit"], commit)
            self.assertNotEqual(Path(captured["--source-manifest"]).parent, root)
            self.assertEqual((root / "source.txt").read_text(), "concurrent edit\n")
            self.assertFalse(Path(captured["--source-manifest"]).exists())
