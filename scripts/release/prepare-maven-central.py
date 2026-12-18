#!/usr/bin/env python3
"""Assemble and verify Sonatype Central Portal deployment bundles for JVM & Android.

Validates all Central Portal POM requirements for groupId
io.github.mehmetbahadirgungor, generates .md5 and .sha1 checksums, optionally
creates detached GPG .asc signatures, and builds a deterministic bundle ZIP.
"""

from __future__ import annotations

import argparse
from hashlib import md5, sha1, sha256
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parents[2]
FIXED_ZIP_TIME = (2026, 1, 1, 0, 0, 0)
DEFAULT_GROUP_ID = "io.github.mehmetbahadirgungor"
DEFAULT_VERSION = "0.1.0"

ARTIFACTS = (
    ("jvm", "openfood", "openfood-jvm", "jar", True),
    ("jvm", "openfood-off", "openfood-off-jvm", "jar", False),
    ("jvm", "openfood-usda", "openfood-usda-jvm", "jar", False),
    ("android", "openfood", "openfood-android", "aar", True),
    ("android", "openfood-off", "openfood-off-android", "aar", False),
    ("android", "openfood-usda", "openfood-usda-android", "aar", False),
)


def validate_pom(
    pom_path: Path,
    expected_group: str,
    expected_artifact: str,
    expected_version: str,
    expected_packaging: str,
    is_core: bool,
    platform: str,
) -> None:
    tree = ET.parse(pom_path)
    root = tree.getroot()
    checks = {
        "modelVersion": "4.0.0",
        "groupId": expected_group,
        "artifactId": expected_artifact,
        "version": expected_version,
        "packaging": expected_packaging,
    }
    for tag, expected in checks.items():
        actual = (root.findtext(f"{{*}}{tag}") or "").strip()
        if actual != expected:
            raise ValueError(f"{pom_path.name}: expected <{tag}>{expected}</{tag}>, got {actual!r}")

    for req in ("name", "description", "url"):
        if not (root.findtext(f"{{*}}{req}") or "").strip():
            raise ValueError(f"{pom_path.name}: missing required <{req}>")

    licenses = root.findall(".//{*}licenses/{*}license")
    license_names = {(lic.findtext("{*}name") or "").strip() for lic in licenses}
    if not {"MIT", "Apache-2.0"}.issubset(license_names):
        raise ValueError(f"{pom_path.name}: expected MIT and Apache-2.0 licenses, got {license_names}")
    for lic in licenses:
        if not (lic.findtext("{*}url") or "").strip():
            raise ValueError(f"{pom_path.name}: license missing <url>")

    developers = root.findall(".//{*}developers/{*}developer")
    if not developers:
        raise ValueError(f"{pom_path.name}: missing <developers>")
    for dev in developers:
        if not (dev.findtext("{*}id") or "").strip() or not (dev.findtext("{*}name") or "").strip():
            raise ValueError(f"{pom_path.name}: developer missing <id> or <name>")

    scm = root.find("{*}scm")
    if scm is None:
        raise ValueError(f"{pom_path.name}: missing <scm>")
    for tag in ("url", "connection", "developerConnection"):
        if not (scm.findtext(f"{{*}}{tag}") or "").strip():
            raise ValueError(f"{pom_path.name}: <scm> missing required <{tag}>")

    if not is_core:
        core_artifact = f"openfood-{platform}"
        deps = [
            (
                (d.findtext("{*}groupId") or "").strip(),
                (d.findtext("{*}artifactId") or "").strip(),
                (d.findtext("{*}version") or "").strip(),
            )
            for d in root.findall(".//{*}dependencies/{*}dependency")
        ]
        if (expected_group, core_artifact, expected_version) not in deps:
            raise ValueError(f"{pom_path.name}: missing core dependency {expected_group}:{core_artifact}:{expected_version}")


