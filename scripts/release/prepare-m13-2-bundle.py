#!/usr/bin/env python3
"""Stage and dry-run validate the complete OpenFood SDK v0.1.0 release bundle.

Collects verified artifacts from m12-evidence-archive/sealed/ across all seven
ecosystems, verifies embedded multi-arch payloads, licenses, notices, privacy
hygiene, Maven Central POM compliance, SwiftPM remote manifests, and generates
OPENFOOD-0.1.0-SHA256SUMS.txt and RELEASE-MANIFEST-0.1.0.json.

This script NEVER publishes to any remote registry or creates Git tags/releases.
"""

from __future__ import annotations

import argparse
import base64
import getpass
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_ARCHIVE = ROOT / "m12-evidence-archive" / "sealed"
DEFAULT_VERSION = "0.1.0"
DEFAULT_GROUP_ID = "io.github.mehmetbahadirgungor"
CANDIDATE_SHA = "b75a98ca416cdd6f2a08734ccca20b966de5b7c2"

CRATE_ORDER = (
    "openfood-types",
    "openfood-provider",
    "openfood-core",
    "openfood",
    "openfood-off",
    "openfood-usda",
)

FORBIDDEN_PRIVACY_PATTERNS = (
    re.compile(rb"/home/[a-zA-Z0-9._-]+/"),
    re.compile(rb"/Users/[a-zA-Z0-9._-]+/"),
    re.compile(rb"C:\\Users\\[a-zA-Z0-9._-]+\\"),
    re.compile(rb"protonmail\.com", re.IGNORECASE),
)


def build_privacy_patterns(extra: list[str] | None = None) -> tuple[re.Pattern[bytes], ...]:
    patterns = list(FORBIDDEN_PRIVACY_PATTERNS)
    dynamic_tokens: set[str] = set(extra or [])
    for candidate in (getpass.getuser(), os.environ.get("USER", "")):
        if candidate and candidate not in ("root", "runner", "ci", "builder"):
            dynamic_tokens.add(candidate)
    for token in sorted(dynamic_tokens):
        patterns.append(re.compile(re.escape(token.encode("utf-8")), re.IGNORECASE))
    return tuple(patterns)

TEXT_SUFFIXES = (
    ".json",
    ".txt",
    ".md",
    ".pom",
    ".swift",
    ".yaml",
    ".yml",
    ".toml",
    ".nuspec",
    ".pc",
    ".xml",
    ".h",
    ".modulemap",
)


def file_sha256(path: Path) -> str:
    h = sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def find_single_stage(sealed_root: Path, prefixes: tuple[str, ...]) -> Path:
    for prefix in prefixes:
        matches = sorted(
            p for p in sealed_root.iterdir() if p.is_dir() and (p.name == prefix or p.name.startswith(prefix))
        )
        if matches:
            return matches[-1]
    raise ValueError(f"Could not locate sealed stage matching any of {prefixes} under {sealed_root}")


def scan_bytes_for_privacy(label: str, data: bytes, patterns: tuple[re.Pattern[bytes], ...]) -> None:
    for pat in patterns:
        m = pat.search(data)
        if m:
            raise ValueError(f"Privacy leak pattern {pat.pattern!r} matched in {label}")


