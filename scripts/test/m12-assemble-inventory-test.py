#!/usr/bin/env python3
"""Regression tests for scripts/package/m12-assemble-inventory.py."""

from __future__ import annotations

from hashlib import sha256
import io
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import unittest
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts" / "package" / "m12-assemble-inventory.py"
PRESERVE_SCRIPT = ROOT / "scripts" / "package" / "m12-preserve-evidence.py"
CANDIDATE = "b75a98ca416cdd6f2a08734ccca20b966de5b7c2"
PRE_REWRITE_CANDIDATE = "889102a62f838f32af3b6c6c3d2f483ca69e2be6"
PRIOR = "77a7600cec7d1f25d44202164699ccc48d418bbe"


def write_tar(path: Path, entries: dict[str, bytes]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with tarfile.open(path, "w:gz") as tf:
        for name, data in entries.items():
            info = tarfile.TarInfo(name=name)
            info.size = len(data)
            tf.addfile(info, io.BytesIO(data))


def write_zip(path: Path, entries: dict[str, bytes]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(path, "w") as zf:
        for name, data in entries.items():
            zf.writestr(name, data)


def seal_stage(stage: Path, candidate: str, target: str, toolchains: list[str]) -> None:
    files = sorted(
        p for p in stage.rglob("*")
        if p.is_file() and p.name not in ("M12-PROVENANCE.json", "M12-SHA256SUMS")
    )
    prov = {
        "schema": 1,
        "candidate": candidate,
        "validation_revision": candidate,
        "channel": "Test",
        "target": target,
        "toolchains": toolchains,
    }
    (stage / "M12-PROVENANCE.json").write_text(json.dumps(prov, indent=2) + "\n", encoding="utf-8")
    all_files = sorted([*files, stage / "M12-PROVENANCE.json"])
    sums = [
        f"{sha256(p.read_bytes()).hexdigest()}  {p.relative_to(stage).as_posix()}\n"
        for p in all_files
    ]
    (stage / "M12-SHA256SUMS").write_text("".join(sums), encoding="utf-8")


def populate_desktop_stage(stage: Path, plat: str, candidate: str, *, include_web: bool = False, include_swift_linux: bool = False, include_apple_xcfw: bool = False) -> None:
    dart_map = {
        "linux-x64": ("linux_x64", "lib", "so"),
        "linux-arm64": ("linux_arm64", "lib", "so"),
        "win-x64": ("windows_x64", "", "dll"),
        "win-arm64": ("windows_arm64", "", "dll"),
        "osx-x64": ("macos_x64", "lib", "dylib"),
        "osx-arm64": ("macos_arm64", "lib", "dylib"),
    }
    js_map = {
        "linux-x64": ("linux-x64", "lib", "so"),
        "linux-arm64": ("linux-arm64", "lib", "so"),
        "win-x64": ("win32-x64", "", "dll"),
        "win-arm64": ("win32-arm64", "", "dll"),
        "osx-x64": ("darwin-x64", "lib", "dylib"),
        "osx-arm64": ("darwin-arm64", "lib", "dylib"),
    }
    jvm_map = {
        "linux-x64": ("linux-x86-64", "lib", "so"),
        "linux-arm64": ("linux-aarch64", "lib", "so"),
        "win-x64": ("win32-x86-64", "", "dll"),
        "win-arm64": ("win32-aarch64", "", "dll"),
        "osx-x64": ("darwin-x86-64", "lib", "dylib"),
        "osx-arm64": ("darwin-aarch64", "lib", "dylib"),
    }
    py_map = {
        "linux-x64": ("cp310-cp310", "manylinux_2_34_x86_64"),
        "linux-arm64": ("cp310-cp310", "manylinux_2_34_aarch64"),
        "win-x64": ("cp310-cp310", "win_amd64"),
        "win-arm64": ("cp311-cp311", "win_arm64"),
        "osx-x64": ("cp310-cp310", "macosx_13_0_x86_64"),
        "osx-arm64": ("cp310-cp310", "macosx_13_0_arm64"),
    }
    for crate in ("openfood", "openfood-core", "openfood-provider", "openfood-types", "openfood-off", "openfood-usda"):
        write_tar(stage / "packages" / "cargo" / f"{crate}-0.1.0.crate", {f"{crate}-0.1.0/Cargo.toml": b"ok"})

    d_abi, pfx, sfx = dart_map[plat]
    for pkg, stem in (("openfood", "openfood_dart_bridge"), ("openfood_off", "openfood_off_native"), ("openfood_usda", "openfood_usda_native")):
        entries = {f"./lib/src/native/{d_abi}/{pfx}{stem}.{sfx}": f"dart-{plat}-{pkg}".encode()}
        if include_web:
            entries[f"./web/{stem}.wasm"] = b"wasm"
        write_tar(stage / "packages" / "dart" / f"{pkg}-0.1.0.tar.gz", entries)

    j_plat, pfx, sfx = js_map[plat]
    for pkg, lib in (("openfood", "openfood.node"), ("openfood-off", f"{pfx}openfood_off_native.{sfx}"), ("openfood-usda", f"{pfx}openfood_usda_native.{sfx}")):
        write_tar(
            stage / "packages" / "javascript" / f"{pkg}-0.1.0.tgz",
            {f"package/native/{j_plat}/{lib}": f"js-{plat}-{pkg}".encode(), f"package/wasm/{pkg}.wasm": b"wasm"},
        )

    py_abi, py_plat = py_map[plat]
    write_zip(stage / "packages" / "python" / f"openfood-0.1.0-{py_abi}-{py_plat}.whl", {"openfood/__init__.py": b""})
    write_zip(stage / "packages" / "python" / f"openfood_off-0.1.0-py3-none-{py_plat}.whl", {"openfood_off/__init__.py": b""})
    write_zip(stage / "packages" / "python" / f"openfood_usda-0.1.0-py3-none-{py_plat}.whl", {"openfood_usda/__init__.py": b""})

    jna, pfx, sfx = jvm_map[plat]
    for pkg, stem in (("openfood-jvm", "openfood_uniffi"), ("openfood-off-jvm", "openfood_off_native"), ("openfood-usda-jvm", "openfood_usda_native")):
        write_zip(stage / "packages" / "jvm" / f"{pkg}-0.1.0.jar", {f"{jna}/{pfx}{stem}.{sfx}": f"jvm-{plat}-{pkg}".encode()})

    _, pfx, sfx = dart_map[plat]
    for pkg, stem in (("OpenFood", "openfood_csharp"), ("OpenFood.Off", "openfood_off_native"), ("OpenFood.Usda", "openfood_usda_native")):
        write_zip(stage / "packages" / "dotnet" / f"{pkg}.0.1.0.nupkg", {f"runtimes/{plat}/native/{pfx}{stem}.{sfx}": f"dn-{plat}-{pkg}".encode()})

    if include_swift_linux:
        for pkg in ("openfood", "openfood-off", "openfood-usda"):
            write_tar(stage / "packages" / "swift" / f"{pkg}-swift-0.1.0.tar.gz", {f"{pkg}/Native/lib/pkgconfig/{pkg}.pc": b"Version: 0.1.0\n"})
    if include_apple_xcfw:
        for pkg in ("openfood", "openfood-off", "openfood-usda"):
            write_tar(stage / "packages" / "swift" / f"{pkg}-swift-0.1.0.tar.gz", {f"{pkg}/Native/Mod.xcframework/Info.plist": b"<plist/>"})

    seal_stage(stage, candidate, plat, [f"dotnet 10.0.405 {plat}"])


class AssembleInventoryTests(unittest.TestCase):
    def test_ignores_unsealed_and_rejects_superseded_android_77a7600(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            # Unsealed legacy directory should be ignored completely.
            write_tar(root / "legacy" / "packages" / "cargo" / "openfood-0.1.0.crate", {"a": b"b"})
            # Superseded Android 77a7600 stage must be rejected even with --prior-equivalent.
            bad_android = root / "android-77a7600"
            for p in ("openfood", "openfood-off", "openfood-usda"):
                write_zip(
                    bad_android / "aar" / f"{p}-android-0.1.0.aar",
                    {"jni/arm64-v8a/libx.so": b"a", "jni/x86_64/libx.so": b"b"},
                )
            (bad_android / "consumers").mkdir(parents=True, exist_ok=True)
            (bad_android / "consumers" / "openfood-pantry-android-arm64.apk").write_bytes(b"apk")
            seal_stage(bad_android, PRIOR, "android-arm64-x64", ["NDK 28"])

            proc = subprocess.run(
                [sys.executable, str(SCRIPT), "inventory", "--roots", str(root), "--prior-equivalent", PRIOR, "--json"],
                capture_output=True, text=True, check=True,
            )
            data = json.loads(proc.stdout)
            by_key = {(s["ecosystem"], s["slice"]): s for s in data["slices"]}
            self.assertEqual(by_key[("android", "aar-arm64-x86_64")]["status"], "MISSING")
            self.assertEqual(by_key[("dart", "android-flutter-arm64")]["status"], "MISSING")

    def test_strict_staging_blocks_missing_slice_and_succeeds_when_complete(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            stages_dir = root / "stages"
            for plat in ("linux-x64", "linux-arm64", "win-x64", "win-arm64", "osx-arm64"):
                populate_desktop_stage(
                    stages_dir / plat,
                    plat,
                    CANDIDATE,
                    include_web=(plat == "linux-x64"),
                    include_swift_linux=(plat in ("linux-x64", "linux-arm64")),
                    include_apple_xcfw=(plat == "osx-arm64"),
                )
            # Android 889102a + iOS simulator 889102a
            and_stage = stages_dir / "android"
            for p in ("openfood", "openfood-off", "openfood-usda"):
                write_zip(and_stage / "aar" / f"{p}-android-0.1.0.aar", {"jni/arm64-v8a/libx.so": b"a", "jni/x86_64/libx.so": b"b"})
            (and_stage / "consumers").mkdir(parents=True, exist_ok=True)
            (and_stage / "consumers" / "openfood-pantry-android-arm64.apk").write_bytes(b"apk")
            seal_stage(and_stage, CANDIDATE, "android-arm64-x64", ["NDK 28"])

            ios_stage = stages_dir / "ios-sim"
            write_tar(ios_stage / "openfood-pantry-ios-simulator.app.tar.gz", {"Runner.app/Runner": b"bin"})
            seal_stage(ios_stage, CANDIDATE, "apple-simulator-arm64", ["Xcode 26.6"])

            # Missing osx-x64 -> must refuse staging!
            out_fail = root / "out-fail"
            fail = subprocess.run(
                [sys.executable, str(SCRIPT), "stage-natives", "--roots", str(stages_dir), "--output", str(out_fail)],
                capture_output=True, text=True, check=False,
            )
            self.assertNotEqual(fail.returncode, 0)
            self.assertIn("dart/osx-x64: MISSING", fail.stderr)
            self.assertIn("dotnet/osx-x64: MISSING", fail.stderr)

            # Add osx-x64 -> full assembly staging must succeed!
            populate_desktop_stage(stages_dir / "osx-x64", "osx-x64", CANDIDATE)
            out_ok = root / "out-ok"
            ok = subprocess.run(
                [sys.executable, str(SCRIPT), "stage-natives", "--roots", str(stages_dir), "--output", str(out_ok)],
                capture_output=True, text=True, check=True,
            )
            self.assertIn("Staged", ok.stdout)
            prov = json.loads((out_ok / "ASSEMBLY-PROVENANCE.json").read_text(encoding="utf-8"))
            self.assertEqual(prov["target_candidate"], CANDIDATE)
            self.assertTrue((out_ok / "natives" / "dart" / "openfood" / "macos_x64" / "libopenfood_dart_bridge.dylib").is_file())
            self.assertTrue((out_ok / "natives" / "javascript" / "openfood" / "darwin-x64" / "openfood.node").is_file())
            self.assertTrue((out_ok / "natives" / "jvm" / "openfood-jvm" / "darwin-x86-64" / "libopenfood_uniffi.dylib").is_file())
            self.assertTrue((out_ok / "natives" / "dotnet" / "OpenFood" / "runtimes" / "osx-x64" / "native" / "libopenfood_csharp.dylib").is_file())
            self.assertTrue((out_ok / "collected" / "android" / "openfood-android-0.1.0.aar").is_file())

    def test_rejects_unsealed_dropped_archive_and_digest_mismatch(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            stage = root / "sealed-stage"
            populate_desktop_stage(stage, "linux-x64", CANDIDATE, include_web=True)

            # Drop an unsealed swift archive into the sealed stage without recording it in M12-SHA256SUMS.
            for pkg in ("openfood", "openfood-off", "openfood-usda"):
                write_tar(
                    stage / "packages" / "swift" / f"{pkg}-swift-0.1.0.tar.gz",
                    {f"{pkg}/Native/lib/pkgconfig/{pkg}.pc": b"Version: 0.1.0\n"},
                )
            proc = subprocess.run(
                [sys.executable, str(SCRIPT), "inventory", "--roots", str(root), "--json"],
                capture_output=True, text=True, check=True,
            )
            by_key = {(s["ecosystem"], s["slice"]): s for s in json.loads(proc.stdout)["slices"]}
            self.assertEqual(by_key[("swift", "linux-x64")]["status"], "MISSING")
            self.assertEqual(by_key[("cargo", "source")]["status"], "SEALED_CANDIDATE")

            # Tamper with a sealed archive -> inventory must fail with digest mismatch.
            tampered = stage / "packages" / "cargo" / "openfood-0.1.0.crate"
            tampered.write_bytes(tampered.read_bytes() + b"tampered")
            bad = subprocess.run(
                [sys.executable, str(SCRIPT), "inventory", "--roots", str(root)],
                capture_output=True, text=True, check=False,
            )
            self.assertNotEqual(bad.returncode, 0)
            self.assertIn("digest mismatch", bad.stderr)

            # Empty checksum_manifest_sha256 must be rejected by both inventory and preserve-sealed.
            stage2 = root / "unbound-stage"
            populate_desktop_stage(stage2, "linux-x64", CANDIDATE, include_web=True)
            prov_path = stage2 / "M12-PROVENANCE.json"
            prov = json.loads(prov_path.read_text(encoding="utf-8"))
            prov["checksum_manifest_sha256"] = ""
            prov_path.write_text(json.dumps(prov, indent=2) + "\n", encoding="utf-8")
            # Remove M12-PROVENANCE.json line from M12-SHA256SUMS to simulate unbound manifest.
            sums_path = stage2 / "M12-SHA256SUMS"
            sums_lines = [l for l in sums_path.read_text(encoding="utf-8").splitlines() if not l.endswith("  M12-PROVENANCE.json")]
            sums_path.write_text("\n".join(sums_lines) + "\n", encoding="utf-8")
            bad_inv = subprocess.run(
                [sys.executable, str(SCRIPT), "inventory", "--roots", str(stage2)],
                capture_output=True, text=True, check=False,
            )
            self.assertNotEqual(bad_inv.returncode, 0)
            self.assertIn("checksum_manifest_sha256", bad_inv.stderr)
            bad_pres = subprocess.run(
                [sys.executable, str(PRESERVE_SCRIPT), "preserve-sealed", str(stage2), "--archive", str(root / "arch")],
                capture_output=True, text=True, check=False,
            )
            self.assertNotEqual(bad_pres.returncode, 0)
            self.assertIn("checksum_manifest_sha256", bad_pres.stderr)

    def test_durable_archive_preserves_readonly_stages_independently_of_target(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            try:
                src_target = root / "target"
                stage = src_target / "m12-linux-x64"
                populate_desktop_stage(stage, "linux-x64", CANDIDATE, include_web=True, include_swift_linux=True)

                diag = src_target / "m12-diag"
                diag.mkdir(parents=True)
                (diag / "validation.log").write_text("diag ok\n", encoding="utf-8")
                diag_meta = {
                    "classification": "failed-run diagnostics only",
                    "validation_revision": CANDIDATE,
                    "run_id": "123",
                    "suite": "rust-ios",
                    "logs": ["validation.log"],
                }
                (diag / "M12-DIAGNOSTICS.json").write_text(json.dumps(diag_meta, indent=2) + "\n", encoding="utf-8")
                diag_sums = [
                    f"{sha256((diag / n).read_bytes()).hexdigest()}  {n}\n"
                    for n in ("M12-DIAGNOSTICS.json", "validation.log")
                ]
                (diag / "M12-DIAGNOSTIC-SHA256SUMS").write_text("".join(diag_sums), encoding="utf-8")

                archive = root / "m12-evidence-archive"
                subprocess.run(
                    [sys.executable, str(PRESERVE_SCRIPT), "preserve-sealed", str(stage), "--archive", str(archive)],
                    check=True, capture_output=True, text=True,
                )
                subprocess.run(
                    [sys.executable, str(PRESERVE_SCRIPT), "preserve-diagnostics", str(diag), "--archive", str(archive)],
                    check=True, capture_output=True, text=True,
                )

                # Refuses to overwrite existing durable archive entry.
                dup = subprocess.run(
                    [sys.executable, str(PRESERVE_SCRIPT), "preserve-sealed", str(stage), "--archive", str(archive)],
                    check=False, capture_output=True, text=True,
                )
                self.assertNotEqual(dup.returncode, 0)
                self.assertIn("Refusing to overwrite", dup.stderr)

                # Refuses archiving diagnostics under sealed/.
                bad_cls = subprocess.run(
                    [sys.executable, str(PRESERVE_SCRIPT), "preserve-sealed", str(diag), "--archive", str(archive)],
                    check=False, capture_output=True, text=True,
                )
                self.assertNotEqual(bad_cls.returncode, 0)

                # Verify full durable archive integrity + read-only permissions.
                ver = subprocess.run(
                    [sys.executable, str(PRESERVE_SCRIPT), "verify", "--archive", str(archive)],
                    check=True, capture_output=True, text=True,
                )
                self.assertIn("1 sealed stage(s), 1 diagnostic bundle(s)", ver.stdout)
                archived_prov = archive / "sealed" / "m12-linux-x64" / "M12-PROVENANCE.json"
                self.assertEqual(archived_prov.stat().st_mode & (stat.S_IWUSR | stat.S_IWGRP | stat.S_IWOTH), 0)

                # Delete source target/ completely and prove inventory still finds all 9 slices from durable archive.
                shutil.rmtree(src_target)
                inv = subprocess.run(
                    [
                        sys.executable, str(SCRIPT), "inventory",
                        "--roots", str(archive / "sealed"), str(src_target), "--json",
                    ],
                    check=True, capture_output=True, text=True,
                )
                by_key = {(s["ecosystem"], s["slice"]): s for s in json.loads(inv.stdout)["slices"]}
                for key in (
                    ("cargo", "source"), ("dart", "linux-x64"), ("dart", "web"),
                    ("javascript", "linux-x64"), ("javascript", "wasm"), ("python", "linux-x64"),
                    ("swift", "linux-x64"), ("jvm", "linux-x64"), ("dotnet", "linux-x64"),
                ):
                    self.assertEqual(by_key[key]["status"], "SEALED_CANDIDATE", key)
            finally:
                # Restore write bits so TemporaryDirectory cleanup can remove read-only test fixtures.
                for dirpath, _, filenames in os.walk(root):
                    d = Path(dirpath)
                    d.chmod(d.stat().st_mode | stat.S_IWUSR)
                    for name in filenames:
                        p = d / name
                        if not p.is_symlink():
                            p.chmod(p.stat().st_mode | stat.S_IWUSR)

    def test_verify_release_candidate_beta_pep440_and_workflow_hardening(self) -> None:
        # 1. Verify verify-release-candidate.py maps 0.1.0-beta.1 -> PEP 440 0.1.0b1 for Python wheels
        #    and rejects mislabeled 0.1.0 wheels under 0.1.0-beta.1.
        verifier = ROOT / "scripts" / "package" / "verify-release-candidate.py"
        notices = (ROOT / "THIRD_PARTY_NOTICES.txt").read_bytes()
        beta = "0.1.0-beta.1"
        py_beta = "0.1.0b1"
        with tempfile.TemporaryDirectory() as td:
            stage = Path(td)
            for crate in ("openfood", "openfood-off", "openfood-usda", "openfood-core", "openfood-provider", "openfood-types"):
                write_tar(
                    stage / "cargo" / f"{crate}-{beta}.crate",
                    {f"{crate}-{beta}/Cargo.toml": f'\n[package]\nname = "{crate}"\nversion = "{beta}"\n'.encode()},
                )
            for name in ("openfood", "openfood-off", "openfood-usda"):
                mod = name.replace("-", "_")
                write_tar(stage / "dart" / f"{mod}-{beta}.tar.gz", {
                    "./pubspec.yaml": f"name: {mod}\nversion: {beta}\n".encode(),
                    "./THIRD_PARTY_NOTICES.txt": notices,
                })
                write_tar(stage / "javascript" / f"{name}-{beta}.tgz", {
                    "package/package.json": json.dumps({"name": name, "version": beta}).encode(),
                    "package/THIRD_PARTY_NOTICES.txt": notices,
                })
                write_zip(stage / "python" / f"{mod}-{py_beta}-py3-none-manylinux_2_34_x86_64.whl", {
                    f"{mod}-{py_beta}.dist-info/METADATA": f"Metadata-Version: 2.1\nName: {name}\nVersion: {py_beta}\n".encode(),
                    f"{mod}-{py_beta}.dist-info/licenses/THIRD_PARTY_NOTICES.txt": notices,
                })
                maven = f"{name}-jvm"
                (stage / "jvm").mkdir(parents=True, exist_ok=True)
                (stage / "jvm" / f"{maven}-{beta}.pom").write_text(
                    f"<project><artifactId>{maven}</artifactId><version>{beta}</version></project>\n", encoding="utf-8"
                )
                for suffix in ("", "-javadoc", "-sources"):
                    write_zip(stage / "jvm" / f"{maven}-{beta}{suffix}.jar", {
                        "META-INF/MANIFEST.MF": f"Manifest-Version: 1.0\nImplementation-Version: {beta}\n".encode(),
                        f"META-INF/{name}/THIRD_PARTY_NOTICES.txt": notices,
                    })
                pc_name = "openfood-swift-" + ("core" if name == "openfood" else name.removeprefix("openfood-"))
                write_tar(stage / "swift" / f"{name}-swift-{beta}.tar.gz", {
                    f"{name}/Native/lib/pkgconfig/{pc_name}.pc": f"Name: {pc_name}\nVersion: {beta}\n".encode(),
                    f"{name}/THIRD_PARTY_NOTICES.txt": notices,
                })
            for nuget in ("OpenFood", "OpenFood.Off", "OpenFood.Usda"):
                write_zip(stage / "dotnet" / f"{nuget}.{beta}.nupkg", {
                    f"{nuget}.nuspec": f"<package><metadata><id>{nuget}</id><version>{beta}</version></metadata></package>".encode(),
                    "licenses/THIRD_PARTY_NOTICES.txt": notices,
                })
            ok = subprocess.run([sys.executable, str(verifier), beta, str(stage)], capture_output=True, text=True, check=False)
            self.assertEqual(ok.returncode, 0, ok.stderr)
            self.assertIn("Verified 33 release candidate 0.1.0-beta.1 artifacts", ok.stdout)

            # Reject a 0.1.0 Python wheel when verifying 0.1.0-beta.1 (no silent relabeling).
            (stage / "python" / f"openfood-{py_beta}-py3-none-manylinux_2_34_x86_64.whl").unlink()
            write_zip(stage / "python" / "openfood-0.1.0-py3-none-manylinux_2_34_x86_64.whl", {
                "openfood-0.1.0.dist-info/METADATA": b"Metadata-Version: 2.1\nName: openfood\nVersion: 0.1.0\n",
                "openfood-0.1.0.dist-info/licenses/THIRD_PARTY_NOTICES.txt": notices,
            })
            bad = subprocess.run([sys.executable, str(verifier), beta, str(stage)], capture_output=True, text=True, check=False)
            self.assertNotEqual(bad.returncode, 0)
            self.assertIn("Expected one openfood wheel for 0.1.0b1", bad.stderr)

        # 2. Verify all GitHub Actions workflows enforce public-repo security invariants.
        import re
        import yaml

        sha_pin = re.compile(r"^[^@]+@[0-9a-f]{40}$")
        for wf_path in sorted((ROOT / ".github" / "workflows").glob("*.yml")):
            wf = yaml.safe_load(wf_path.read_text(encoding="utf-8"))
            triggers = wf.get("on", wf.get(True))
            self.assertEqual(list(triggers.keys()), ["workflow_dispatch"], f"{wf_path.name}: unexpected triggers {triggers}")
            self.assertEqual(wf.get("permissions"), {"contents": "read"}, f"{wf_path.name}: permissions must be read-only")
            self.assertIn("concurrency", wf, f"{wf_path.name}: missing concurrency group")
            for job_name, job in wf.get("jobs", {}).items():
                for step in job.get("steps", []):
                    uses = step.get("uses")
                    if uses:
                        self.assertRegex(uses, sha_pin, f"{wf_path.name}:{job_name}: unpinned action {uses}")
                        if uses.startswith("actions/checkout@"):
                            self.assertIs(
                                step.get("with", {}).get("persist-credentials"),
                                False,
                                f"{wf_path.name}:{job_name}: checkout missing persist-credentials: false",
                            )
                    run_cmd = step.get("run", "")
                    if "npm install" in run_cmd:
                        self.assertIn("--ignore-scripts", run_cmd, f"{wf_path.name}:{job_name}: npm install missing --ignore-scripts")


    def test_prerewrite_provenance_alias_preserved_without_relabeling(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            stage = root / "m12-linux-x86_64-889102a"
            populate_desktop_stage(stage, "linux-x64", PRE_REWRITE_CANDIDATE, include_web=True, include_swift_linux=True)
            proc = subprocess.run(
                [sys.executable, str(SCRIPT), "inventory", "--roots", str(root), "--json"],
                capture_output=True, text=True, check=True,
            )
            payload = json.loads(proc.stdout)
            self.assertEqual(payload["candidate"], CANDIDATE)
            by_key = {(s["ecosystem"], s["slice"]): s for s in payload["slices"]}
            cargo = by_key[("cargo", "source")]
            self.assertEqual(cargo["status"], "SEALED_CANDIDATE")
            # Immutable pre-rewrite SHA is preserved verbatim, never relabeled.
            self.assertEqual(cargo["candidate"], PRE_REWRITE_CANDIDATE)
            self.assertIn("pre-rewrite source-equivalent provenance alias", cargo["note"])

    def test_create_tar_gz_normalizes_ownership_and_preserves_layout(self) -> None:
        helper = ROOT / "scripts" / "package" / "create-tar-gz.py"
        with tempfile.TemporaryDirectory() as td:
            base = Path(td) / "stage"
            (base / "openfood" / "sub").mkdir(parents=True)
            (base / "openfood" / "THIRD_PARTY_NOTICES.txt").write_text("notices\n", encoding="utf-8")
            (base / "openfood" / "sub" / "run.sh").write_text("#!/bin/sh\n", encoding="utf-8")
            os.chmod(base / "openfood" / "sub" / "run.sh", 0o755)
            out_dot = Path(td) / "dart.tar.gz"
            out_pkg = Path(td) / "swift.tar.gz"
            subprocess.run([sys.executable, str(helper), str(base / "openfood"), ".", str(out_dot)], check=True)
            subprocess.run([sys.executable, str(helper), str(base), "openfood", str(out_pkg)], check=True)

            with tarfile.open(out_dot, "r:gz") as tf:
                names = [m.name for m in tf.getmembers()]
                self.assertIn("./THIRD_PARTY_NOTICES.txt", names)
                for m in tf.getmembers():
                    self.assertEqual((m.uid, m.gid, m.uname, m.gname), (0, 0, "", ""))
                run_info = tf.getmember("./sub/run.sh")
                self.assertTrue(run_info.mode & 0o111)
            with tarfile.open(out_pkg, "r:gz") as tf:
                names = [m.name for m in tf.getmembers()]
                self.assertIn("openfood/THIRD_PARTY_NOTICES.txt", names)
                for m in tf.getmembers():
                    self.assertEqual((m.uid, m.gid, m.uname, m.gname), (0, 0, "", ""))


if __name__ == "__main__":
    unittest.main()