def validate_archive_notices(archive_path: Path, package_name: str, is_aar: bool, notices: bytes) -> None:
    with zipfile.ZipFile(archive_path, "r") as zf:
        if zf.testzip() is not None:
            raise ValueError(f"Corrupt archive: {archive_path.name}")
        if is_aar:
            import io

            with zipfile.ZipFile(io.BytesIO(zf.read("classes.jar")), "r") as classes:
                inner_names = set(classes.namelist())
                for req in ("LICENSE-MIT", "LICENSE-APACHE", "THIRD_PARTY_NOTICES.txt"):
                    if f"META-INF/{package_name}/{req}" not in inner_names:
                        raise ValueError(f"{archive_path.name}: classes.jar missing META-INF/{package_name}/{req}")
                if classes.read(f"META-INF/{package_name}/THIRD_PARTY_NOTICES.txt") != notices:
                    raise ValueError(f"{archive_path.name}: THIRD_PARTY_NOTICES.txt mismatch")
        else:
            names = set(zf.namelist())
            for req in ("LICENSE-MIT", "LICENSE-APACHE", "THIRD_PARTY_NOTICES.txt"):
                if f"META-INF/{package_name}/{req}" not in names:
                    raise ValueError(f"{archive_path.name}: missing META-INF/{package_name}/{req}")
            if zf.read(f"META-INF/{package_name}/THIRD_PARTY_NOTICES.txt") != notices:
                raise ValueError(f"{archive_path.name}: THIRD_PARTY_NOTICES.txt mismatch")


def sign_file(path: Path, gpg_key: str | None) -> Path:
    asc = Path(f"{path}.asc")
    cmd = ["gpg", "--batch", "--yes", "--armor", "--detach-sign"]
    passphrase = os.environ.get("MAVEN_GPG_PASSPHRASE")
    if passphrase:
        cmd.extend(["--pinentry-mode", "loopback", "--passphrase-fd", "0"])
    if gpg_key:
        cmd.extend(["--local-user", gpg_key])
    cmd.extend(["--output", str(asc), str(path)])
    subprocess.run(cmd, input=passphrase.encode("utf-8") if passphrase else None, check=True)
    return asc


