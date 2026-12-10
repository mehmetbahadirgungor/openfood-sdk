#!/usr/bin/env python3
"""Regression tests for candidate evidence inventory and provenance verification."""

from argparse import Namespace
import contextlib
import importlib.util
import io
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("m12_evidence", Path(__file__).with_name("m12-evidence.py"))
evidence = importlib.util.module_from_spec(spec)
spec.loader.exec_module(evidence)


class EvidenceTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        (root / "Cargo.lock").write_text("fixture", encoding="utf-8")
        self.stage = root / "stage"
        self.stage.mkdir()
        self.package = self.stage / "openfood.whl"
        self.package.write_bytes(b"artifact")
        self.args = Namespace(stage=self.stage, candidate="1" * 40, revision="2" * 40,
                              channel="python", target="Linux arm64", toolchain=[])
        with (patch.object(evidence, "ROOT", root),
              patch.object(evidence, "git", side_effect=["2" * 40, ""]),
              patch.object(evidence, "check_candidate"), contextlib.redirect_stdout(io.StringIO())):
            evidence.record(self.args)

    def test_changed_or_missing_artifact_fails(self):
        self.package.write_bytes(b"replaced")
        with self.assertRaisesRegex(ValueError, "inventory or content"):
            evidence.verify(self.args)
        self.package.unlink()
        with self.assertRaisesRegex(ValueError, "no payload"):
            evidence.verify(self.args)

    def test_unrecorded_file_and_symlink_fail(self):
        extra = self.stage / "unlisted.txt"
        extra.touch()
        with self.assertRaisesRegex(ValueError, "inventory or content"):
            evidence.verify(self.args)
        extra.unlink()
        extra.symlink_to(self.package)
        with self.assertRaisesRegex(ValueError, "regular files"):
            evidence.verify(self.args)

    def test_wrong_candidate_and_manifest_fail(self):
        self.args.candidate = "3" * 40
        with self.assertRaisesRegex(ValueError, "recorded candidate"):
            evidence.verify(self.args)
        self.args.candidate = "1" * 40
        (self.stage / evidence.CHECKSUMS).write_bytes(b"corrupted")
        with self.assertRaisesRegex(ValueError, "checksum manifest"):
            evidence.verify(self.args)

    def test_manifest_order_is_independent_of_host_path_sorting(self):
        files = {"z.log": {"sha256": "z"}, "A.log": {"sha256": "a"}}
        self.assertEqual(evidence.checksum_bytes(files), b"a  A.log\nz  z.log\n")

    def test_wrong_validation_revision_fails_before_recording_or_verifying(self):
        self.args.revision = "3" * 40
        with patch.object(evidence, "git", return_value="2" * 40):
            with self.assertRaisesRegex(ValueError, "checkout differs"):
                evidence.record(self.args)
        with self.assertRaisesRegex(ValueError, "recorded validation revision"):
            evidence.verify(self.args)

    def test_descendant_with_sdk_changes_cannot_use_the_previous_candidate(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)

            def git(*args):
                return subprocess.check_output(["git", *args], cwd=root, text=True).strip()

            def commit(message):
                git("add", "--all")
                git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                    "-c", "commit.gpgsign=false", "commit", "-qm", message)
                return git("rev-parse", "HEAD")

            git("init", "-q")
            lock = root / "Cargo.lock"
            lock.write_text("original lock", encoding="utf-8")
            candidate = commit("SDK baseline")
            (root / "validation.txt").write_text("validation", encoding="utf-8")
            validation = commit("validation tooling")
            lock.write_text("updated lock", encoding="utf-8")
            changed = commit("SDK change")
            with patch.object(evidence, "ROOT", root):
                evidence.check_candidate(candidate, validation)
                with self.assertRaisesRegex(ValueError, "differ from the accepted candidate"):
                    evidence.check_candidate(candidate, changed)
                evidence.check_candidate(changed, changed)


if __name__ == "__main__":
    unittest.main()