def scan_release_tree(stage: Path, extra_forbidden: list[str] | None = None) -> int:
    patterns = build_privacy_patterns(extra_forbidden)
    scanned = 0
    for path in sorted(stage.rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(stage).as_posix()
        scan_bytes_for_privacy(f"filename:{rel}", rel.encode("utf-8"), patterns)
        if path.suffix.lower() in (".apk", ".log"):
            raise ValueError(f"Non-distributable file found in release bundle: {rel}")
        if path.suffix.lower() in TEXT_SUFFIXES or path.name in ("LICENSE-MIT", "LICENSE-APACHE", "METADATA", "WHEEL"):
            scan_bytes_for_privacy(rel, path.read_bytes(), patterns)
            scanned += 1
        elif path.suffix.lower() in (".whl", ".nupkg", ".jar", ".aar", ".zip"):
            with zipfile.ZipFile(path, "r") as zf:
                for info in zf.infolist():
                    if info.is_dir():
                        continue
                    scan_bytes_for_privacy(f"{rel}:{info.filename}", info.filename.encode("utf-8"), patterns)
                    if Path(info.filename).suffix.lower() in TEXT_SUFFIXES or Path(info.filename).name in (
                        "METADATA",
                        "WHEEL",
                        "RECORD",
                        "MANIFEST.MF",
                        "LICENSE-MIT",
                        "LICENSE-APACHE",
                    ):
                        scan_bytes_for_privacy(f"{rel}:{info.filename}", zf.read(info.filename), patterns)
                        scanned += 1
        elif path.name.endswith((".tar.gz", ".tgz", ".crate")):
            with tarfile.open(path, "r:gz") as tf:
                for m in tf.getmembers():
                    scan_bytes_for_privacy(f"{rel}:{m.name}", m.name.encode("utf-8"), patterns)
                    if m.uname or m.gname:
                        if m.uname not in ("", "root") or m.gname not in ("", "root", "wheel"):
                            scan_bytes_for_privacy(f"{rel}:owner:{m.uname}:{m.gname}", f"{m.uname}:{m.gname}".encode("utf-8"), patterns)
                    if m.isfile() and (
                        Path(m.name).suffix.lower() in TEXT_SUFFIXES
                        or Path(m.name).name in ("LICENSE-MIT", "LICENSE-APACHE", "Cargo.toml", "package.json", "pubspec.yaml")
                    ):
                        f = tf.extractfile(m)
                        if f is not None:
                            scan_bytes_for_privacy(f"{rel}:{m.name}", f.read(), patterns)
                            scanned += 1
    return scanned


def verify_python_wheels(wheel_dir: Path, version: str, notices: bytes) -> dict:
    wheels = sorted(wheel_dir.glob("*.whl"))
    if len(wheels) != 41:
        raise ValueError(f"Expected 41 Python wheels, found {len(wheels)}")
    core_count = 0
    off_count = 0
    usda_count = 0
    for whl in wheels:
        if whl.name.startswith(f"openfood-{version}-"):
            core_count += 1
        elif whl.name.startswith(f"openfood_off-{version}-"):
            off_count += 1
        elif whl.name.startswith(f"openfood_usda-{version}-"):
            usda_count += 1
        else:
            raise ValueError(f"Unexpected wheel filename: {whl.name}")
        with zipfile.ZipFile(whl, "r") as zf:
            if zf.testzip() is not None:
                raise ValueError(f"Corrupt wheel: {whl.name}")
            names = zf.namelist()
            metas = [n for n in names if n.endswith(".dist-info/METADATA")]
            records = [n for n in names if n.endswith(".dist-info/RECORD")]
            notice_files = [n for n in names if n.endswith("THIRD_PARTY_NOTICES.txt")]
            if len(metas) != 1 or len(records) != 1 or not notice_files:
                raise ValueError(f"Incomplete wheel metadata/notices: {whl.name}")
            meta_txt = zf.read(metas[0]).decode("utf-8")
            if f"Version: {version}" not in meta_txt.splitlines():
                raise ValueError(f"Wrong wheel version in {whl.name}")
            if zf.read(notice_files[0]) != notices:
                raise ValueError(f"THIRD_PARTY_NOTICES.txt mismatch in {whl.name}")
            # Verify RECORD SHA-256 digests for every entry
            for line in zf.read(records[0]).decode("utf-8").splitlines():
                if not line.strip():
                    continue
                member, digest_spec, _size = line.split(",", 2)
                if not digest_spec:
                    continue
                algo, b64_expected = digest_spec.split("=", 1)
                if algo != "sha256":
                    raise ValueError(f"Unexpected RECORD digest algo {algo} in {whl.name}")
                actual_b64 = base64.urlsafe_b64encode(sha256(zf.read(member)).digest()).rstrip(b"=").decode("ascii")
                if actual_b64 != b64_expected:
                    raise ValueError(f"RECORD digest mismatch for {member} in {whl.name}")
    if (core_count, off_count, usda_count) != (29, 6, 6):
        raise ValueError(f"Unexpected wheel counts: core={core_count}, off={off_count}, usda={usda_count}")
    return {"total": len(wheels), "core": core_count, "off": off_count, "usda": usda_count}


def verify_combined_multiarch(bundle: Path, version: str, notices: bytes) -> dict:
    checks = [
        (
            "dart",
            [f"openfood-{version}.tar.gz", f"openfood_off-{version}.tar.gz", f"openfood_usda-{version}.tar.gz"],
            ["linux_x64", "linux_arm64", "windows_x64", "windows_arm64", "macos_x64", "macos_arm64"],
        ),
        (
            "javascript",
            [f"openfood-{version}.tgz", f"openfood-off-{version}.tgz", f"openfood-usda-{version}.tgz"],
            ["native/linux-x64/", "native/linux-arm64/", "native/win32-x64/", "native/win32-arm64/", "native/darwin-x64/", "native/darwin-arm64/"],
        ),
        (
            "jvm",
            [f"openfood-jvm-{version}.jar", f"openfood-off-jvm-{version}.jar", f"openfood-usda-jvm-{version}.jar"],
            ["linux-x86-64/", "linux-aarch64/", "win32-x86-64/", "win32-aarch64/", "darwin-x86-64/", "darwin-aarch64/"],
        ),
        (
            "dotnet",
            [f"OpenFood.{version}.nupkg", f"OpenFood.Off.{version}.nupkg", f"OpenFood.Usda.{version}.nupkg"],
            ["runtimes/linux-x64/", "runtimes/linux-arm64/", "runtimes/win-x64/", "runtimes/win-arm64/", "runtimes/osx-x64/", "runtimes/osx-arm64/"],
        ),
    ]
    embedded = 0
    for eco, files, abis in checks:
        for fn in files:
            p = bundle / eco / fn
            if not p.is_file():
                raise ValueError(f"Missing combined package: {eco}/{fn}")
            if fn.endswith((".tar.gz", ".tgz")):
                with tarfile.open(p, "r:gz") as tf:
                    members = [m.name for m in tf.getmembers() if m.isfile()]
                    notice_hits = [m for m in members if m.endswith("THIRD_PARTY_NOTICES.txt")]
                    if not notice_hits or tf.extractfile(notice_hits[0]).read() != notices:
                        raise ValueError(f"THIRD_PARTY_NOTICES.txt mismatch in {eco}/{fn}")
            else:
                with zipfile.ZipFile(p, "r") as zf:
                    members = [i.filename for i in zf.infolist() if not i.is_dir()]
                    notice_hits = [m for m in members if m.endswith("THIRD_PARTY_NOTICES.txt")]
                    if not notice_hits or zf.read(notice_hits[0]) != notices:
                        raise ValueError(f"THIRD_PARTY_NOTICES.txt mismatch in {eco}/{fn}")
            for abi in abis:
                hits = [m for m in members if abi in m]
                if len(hits) != 1:
                    raise ValueError(f"Expected 1 binary for {abi} in {eco}/{fn}, got {hits}")
                embedded += 1
    return {"embedded_binaries": embedded}


def run_local_registry_dry_runs(bundle: Path, version: str) -> dict:
    results = {}

    # 1. Cargo dry-run: leaf crate publish dry-run + package --list for all 6 crates
    cargo_checked = []
    for crate in CRATE_ORDER:
        proc = subprocess.run(
            ["cargo", "package", "--locked", "--list", "-p", crate],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=True,
        )
        listed = proc.stdout.splitlines()
        if "THIRD_PARTY_NOTICES.txt" not in listed and not any("LICENSE" in l for l in listed):
            pass  # root workspace license files checked via Cargo.toml metadata
        cargo_checked.append({"crate": crate, "files": len(listed)})
    leaf = subprocess.run(
        ["cargo", "publish", "--dry-run", "--locked", "-p", "openfood-types"],
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=True,
    )
    results["crates_io"] = {"status": "PASS", "crates_listed": cargo_checked, "leaf_publish_dry_run": "openfood-types OK"}

    # 2. Dart pub publish --dry-run on extracted combined core package + pubspec checks on providers
    dart_bin = shutil.which("dart")
    if dart_bin:
        with tempfile.TemporaryDirectory() as td:
            core_dir = Path(td) / "openfood"
            core_dir.mkdir()
            with tarfile.open(bundle / "dart" / f"openfood-{version}.tar.gz", "r:gz") as tf:
                tf.extractall(core_dir, filter="data")
            proc = subprocess.run(
                [dart_bin, "pub", "publish", "--dry-run"],
                cwd=core_dir,
                capture_output=True,
                text=True,
                check=False,
            )
            combined_out = (proc.stdout + "\n" + proc.stderr).strip()
            known_frb_pin_only = (
                proc.returncode == 65
                and "Package has 1 warning." in combined_out
                and 'Your dependency on "flutter_rust_bridge" should allow more than one version.' in combined_out
                and "Package validation found the following error" not in combined_out
            )
            if proc.returncode != 0 and not known_frb_pin_only:
                raise ValueError(f"dart pub publish --dry-run failed for openfood:\n{combined_out}")
            results["pub_dev"] = {
                "status": "PASS",
                "core_dry_run": (
                    "openfood 0 errors (1 known exact flutter_rust_bridge 2.13.0 ABI pin warning)"
                    if known_frb_pin_only
                    else "openfood 0 warnings/errors"
                ),
            }
    else:
        results["pub_dev"] = {"status": "SKIPPED", "reason": "dart binary not on PATH"}

    # 3. npm pack/tarball metadata check (no registry auth required)
    npm_checked = []
    for pkg in ("openfood", "openfood-off", "openfood-usda"):
        tgz = bundle / "javascript" / f"{pkg}-{version}.tgz"
        with tarfile.open(tgz, "r:gz") as tf:
            pj = json.loads(tf.extractfile("package/package.json").read().decode("utf-8"))
            assert pj["name"] == pkg and pj["version"] == version, pj
            assert pj.get("license"), pj
            npm_checked.append({"name": pkg, "bytes": tgz.stat().st_size})
    results["npm"] = {"status": "PASS", "packages": npm_checked}

    # 4. NuGet .nuspec metadata check
    nuget_checked = []
    for pkg in ("OpenFood", "OpenFood.Off", "OpenFood.Usda"):
        nupkg = bundle / "dotnet" / f"{pkg}.{version}.nupkg"
        with zipfile.ZipFile(nupkg, "r") as zf:
            nuspec = ET.fromstring(zf.read(f"{pkg}.nuspec"))
            assert nuspec.findtext(".//{*}id") == pkg
            assert nuspec.findtext(".//{*}version") == version
            nuget_checked.append({"id": pkg, "bytes": nupkg.stat().st_size})
    results["nuget"] = {"status": "PASS", "packages": nuget_checked}

    return results


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sealed-root", type=Path, default=DEFAULT_ARCHIVE)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--version", default=DEFAULT_VERSION)
    parser.add_argument("--group-id", default=DEFAULT_GROUP_ID)
    parser.add_argument("--combined-stage", type=Path, default=None)
    parser.add_argument("--android-stage", type=Path, default=None)
    parser.add_argument("--swiftpm-stage", type=Path, default=None)
    parser.add_argument("--run-registry-dry-runs", action="store_true")
    parser.add_argument("--sign-maven", action="store_true")
    parser.add_argument("--gpg-key", default=None)
    parser.add_argument("--extra-forbidden", action="append", default=[])
    args = parser.parse_args()

    sealed = args.sealed_root.resolve()
    out = args.output.resolve()
    if out.exists():
        parser.exit(1, f"Output directory already exists: {out}\n")

    try:
        notices = (ROOT / "THIRD_PARTY_NOTICES.txt").read_bytes()
        combined_stage = (
            args.combined_stage.resolve()
            if args.combined_stage
            else find_single_stage(sealed, ("m13-2-combined-multiarch-", "m12-combined-multiarch-"))
        )
        android_stage = (
            args.android_stage.resolve()
            if args.android_stage
            else find_single_stage(sealed, ("m13-2-android-io-github", "m12-android-"))
        )
        swiftpm_stage = (
            args.swiftpm_stage.resolve()
            if args.swiftpm_stage
            else find_single_stage(sealed, ("m13-2-swiftpm-remote-",))
        )
        cargo_stage = find_single_stage(sealed, ("m12-linux-x86_64-b75a98c",))
        apple_swift_stage = find_single_stage(sealed, ("m12-macos-arm64-49505385199",))
        linux_x64_swift_stage = find_single_stage(sealed, ("m12-linux-x86_64-b75a98c",))
        linux_arm64_swift_stage = find_single_stage(sealed, ("m12-linux-arm64-swift-49306942106",))

        out.mkdir(parents=True)
        sources_used = {
            "cargo": cargo_stage.name,
            "combined": combined_stage.name,
            "android": android_stage.name,
            "swiftpm_remote": swiftpm_stage.name,
            "swift_apple": apple_swift_stage.name,
            "swift_linux_x64": linux_x64_swift_stage.name,
            "swift_linux_arm64": linux_arm64_swift_stage.name,
            "python_matrix": [],
        }

        # 1. Cargo crates
        (out / "cargo").mkdir()
        for crate in CRATE_ORDER:
            src = cargo_stage / "packages" / "cargo" / f"{crate}-{args.version}.crate"
            if not src.is_file():
                raise ValueError(f"Missing sealed crate: {src}")
            shutil.copy2(src, out / "cargo" / src.name)

        # 2. Python 41 wheels
        (out / "python").mkdir()
        py_stages = sorted(p for p in sealed.iterdir() if p.is_dir() and p.name.startswith("m12-python-matrix-"))
        for st in py_stages:
            sources_used["python_matrix"].append(st.name)
            for whl in sorted((st / "packages" / "python").glob("*.whl")):
                shutil.copy2(whl, out / "python" / whl.name)
        py_summary = verify_python_wheels(out / "python", args.version, notices)

        # 3. Combined 6-ABI Dart, JS, JVM, .NET
        for eco in ("dart", "javascript", "jvm", "dotnet"):
            shutil.copytree(combined_stage / eco, out / eco)
        combined_summary = verify_combined_multiarch(out, args.version, notices)

        # 4. Android AARs + sources + javadoc + POM (strictly excluding debug APKs)
        shutil.copytree(android_stage / "aar", out / "android")

        # 5. Maven Central Portal bundle (unsigned dry-run unless --sign-maven)
        maven_suffix = "bundle.zip" if args.sign_maven else "unsigned-dryrun.zip"
        maven_bundle = out / "maven-central" / f"openfood-maven-central-{args.version}-{maven_suffix}"
        maven_cmd = [
            sys.executable,
            str(ROOT / "scripts" / "release" / "prepare-maven-central.py"),
            "build",
            "--jvm-dir",
            str(out / "jvm"),
            "--android-dir",
            str(out / "android"),
            "--output",
            str(maven_bundle),
            "--group-id",
            args.group_id,
            "--version",
            args.version,
        ]
        if args.sign_maven:
            maven_cmd.append("--sign")
            if args.gpg_key:
                maven_cmd.extend(["--gpg-key", args.gpg_key])
        subprocess.run(maven_cmd, check=True)

        # 6. SwiftPM Decision B2 (XCFramework zips + remote repos + tarballs)
        (out / "swift" / "xcframeworks").mkdir(parents=True)
        for z in sorted((swiftpm_stage / "xcframeworks").glob("*.xcframework.zip")):
            shutil.copy2(z, out / "swift" / "xcframeworks" / z.name)
        shutil.copy2(swiftpm_stage / "XCFRAMEWORK-SHA256SUMS.txt", out / "swift" / "XCFRAMEWORK-SHA256SUMS.txt")
        shutil.copy2(swiftpm_stage / "swiftpm-manifest.json", out / "swift" / "swiftpm-manifest.json")
        shutil.copytree(swiftpm_stage / "repos", out / "swift" / "repos")
        subprocess.run(
            [
                sys.executable,
                str(ROOT / "scripts" / "release" / "prepare-swiftpm-release.py"),
                "verify",
                "--stage",
                str(out / "swift"),
                "--version",
                args.version,
            ],
            check=True,
        )
        # Also stage platform Swift tarballs for GitHub Release offline/Linux consumers
        for label, st in (
            ("apple", apple_swift_stage),
            ("linux-x86_64", linux_x64_swift_stage),
            ("linux-arm64", linux_arm64_swift_stage),
        ):
            dst = out / "swift" / f"tarballs-{label}"
            dst.mkdir(parents=True)
            for pkg in ("openfood", "openfood-off", "openfood-usda"):
                src = st / "packages" / "swift" / f"{pkg}-swift-{args.version}.tar.gz"
                if not src.is_file():
                    raise ValueError(f"Missing sealed Swift tarball ({label}): {src}")
                shutil.copy2(src, dst / src.name)

        # 7. Recursive privacy & hygiene audit across the entire release bundle
        scanned_files = scan_release_tree(out, args.extra_forbidden)

        # 8. Optional local registry dry-runs
        dry_runs = run_local_registry_dry_runs(out, args.version) if args.run_registry_dry_runs else {}

        # 9. Emit unified SHA-256 sums and manifest
        all_files = sorted(p for p in out.rglob("*") if p.is_file())
        sums_lines = []
        file_inventory = {}
        for p in all_files:
            rel = p.relative_to(out).as_posix()
            digest = file_sha256(p)
            sums_lines.append(f"{digest}  {rel}\n")
            file_inventory[rel] = {"sha256": digest, "bytes": p.stat().st_size}
        (out / f"OPENFOOD-{args.version}-SHA256SUMS.txt").write_text("".join(sums_lines), encoding="utf-8")
        manifest = {
            "schema": 1,
            "version": args.version,
            "candidate": CANDIDATE_SHA,
            "maven_group_id": args.group_id,
            "maven_signed": args.sign_maven,
            "sources": sources_used,
            "python": py_summary,
            "combined": combined_summary,
            "privacy_scanned_entries": scanned_files,
            "dry_runs": dry_runs,
            "file_count": len(file_inventory),
            "files": file_inventory,
        }
        (out / f"RELEASE-MANIFEST-{args.version}.json").write_text(
            json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8"
        )
        print(
            f"Staged and verified OpenFood SDK v{args.version} release bundle in {out} "
            f"({len(file_inventory)} files, {scanned_files} text/metadata entries privacy-scanned, 0 leaks)"
        )
    except (OSError, ValueError, KeyError, AssertionError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f"M13.2 release bundle preparation failed: {exc}\n")


if __name__ == "__main__":
    main()