def build_bundle(args: argparse.Namespace) -> None:
    notices = (ROOT / "THIRD_PARTY_NOTICES.txt").read_bytes()
    group_path = Path(*args.group_id.split("."))
    output_zip: Path = args.output.resolve()
    output_zip.parent.mkdir(parents=True, exist_ok=True)
    if output_zip.exists() and not args.overwrite:
        raise ValueError(f"Output bundle already exists: {output_zip}")

    with tempfile.TemporaryDirectory() as td:
        stage = Path(td)
        for platform, pkg_name, artifact_id, packaging, is_core in ARTIFACTS:
            src_dir = args.jvm_dir if platform == "jvm" else args.android_dir
            stem = f"{artifact_id}-{args.version}"
            pom_src = src_dir / f"{stem}.pom"
            main_src = src_dir / f"{stem}.{packaging}"
            sources_src = src_dir / f"{stem}-sources.jar"
            javadoc_src = src_dir / f"{stem}-javadoc.jar"

            for req_file in (pom_src, main_src, sources_src, javadoc_src):
                if not req_file.is_file():
                    raise ValueError(f"Missing required Maven Central artifact: {req_file}")

            validate_pom(pom_src, args.group_id, artifact_id, args.version, packaging, is_core, platform)
            validate_archive_notices(main_src, pkg_name, packaging == "aar", notices)
            validate_archive_notices(sources_src, pkg_name, False, notices)
            validate_archive_notices(javadoc_src, pkg_name, False, notices)

            dest_dir = stage / group_path / artifact_id / args.version
            dest_dir.mkdir(parents=True, exist_ok=True)
            for src in (pom_src, main_src, sources_src, javadoc_src):
                dst = dest_dir / src.name
                shutil.copy2(src, dst)
                data = dst.read_bytes()
                (dest_dir / f"{src.name}.md5").write_text(md5(data).hexdigest(), encoding="ascii")
                (dest_dir / f"{src.name}.sha1").write_text(sha1(data).hexdigest(), encoding="ascii")
                if args.sign:
                    sign_file(dst, args.gpg_key)

        files = sorted(p for p in stage.rglob("*") if p.is_file())
        with zipfile.ZipFile(output_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
            for path in files:
                rel = path.relative_to(stage).as_posix()
                info = zipfile.ZipInfo(rel, date_time=FIXED_ZIP_TIME)
                info.create_system = 3
                info.external_attr = (0o100644) << 16
                info.compress_type = zipfile.ZIP_DEFLATED
                zf.writestr(info, path.read_bytes())

    verify_bundle(output_zip, args.group_id, args.version, require_signatures=args.sign)
    digest = sha256(output_zip.read_bytes()).hexdigest()
    mode = "SIGNED" if args.sign else "UNSIGNED DRY-RUN"
    print(f"Built {mode} Maven Central bundle ({len(ARTIFACTS)} artifacts): {output_zip} (sha256={digest})")


def verify_bundle(bundle_zip: Path, expected_group: str, expected_version: str, require_signatures: bool) -> None:
    group_prefix = "/".join(expected_group.split("."))
    with zipfile.ZipFile(bundle_zip, "r") as zf:
        if zf.testzip() is not None:
            raise ValueError(f"Corrupt bundle ZIP: {bundle_zip}")
        names = set(zf.namelist())
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            for platform, _pkg_name, artifact_id, packaging, is_core in ARTIFACTS:
                base = f"{group_prefix}/{artifact_id}/{expected_version}/{artifact_id}-{expected_version}"
                required_bases = [f"{base}.pom", f"{base}.{packaging}", f"{base}-sources.jar", f"{base}-javadoc.jar"]
                for rel in required_bases:
                    if rel not in names:
                        raise ValueError(f"Bundle missing {rel}")
                    payload = zf.read(rel)
                    if zf.read(f"{rel}.md5").decode("ascii").strip() != md5(payload).hexdigest():
                        raise ValueError(f"MD5 mismatch for {rel}")
                    if zf.read(f"{rel}.sha1").decode("ascii").strip() != sha1(payload).hexdigest():
                        raise ValueError(f"SHA1 mismatch for {rel}")
                    if require_signatures:
                        if f"{rel}.asc" not in names:
                            raise ValueError(f"Bundle missing GPG signature {rel}.asc")
                        sig_text = zf.read(f"{rel}.asc").decode("utf-8")
                        if "-----BEGIN PGP SIGNATURE-----" not in sig_text:
                            raise ValueError(f"Malformed GPG signature {rel}.asc")
                pom_tmp = tmp / f"{artifact_id}.pom"
                pom_tmp.write_bytes(zf.read(f"{base}.pom"))
                validate_pom(pom_tmp, expected_group, artifact_id, expected_version, packaging, is_core, platform)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    p_build = sub.add_parser("build")
    p_build.add_argument("--jvm-dir", type=Path, required=True)
    p_build.add_argument("--android-dir", type=Path, required=True)
    p_build.add_argument("--output", type=Path, required=True)
    p_build.add_argument("--group-id", default=DEFAULT_GROUP_ID)
    p_build.add_argument("--version", default=DEFAULT_VERSION)
    p_build.add_argument("--sign", action="store_true")
    p_build.add_argument("--gpg-key", default=None)
    p_build.add_argument("--overwrite", action="store_true")

    p_verify = sub.add_parser("verify")
    p_verify.add_argument("--bundle", type=Path, required=True)
    p_verify.add_argument("--group-id", default=DEFAULT_GROUP_ID)
    p_verify.add_argument("--version", default=DEFAULT_VERSION)
    p_verify.add_argument("--require-signatures", action="store_true")

    args = parser.parse_args()
    try:
        if args.command == "build":
            build_bundle(args)
        else:
            verify_bundle(args.bundle.resolve(), args.group_id, args.version, args.require_signatures)
            print(f"Verified Maven Central bundle: {args.bundle}")
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f"Maven Central bundle check failed: {exc}\n")


if __name__ == "__main__":
    main()
