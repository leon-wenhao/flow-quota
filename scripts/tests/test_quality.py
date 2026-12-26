"""Offline gate regressions. All commits and pushes stay inside TemporaryDirectory."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
from quality_checks import coverage, static


class QualityChecks(unittest.TestCase):
    def test_ui_cannot_import_store(self):
        path = Path("macos/Sources/FlowQuotaApp/View.swift")
        static.architecture(path, "import FlowQuotaCore")
        with self.assertRaisesRegex(ValueError, "FlowQuotaStore"):
            static.architecture(path, "internal import FlowQuotaStore")

    def test_secret_diagnosis_does_not_log_value(self):
        with tempfile.TemporaryDirectory() as folder:
            target = Path(folder) / "fixture"
            token = "ghp_" + "Z" * 36
            target.write_text(token)
            with self.assertRaises(ValueError) as error:
                static.safe_file(target)
            self.assertNotIn(token, str(error.exception))

    def test_patch_excludes_uninstrumented_lines_and_test_files(self):
        path = "macos/Sources/FlowQuotaCore/X.swift"
        modules, changed = coverage.parse_lcov(
            ["SF:" + path, "DA:2,0", "DA:3,2", "SF:macos/Tests/X.swift", "DA:2,1"], {path: {2, 4}})
        self.assertEqual(coverage.stats(modules["FlowQuotaCore"])["percent"], 50)
        self.assertEqual(coverage.stats(changed), {"hit": 0, "lines": 1, "percent": 0})
        report = {name: {"percent": level} for name, level in coverage.BASELINE.items()}
        report["patch"] = coverage.stats(changed)
        with self.assertRaisesRegex(ValueError, "No changed"):
            coverage.enforce(report)
        report["patch"] = None
        coverage.enforce(report)
        report["FlowQuotaStore"]["percent"] -= 3
        with self.assertRaisesRegex(ValueError, "FlowQuotaStore coverage"):
            coverage.enforce(report)

    def test_new_force_unwrap_fails_lint(self):
        with tempfile.TemporaryDirectory() as folder:
            fixture = Path(folder) / "Example.swift"
            fixture.write_text("func sample(_ x: Int?) -> Int { x! }\n")
            with self.assertRaisesRegex(ValueError, "new NeverForceUnwrap"):
                static.lint([fixture])

    def test_actual_git_hooks_use_index_and_pushed_commit(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "repo"
            root.mkdir()
            remote = Path(folder) / "remote.git"

            def git(*args, fail=False):
                result = subprocess.run(["git", *args], cwd=root, text=True, capture_output=True, timeout=30)
                self.assertEqual(result.returncode != 0, fail, result.stderr)
                return result.stdout.strip()

            git("init", "-q")
            git("init", "-q", "--bare", str(remote))
            git("config", "user.name", "Offline")
            git("config", "user.email", "quality@example.invalid")
            git("config", "commit.gpgsign", "false")
            shutil.copytree(SCRIPTS.parent / ".githooks", root / ".githooks")
            (root / "scripts").mkdir()
            entry = root / "scripts/quality_hooks.py"
            shutil.copy2(SCRIPTS / entry.name, entry)
            (root / "scripts/quality.py").write_text(
                "import os, pathlib, sys\n"
                "assert 'GIT_INDEX_FILE' not in os.environ\n"
                "value = pathlib.Path('source').read_text()\n"
                "sys.exit(1 if value == sys.argv[1] else 0)\n")
            subprocess.run([sys.executable, entry, "install"], cwd=root, check=True)
            source = root / "source"
            source.write_text("quick")
            git("add", ".")
            source.write_text("good")
            git("commit", "-qm", "Must reject staged failure", fail=True)
            git("add", "source")
            source.write_text("quick")
            git("commit", "-qm", "Good index despite dirty checkout")
            good = git("rev-parse", "HEAD")
            source.write_text("full")
            git("add", "source")
            git("commit", "-qm", "Rejected by pre-push")
            source.write_text("good")
            git("push", str(remote), "HEAD:refs/heads/main", fail=True)
            self.assertFalse(git("ls-remote", str(remote)))
            git("push", str(remote), good + ":refs/heads/main")
            self.assertEqual(git("ls-remote", str(remote)).split()[0], good)
            subprocess.run([sys.executable, entry, "uninstall"], cwd=root, check=True)
            self.assertEqual(git("config", "--local", "--get", "core.hooksPath", fail=True), "")

    def test_existing_hook_path_survives_installer(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "scripts").mkdir()
            entry = root / "scripts/quality_hooks.py"
            shutil.copy2(SCRIPTS / entry.name, entry)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            subprocess.run(["git", "config", "core.hooksPath", "custom"], cwd=root, check=True)
            result = subprocess.run([sys.executable, entry, "install"], cwd=root, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(subprocess.check_output(["git", "config", "core.hooksPath"], cwd=root).strip(), b"custom")
