"""Offline host-specific feeds, resumable uploads and activation ordering."""
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import publish_dual


class DualPublisherTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.bundle = Path(temporary.name) / "bundle"
        self.bundle.mkdir()
        (self.bundle / "release-manifest.json").write_text(json.dumps({"sourceCommit": "a" * 40}))
        self.events = []
        self.manifest = {"version": "0.1.12", "build": 33}
        replacements = {"validate_bundle": mock.Mock(return_value=(self.manifest, [])),
            "credential": mock.Mock(return_value="private"), "check_repositories": mock.Mock(),
            "check_origin": mock.Mock(), "subprocess": mock.Mock(),
            "git": mock.Mock(return_value=""), "push": mock.Mock(side_effect=lambda _, host: self.events.append(host)),
            "publish": mock.Mock(side_effect=lambda *a: self.events.append("github-published")),
            "activate_manifest": mock.Mock(side_effect=lambda *a: self.events.append("github-active")),
            "publish_feeds": mock.Mock(side_effect=lambda *a, **kw:
                self.events.append("feeds-preflight" if kw else "feeds-active")),
            "GiteeAPI": mock.Mock(), "GiteeRelease": mock.Mock()}
        for name, value in replacements.items():
            patcher = mock.patch.object(publish_dual, name, value)
            setattr(self, name, patcher.start())
            self.addCleanup(patcher.stop)
        self.mirror = self.GiteeRelease.return_value
        self.mirror.stage.side_effect = lambda: self.events.append("gitee-verified")
        self.mirror.activate.side_effect = lambda: self.events.append("gitee-active")

    def receipt(self):
        return json.loads((self.bundle.parent / "bundle-publication.json").read_text())

    def test_each_host_verifies_before_its_own_activation(self):
        publish_dual.publish_dual(self.bundle, True)
        self.assertEqual(self.events, ["GitHub", "github-published", "github-active",
            "Gitee", "gitee-verified", "feeds-preflight", "gitee-active", "feeds-active"])
        self.assertTrue(self.receipt()["sourceSynced"])
        self.assertFalse(self.receipt()["failures"])

    def test_invalid_bundle_blocks_both(self):
        self.validate_bundle.side_effect = ValueError("signature mismatch")
        with self.assertRaisesRegex(ValueError, "signature mismatch"):
            publish_dual.publish_dual(self.bundle, True)
        self.push.assert_not_called()
        self.publish.assert_not_called()
        self.mirror.stage.assert_not_called()

    def test_changed_shared_package_after_first_host_cannot_reach_second(self):
        package = self.bundle / "fixture.dmg"
        package.write_bytes(b"audited")
        self.validate_bundle.return_value = (self.manifest, [package])
        self.publish.side_effect = lambda *args: package.write_bytes(b"modified")
        with self.assertRaisesRegex(ValueError, "Gitee"):
            publish_dual.publish_dual(self.bundle, True)
        self.mirror.stage.assert_not_called()
        self.assertEqual(self.receipt()["failures"]["Gitee"]["phase"], "bundle")

    def test_reject_foreign_origin_and_mismatched_local_tag_before_any_remote(self):
        self.check_origin.side_effect = ValueError("wrong repository")
        with self.assertRaisesRegex(ValueError, "wrong repository"):
            publish_dual.publish_dual(self.bundle, True)
        self.check_origin.side_effect = None
        self.git.side_effect = ["", "", "v0.1.12", "b" * 40]
        with self.assertRaisesRegex(ValueError, "Local tag differs"):
            publish_dual.publish_dual(self.bundle, True)
        self.push.assert_not_called()

    def test_gitee_stage_failure_does_not_block_github(self):
        self.mirror.stage.side_effect = ValueError("upload failed")
        with self.assertRaisesRegex(ValueError, "Gitee"):
            publish_dual.publish_dual(self.bundle, True)
        self.mirror.activate.assert_not_called()
        self.publish_feeds.assert_not_called()
        self.assertTrue(self.receipt()["githubActivated"])
        self.assertFalse(self.receipt()["giteeVerified"])

    def test_gitee_credential_failure_stops_only_gitee_before_push(self):
        self.credential.side_effect = ValueError("credential missing")
        with self.assertRaisesRegex(ValueError, "Gitee"):
            publish_dual.publish_dual(self.bundle, True)
        self.push.assert_called_once_with("v0.1.12", host="GitHub")
        self.assertTrue(self.receipt()["githubActivated"])
        self.assertFalse(self.receipt()["sourceSynced"])

    def test_missing_gh_stops_only_github_before_push(self):
        self.subprocess.run.side_effect = FileNotFoundError("gh")
        with self.assertRaisesRegex(ValueError, "GitHub"):
            publish_dual.publish_dual(self.bundle, True)
        self.push.assert_called_once_with("v0.1.12", host="Gitee")
        self.publish.assert_not_called()
        self.assertTrue(self.receipt()["giteeActivated"])

    def test_staging_does_not_activate(self):
        publish_dual.publish_dual(self.bundle, False)
        self.activate_manifest.assert_not_called()
        self.mirror.activate.assert_not_called()
        self.publish_feeds.assert_not_called()
        self.assertTrue(self.receipt()["giteeVerified"])

    def test_github_rollback_rejection_does_not_block_gitee_verification(self):
        self.activate_manifest.side_effect = ValueError("rollback")
        with self.assertRaisesRegex(ValueError, "GitHub"):
            publish_dual.publish_dual(self.bundle, True)
        self.assertFalse(self.receipt()["githubActivated"])
        self.assertTrue(self.receipt()["giteeActivated"])

    def test_gitee_rollback_rejection_prevents_formal_release(self):
        self.publish_feeds.side_effect = ValueError("rollback")
        with self.assertRaisesRegex(ValueError, "Gitee"):
            publish_dual.publish_dual(self.bundle, True)
        self.mirror.activate.assert_not_called()
        self.assertTrue(self.receipt()["githubActivated"])
        self.assertFalse(self.receipt()["giteeActivated"])

    def test_raw_readback_failure_keeps_github_active_and_recovery_rechecks_both(self):
        self.publish_feeds.side_effect = [None, OSError("raw unavailable"), None, None]
        with self.assertRaisesRegex(ValueError, "Gitee"):
            publish_dual.publish_dual(self.bundle, True)
        state = self.receipt()
        self.assertTrue(state["giteeFormal"])
        self.assertFalse(state["giteeActivated"])
        self.assertTrue(state["githubActivated"])
        self.assertEqual(state["failures"]["Gitee"]["phase"], "feed push/readback")
        publish_dual.publish_dual(self.bundle, True)
        self.assertEqual(self.activate_manifest.call_count, 2)
        self.assertEqual(self.mirror.stage.call_count, 2)
        self.assertTrue(self.receipt()["giteeActivated"])
        self.assertFalse(self.receipt()["failures"])

    def test_source_sync_failure_is_local_to_each_host(self):
        for index, failed in enumerate(["GitHub", "Gitee"]):
            self.push.side_effect = [ValueError("offline"), None] if index == 0 else [None, ValueError("offline")]
            with self.assertRaisesRegex(ValueError, failed):
                publish_dual.publish_dual(self.bundle, True)
            state = self.receipt()
            self.assertFalse(state["sourceSynced"])
            self.assertEqual(state["githubActivated"], index == 1)
            self.assertEqual(state["giteeActivated"], index == 0)
        self.publish.assert_called_once()
        self.mirror.stage.assert_called_once()

    def test_both_failures_reported_without_persisting_exception_details(self):
        self.publish.side_effect = OSError("sensitive text")
        self.mirror.stage.side_effect = OSError("sensitive text")
        with self.assertRaisesRegex(ValueError, "GitHub, Gitee"):
            publish_dual.publish_dual(self.bundle, True)
        self.assertEqual(set(self.receipt()["failures"]), {"GitHub", "Gitee"})
        self.assertNotIn("sensitive text", str(self.receipt()))
        self.activate_manifest.assert_not_called()
        self.publish_feeds.assert_not_called()
