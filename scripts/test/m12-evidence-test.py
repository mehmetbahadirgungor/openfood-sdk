#!/usr/bin/env python3
"""Regression tests for candidate evidence inventory and provenance verification."""

from argparse import Namespace
import contextlib
import importlib.util
import io
from pathlib import Path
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
        self.args = Namespace(stage=self.stage, candidate="1" * 40, channel="python", target="Linux arm64", toolchain=[])
        with (patch.object(evidence, "ROOT", root),
              patch.object(evidence, "git", side_effect=["2" * 40, ""]),
              patch.object(evidence.subprocess, "run"), contextlib.redirect_stdout(io.StringIO())):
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


if __name__ == "__main__":
    unittest.main()
