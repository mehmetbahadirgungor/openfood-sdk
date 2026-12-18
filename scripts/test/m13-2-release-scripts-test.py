#!/usr/bin/env python3
"""Unit tests for M13.2 release preparation scripts (Maven Central A1 & SwiftPM B2)."""

from __future__ import annotations

from hashlib import md5, sha1, sha256
import io
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tarfile
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[2]
MAVEN_SCRIPT = ROOT / "scripts" / "release" / "prepare-maven-central.py"
SWIFTPM_SCRIPT = ROOT / "scripts" / "release" / "prepare-swiftpm-release.py"
NOTICES = (ROOT / "THIRD_PARTY_NOTICES.txt").read_bytes()


def write_zip(path: Path, members: dict[str, bytes]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(path, "w") as zf:
        for name, data in members.items():
            zf.writestr(name, data)


def make_pom(group: str, artifact: str, version: str, packaging: str, core_dep: str | None, include_dev_conn: bool = True) -> bytes:
    dev_conn = (
        "<developerConnection>scm:git:https://github.com/mehmetbahadirgungor/openfood-sdk.git</developerConnection>"
        if include_dev_conn
        else ""
    )
    dep = (
        f"<dependency><groupId>{group}</groupId><artifactId>{core_dep}</artifactId><version>{version}</version></dependency>"
        if core_dep
        else ""
    )
    return f"""<project xmlns="http://maven.apache.org/POM/4.0.0">
  <modelVersion>4.0.0</modelVersion>
  <groupId>{group}</groupId>
  <artifactId>{artifact}</artifactId>
  <version>{version}</version>
  <packaging>{packaging}</packaging>
  <name>{artifact}</name>
  <description>Test artifact</description>
  <url>https://github.com/mehmetbahadirgungor/openfood-sdk</url>
  <licenses>
    <license><name>MIT</name><url>https://opensource.org/license/mit</url></license>
    <license><name>Apache-2.0</name><url>https://www.apache.org/licenses/LICENSE-2.0</url></license>
  </licenses>
  <developers>
    <developer><id>mehmetbahadirgungor</id><name>OpenFood SDK contributors</name></developer>
  </developers>
  <scm>
    <url>https://github.com/mehmetbahadirgungor/openfood-sdk</url>
    <connection>scm:git:https://github.com/mehmetbahadirgungor/openfood-sdk.git</connection>
    {dev_conn}
  </scm>
  <dependencies>{dep}</dependencies>
</project>
""".encode("utf-8")


class M132ReleaseScriptsTest(unittest.TestCase):
    def _populate_maven_fixture(self, root: Path, group: str = "io.github.mehmetbahadirgungor", include_dev_conn: bool = True) -> tuple[Path, Path]:
        jvm = root / "jvm"
        android = root / "android"
        jvm.mkdir()
        android.mkdir()
        for plat, dest, packaging in (("jvm", jvm, "jar"), ("android", android, "aar")):
            for pkg in ("openfood", "openfood-off", "openfood-usda"):
                art = f"{pkg}-{plat}"
                stem = f"{art}-0.1.0"
                core_dep = None if pkg == "openfood" else f"openfood-{plat}"
                (dest / f"{stem}.pom").write_bytes(make_pom(group, art, "0.1.0", packaging, core_dep, include_dev_conn))
                notice_members = {
                    f"META-INF/{pkg}/LICENSE-MIT": b"MIT",
                    f"META-INF/{pkg}/LICENSE-APACHE": b"Apache",
                    f"META-INF/{pkg}/THIRD_PARTY_NOTICES.txt": NOTICES,
                }
                if packaging == "aar":
                    buf = io.BytesIO()
                    with zipfile.ZipFile(buf, "w") as cz:
                        for k, v in notice_members.items():
                            cz.writestr(k, v)
                    write_zip(dest / f"{stem}.aar", {"classes.jar": buf.getvalue()})
                else:
                    write_zip(dest / f"{stem}.jar", notice_members)
                write_zip(dest / f"{stem}-sources.jar", notice_members)
                write_zip(dest / f"{stem}-javadoc.jar", notice_members)
        return jvm, android

    def test_maven_central_bundle_build_and_reject_bad_pom(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            jvm, android = self._populate_maven_fixture(root)
            bundle = root / "bundle.zip"
            proc = subprocess.run(
                [sys.executable, str(MAVEN_SCRIPT), "build", "--jvm-dir", str(jvm), "--android-dir", str(android), "--output", str(bundle)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            with zipfile.ZipFile(bundle, "r") as zf:
                names = set(zf.namelist())
                pom_rel = "io/github/mehmetbahadirgungor/openfood-jvm/0.1.0/openfood-jvm-0.1.0.pom"
                self.assertIn(pom_rel, names)
                self.assertEqual(zf.read(f"{pom_rel}.md5").decode(), md5(zf.read(pom_rel)).hexdigest())
                self.assertEqual(zf.read(f"{pom_rel}.sha1").decode(), sha1(zf.read(pom_rel)).hexdigest())

            # Reject missing developerConnection
            bad_root = root / "bad"
            bad_root.mkdir()
            bjvm, bandroid = self._populate_maven_fixture(bad_root, include_dev_conn=False)
            bad = subprocess.run(
                [sys.executable, str(MAVEN_SCRIPT), "build", "--jvm-dir", str(bjvm), "--android-dir", str(bandroid), "--output", str(bad_root / "bad.zip")],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(bad.returncode, 0)
            self.assertIn("developerConnection", bad.stderr)

            # Reject wrong groupId (org.openfood)
            old_root = root / "old"
            old_root.mkdir()
            ojvm, oandroid = self._populate_maven_fixture(old_root, group="org.openfood")
            old = subprocess.run(
                [sys.executable, str(MAVEN_SCRIPT), "build", "--jvm-dir", str(ojvm), "--android-dir", str(oandroid), "--output", str(old_root / "old.zip")],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(old.returncode, 0)
            self.assertIn("expected <groupId>io.github.mehmetbahadirgungor</groupId>", old.stderr)

    def test_swiftpm_remote_build_preserves_symlinks_and_is_deterministic(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            tar_dir = root / "tarballs"
            tar_dir.mkdir()
            for pkg, xcf, is_core in (
                ("openfood", "OpenFoodBridgeFFI", True),
                ("openfood-off", "OpenFoodOffNative", False),
                ("openfood-usda", "OpenFoodUsdaNative", False),
            ):
                stage = root / f"src-{pkg}" / pkg
                (stage / "Sources" / "Dummy").mkdir(parents=True)
                (stage / "Sources" / "Dummy" / "File.swift").write_text("public let x = 1\n", encoding="utf-8")
                if is_core:
                    (stage / "Sources" / "OpenFoodBridge").mkdir(parents=True)
                    (stage / "Sources" / "OpenFoodBridge" / "OpenFoodBridge.swift").write_text("// bridge\n", encoding="utf-8")
                (stage / "LICENSE-MIT").write_text("MIT\n", encoding="utf-8")
                (stage / "LICENSE-APACHE").write_text("Apache\n", encoding="utf-8")
                (stage / "THIRD_PARTY_NOTICES.txt").write_bytes(NOTICES)
                xcf_dir = stage / "Native" / f"{xcf}.xcframework"
                xcf_dir.mkdir(parents=True)
                (xcf_dir / "Info.plist").write_text("<plist/>\n", encoding="utf-8")
                if not is_core:
                    fw = xcf_dir / "macos-arm64_x86_64" / f"{xcf}.framework"
                    (fw / "Versions" / "A" / "Headers").mkdir(parents=True)
                    (fw / "Versions" / "A" / "Modules").mkdir(parents=True)
                    (fw / "Versions" / "A" / "Resources").mkdir(parents=True)
                    (fw / "Versions" / "A" / xcf).write_bytes(b"macho")
                    os.symlink("A", fw / "Versions" / "Current")
                    for name in ("Headers", "Modules", "Resources", xcf):
                        os.symlink(f"Versions/Current/{name}", fw / name)
                tar_path = tar_dir / f"{pkg}-swift-0.1.0.tar.gz"
                with tarfile.open(tar_path, "w:gz") as tf:
                    tf.add(stage, arcname=pkg)

            out1 = root / "out1"
            out2 = root / "out2"
            for out in (out1, out2):
                proc = subprocess.run(
                    [sys.executable, str(SWIFTPM_SCRIPT), "build", "--swift-archive-dir", str(tar_dir), "--output", str(out)],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                self.assertEqual(proc.returncode, 0, proc.stderr)

            # Deterministic SHA-256 across independent builds
            self.assertEqual(
                (out1 / "XCFRAMEWORK-SHA256SUMS.txt").read_text(encoding="utf-8"),
                (out2 / "XCFRAMEWORK-SHA256SUMS.txt").read_text(encoding="utf-8"),
            )
            # Symlink mode preserved in ZIP
            with zipfile.ZipFile(out1 / "xcframeworks" / "OpenFoodOffNative-0.1.0.xcframework.zip", "r") as zf:
                info = zf.getinfo("OpenFoodOffNative.xcframework/macos-arm64_x86_64/OpenFoodOffNative.framework/Headers")
                self.assertTrue(stat.S_ISLNK(info.external_attr >> 16))
                self.assertEqual(zf.read(info).decode("utf-8"), "Versions/Current/Headers")


if __name__ == "__main__":
    unittest.main()
