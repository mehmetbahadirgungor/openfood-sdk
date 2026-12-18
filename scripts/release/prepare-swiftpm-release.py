#!/usr/bin/env python3
"""Prepare and verify Decision B2 full remote SwiftPM distribution artifacts.

Produces deterministic, symlink-preserving .xcframework.zip archives for GitHub
Releases plus three independent remote-URL SwiftPM distribution package trees
(openfood-swift, openfood-off-swift, openfood-usda-swift) from sealed Apple
SwiftPM tarballs without modifying the accepted production candidate.
"""

from __future__ import annotations

import argparse
from hashlib import sha256
import json
import os
from pathlib import Path, PurePosixPath
import shutil
import stat
import sys
import tarfile
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[2]
FIXED_ZIP_TIME = (2026, 1, 1, 0, 0, 0)
DEFAULT_VERSION = "0.1.0"
DEFAULT_RELEASE_BASE = "https://github.com/mehmetbahadirgungor/openfood-sdk/releases/download/v0.1.0"
DEFAULT_REPO_BASE = "https://github.com/mehmetbahadirgungor"

PACKAGES = (
    {
        "source_name": "openfood",
        "repo_name": "openfood-swift",
        "product": "OpenFood",
        "target": "OpenFood",
        "xcframework": "OpenFoodBridgeFFI",
        "pkg_config": "openfood-swift-core",
        "is_core": True,
    },
    {
        "source_name": "openfood-off",
        "repo_name": "openfood-off-swift",
        "product": "OpenFoodOff",
        "target": "OpenFoodOff",
        "xcframework": "OpenFoodOffNative",
        "pkg_config": "openfood-swift-off",
        "is_core": False,
    },
    {
        "source_name": "openfood-usda",
        "repo_name": "openfood-usda-swift",
        "product": "OpenFoodUsda",
        "target": "OpenFoodUsda",
        "xcframework": "OpenFoodUsdaNative",
        "pkg_config": "openfood-swift-usda",
        "is_core": False,
    },
)


def file_sha256(path: Path) -> str:
    digest = sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def safe_extract_tar_gz(archive: Path, dest: Path) -> None:
    """Extract a sealed tar.gz preserving internal relative symlinks safely."""
    dest_resolved = dest.resolve()
    with tarfile.open(archive, "r:gz") as tf:
        for member in tf.getmembers():
            rel = PurePosixPath(member.name)
            if rel.is_absolute() or ".." in rel.parts:
                raise ValueError(f"Unsafe tar member path in {archive.name}: {member.name}")
            target = (dest / Path(*rel.parts)).resolve(strict=False)
            if not target.is_relative_to(dest_resolved):
                raise ValueError(f"Escaping tar member path in {archive.name}: {member.name}")
            if member.issym():
                link = PurePosixPath(member.linkname)
                if link.is_absolute():
                    raise ValueError(f"Absolute symlink in {archive.name}: {member.name} -> {member.linkname}")
                resolved_link = (target.parent / Path(*link.parts)).resolve(strict=False)
                if not resolved_link.is_relative_to(dest_resolved):
                    raise ValueError(f"Escaping symlink in {archive.name}: {member.name} -> {member.linkname}")
                target.parent.mkdir(parents=True, exist_ok=True)
                if target.exists() or target.is_symlink():
                    target.unlink()
                os.symlink(member.linkname, target)
            elif member.isdir():
                target.mkdir(parents=True, exist_ok=True)
            elif member.isfile():
                target.parent.mkdir(parents=True, exist_ok=True)
                extracted = tf.extractfile(member)
                if extracted is None:
                    raise ValueError(f"Could not read tar member {member.name}")
                with extracted, target.open("wb") as out:
                    shutil.copyfileobj(extracted, out)
                os.chmod(target, stat.S_IMODE(member.mode) or 0o644)
            else:
                raise ValueError(f"Unsupported tar member type in {archive.name}: {member.name}")


def zip_xcframework(xcframework_dir: Path, output_zip: Path) -> None:
    """Create a deterministic, symlink-preserving .xcframework.zip archive."""
    if not xcframework_dir.is_dir():
        raise ValueError(f"Missing XCFramework directory: {xcframework_dir}")
    root_name = xcframework_dir.name
    output_zip.parent.mkdir(parents=True, exist_ok=True)

    entries: list[tuple[str, Path]] = []
    for dirpath, dirnames, filenames in os.walk(xcframework_dir, followlinks=False):
        dirnames.sort()
        filenames.sort()
        current = Path(dirpath)
        rel_dir = current.relative_to(xcframework_dir)
        arc_dir = (PurePosixPath(root_name) / PurePosixPath(*rel_dir.parts)).as_posix() + "/"
        entries.append((arc_dir, current))
        # Preserve symlinked subdirectories (e.g. macOS .framework/Headers -> Versions/Current/Headers)
        kept_dirs: list[str] = []
        for d in dirnames:
            child = current / d
            if child.is_symlink():
                arc_link = (PurePosixPath(root_name) / PurePosixPath(*child.relative_to(xcframework_dir).parts)).as_posix()
                entries.append((arc_link, child))
            else:
                kept_dirs.append(d)
        dirnames[:] = kept_dirs
        for f in filenames:
            child = current / f
            arc_file = (PurePosixPath(root_name) / PurePosixPath(*child.relative_to(xcframework_dir).parts)).as_posix()
            entries.append((arc_file, child))

    entries.sort(key=lambda item: item[0])

    with zipfile.ZipFile(output_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for arcname, path in entries:
            if path.is_symlink():
                info = zipfile.ZipInfo(arcname, date_time=FIXED_ZIP_TIME)
                info.create_system = 3  # Unix
                info.external_attr = (stat.S_IFLNK | 0o777) << 16
                zf.writestr(info, os.readlink(path).encode("utf-8"))
            elif path.is_dir():
                info = zipfile.ZipInfo(arcname, date_time=FIXED_ZIP_TIME)
                info.create_system = 3
                info.external_attr = (stat.S_IFDIR | 0o755) << 16
                zf.writestr(info, b"")
            else:
                mode = 0o755 if (path.stat().st_mode & 0o111) else 0o644
                info = zipfile.ZipInfo(arcname, date_time=FIXED_ZIP_TIME)
                info.create_system = 3
                info.external_attr = (stat.S_IFREG | mode) << 16
                info.compress_type = zipfile.ZIP_DEFLATED
                zf.writestr(info, path.read_bytes())


def render_package_swift(pkg: dict, url: str, checksum: str, version: str, repo_base: str) -> str:
    if pkg["is_core"]:
        return (
            "// swift-tools-version: 6.0\n"
            "import PackageDescription\n"
            "\n"
            "#if os(macOS)\n"
            "let native = Target.binaryTarget(\n"
            f'    name: "{pkg["xcframework"]}",\n'
            f'    url: "{url}",\n'
            f'    checksum: "{checksum}"\n'
            ")\n"
            'let linker: [LinkerSetting] = [.linkedFramework("Security"), .linkedFramework("CoreFoundation")]\n'
            "#else\n"
            f'let native = Target.systemLibrary(name: "{pkg["xcframework"]}", pkgConfig: "{pkg["pkg_config"]}")\n'
            "let linker: [LinkerSetting] = []\n"
            "#endif\n"
            "\n"
            "let package = Package(\n"
            f'    name: "{pkg["repo_name"]}",\n'
            "    platforms: [.macOS(.v13), .iOS(.v16)],\n"
            f'    products: [.library(name: "{pkg["product"]}", targets: ["{pkg["target"]}"])],\n'
            "    targets: [\n"
            "        native,\n"
            f'        .target(name: "OpenFoodBridge", dependencies: ["{pkg["xcframework"]}"], linkerSettings: linker),\n'
            f'        .target(name: "{pkg["target"]}", dependencies: ["OpenFoodBridge"]),\n'
            "    ]\n"
            ")\n"
        )
    core_repo_url = f"{repo_base.rstrip('/')}/openfood-swift.git"
    return (
        "// swift-tools-version: 6.0\n"
        "import PackageDescription\n"
        "\n"
        "#if os(macOS)\n"
        "let native = Target.binaryTarget(\n"
        f'    name: "{pkg["xcframework"]}",\n'
        f'    url: "{url}",\n'
        f'    checksum: "{checksum}"\n'
        ")\n"
        "#else\n"
        f'let native = Target.systemLibrary(name: "{pkg["xcframework"]}", pkgConfig: "{pkg["pkg_config"]}")\n'
        "#endif\n"
        "\n"
        "let package = Package(\n"
        f'    name: "{pkg["repo_name"]}",\n'
        "    platforms: [.macOS(.v13), .iOS(.v16)],\n"
        f'    products: [.library(name: "{pkg["product"]}", targets: ["{pkg["target"]}"])],\n'
        f'    dependencies: [.package(url: "{core_repo_url}", from: "{version}")],\n'
        "    targets: [\n"
        "        native,\n"
        "        .target(\n"
        f'            name: "{pkg["target"]}",\n'
        "            dependencies: [\n"
        f'                "{pkg["xcframework"]}",\n'
        '                .product(name: "OpenFood", package: "openfood-swift"),\n'
        "            ]\n"
        "        ),\n"
        "    ]\n"
        ")\n"
    )


def render_readme(pkg: dict, version: str, repo_base: str) -> str:
    repo_url = f"{repo_base.rstrip('/')}/{pkg['repo_name']}.git"
    dep_lines = [f'    .package(url: "{repo_url}", from: "{version}")']
    prod_lines = [f'    .product(name: "{pkg["product"]}", package: "{pkg["repo_name"]}")']
    if not pkg["is_core"]:
        core_url = f"{repo_base.rstrip('/')}/openfood-swift.git"
        dep_lines.insert(0, f'    .package(url: "{core_url}", from: "{version}"),')
        prod_lines.insert(0, '    .product(name: "OpenFood", package: "openfood-swift"),')
    return (
        f"# {pkg['repo_name']}\n\n"
        f"Swift Package Manager remote distribution repository for `{pkg['product']}` (`v{version}`) from "
        "[openfood-sdk](https://github.com/mehmetbahadirgungor/openfood-sdk).\n\n"
        "## Installation (Apple platforms: macOS 13+ and iOS 16+)\n\n"
        "```swift\n"
        "dependencies: [\n"
        + "\n".join(dep_lines)
        + "\n]\n"
        "```\n\n"
        "Add the product to your target dependencies:\n\n"
        "```swift\n"
        "dependencies: [\n"
        + "\n".join(prod_lines)
        + "\n]\n"
        "```\n\n"
        "On Linux, install the Linux SwiftPM release archive (`"
        f"{pkg['source_name']}-swift-{version}.tar.gz`) with `PKG_CONFIG_PATH` configured as documented in "
        "[openfood-sdk](https://github.com/mehmetbahadirgungor/openfood-sdk).\n\n"
        "## License\n\n"
        "Dual-licensed under MIT (`LICENSE-MIT`) or Apache-2.0 (`LICENSE-APACHE`). "
        "Third-party dependency notices are included in `THIRD_PARTY_NOTICES.txt`.\n"
    )


def build(args: argparse.Namespace) -> None:
    archive_dir: Path = args.swift_archive_dir.resolve()
    output: Path = args.output.resolve()
    if output.exists():
        raise ValueError(f"Output directory already exists: {output}")
    output.mkdir(parents=True)
    xcf_out = output / "xcframeworks"
    repos_out = output / "repos"
    xcf_out.mkdir()
    repos_out.mkdir()

    manifest = {
        "schema": 1,
        "version": args.version,
        "release_base_url": args.release_base_url.rstrip("/"),
        "repo_base_url": args.repo_base_url.rstrip("/"),
        "packages": {},
    }
    checksum_lines: list[str] = []

    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        for pkg in PACKAGES:
            tar_name = f"{pkg['source_name']}-swift-{args.version}.tar.gz"
            tar_path = archive_dir / tar_name
            if not tar_path.is_file():
                raise ValueError(f"Missing sealed Swift tarball: {tar_path}")
            extract_dir = tmp / pkg["source_name"]
            safe_extract_tar_gz(tar_path, extract_dir)
            pkg_root = extract_dir / pkg["source_name"]

            xcf_src = pkg_root / "Native" / f"{pkg['xcframework']}.xcframework"
            zip_name = f"{pkg['xcframework']}-{args.version}.xcframework.zip"
            zip_path = xcf_out / zip_name
            zip_xcframework(xcf_src, zip_path)
            zip_digest = file_sha256(zip_path)
            checksum_lines.append(f"{zip_digest}  {zip_name}\n")

            binary_url = f"{args.release_base_url.rstrip('/')}/{zip_name}"
            repo_dir = repos_out / pkg["repo_name"]
            repo_dir.mkdir(parents=True)
            shutil.copytree(pkg_root / "Sources", repo_dir / "Sources", symlinks=False)
            for doc in ("LICENSE-MIT", "LICENSE-APACHE", "THIRD_PARTY_NOTICES.txt"):
                shutil.copy2(pkg_root / doc, repo_dir / doc)
            (repo_dir / "Package.swift").write_text(
                render_package_swift(pkg, binary_url, zip_digest, args.version, args.repo_base_url),
                encoding="utf-8",
            )
            (repo_dir / "README.md").write_text(
                render_readme(pkg, args.version, args.repo_base_url),
                encoding="utf-8",
            )

            manifest["packages"][pkg["repo_name"]] = {
                "source_tarball": tar_name,
                "source_tarball_sha256": file_sha256(tar_path),
                "product": pkg["product"],
                "xcframework": pkg["xcframework"],
                "xcframework_zip": zip_name,
                "xcframework_zip_sha256": zip_digest,
                "xcframework_zip_bytes": zip_path.stat().st_size,
                "binary_target_url": binary_url,
                "repo_url": f"{args.repo_base_url.rstrip('/')}/{pkg['repo_name']}.git",
            }

    (output / "XCFRAMEWORK-SHA256SUMS.txt").write_text("".join(sorted(checksum_lines)), encoding="utf-8")
    (output / "swiftpm-manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    verify_stage(output, args.version)
    print(f"Prepared and verified Decision B2 remote SwiftPM distribution in {output}")


def verify_stage(stage: Path, expected_version: str) -> None:
    manifest_path = stage / "swiftpm-manifest.json"
    sums_path = stage / "XCFRAMEWORK-SHA256SUMS.txt"
    if not manifest_path.is_file() or not sums_path.is_file():
        raise ValueError(f"Missing SwiftPM manifest or checksum file in {stage}")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    if manifest.get("version") != expected_version:
        raise ValueError(f"Unexpected version in manifest: {manifest.get('version')}")

    expected_sums = {}
    for line in sums_path.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        digest, name = line.split("  ", 1)
        expected_sums[name] = digest

    notices = (ROOT / "THIRD_PARTY_NOTICES.txt").read_bytes()
    for pkg in PACKAGES:
        meta = manifest["packages"][pkg["repo_name"]]
        zip_name = f"{pkg['xcframework']}-{expected_version}.xcframework.zip"
        zip_path = stage / "xcframeworks" / zip_name
        actual_digest = file_sha256(zip_path)
        if actual_digest != meta["xcframework_zip_sha256"] or expected_sums.get(zip_name) != actual_digest:
            raise ValueError(f"Checksum mismatch for {zip_name}")

        with zipfile.ZipFile(zip_path, "r") as zf:
            if zf.testzip() is not None:
                raise ValueError(f"Corrupt ZIP archive: {zip_name}")
            infos = {info.filename: info for info in zf.infolist()}
            root_prefix = f"{pkg['xcframework']}.xcframework/"
            if f"{root_prefix}Info.plist" not in infos:
                raise ValueError(f"Missing Info.plist in {zip_name}")
            if not pkg["is_core"]:
                fw = f"{root_prefix}macos-arm64_x86_64/{pkg['xcframework']}.framework"
                for link_rel in ("Versions/Current", "Headers", "Modules", "Resources", pkg["xcframework"]):
                    key = f"{fw}/{link_rel}"
                    info = infos.get(key)
                    if info is None or not stat.S_ISLNK(info.external_attr >> 16):
                        raise ValueError(f"Missing macOS framework symlink {key} in {zip_name}")

        repo_dir = stage / "repos" / pkg["repo_name"]
        pkg_swift = (repo_dir / "Package.swift").read_text(encoding="utf-8")
        if meta["binary_target_url"] not in pkg_swift or actual_digest not in pkg_swift:
            raise ValueError(f"Package.swift missing exact remote URL or checksum in {pkg['repo_name']}")
        if not pkg["is_core"] and '.product(name: "OpenFood", package: "openfood-swift")' not in pkg_swift:
            raise ValueError(f"Provider Package.swift missing openfood-swift dependency identity: {pkg['repo_name']}")
        if pkg["is_core"] and not (repo_dir / "Sources" / "OpenFoodBridge" / "OpenFoodBridge.swift").is_file():
            raise ValueError("Missing generated Sources/OpenFoodBridge/OpenFoodBridge.swift in openfood-swift")
        if (repo_dir / "THIRD_PARTY_NOTICES.txt").read_bytes() != notices:
            raise ValueError(f"THIRD_PARTY_NOTICES.txt mismatch in {pkg['repo_name']}")
        for path in repo_dir.rglob("*"):
            if path.is_symlink():
                raise ValueError(f"Unexpected symlink in remote SwiftPM repo tree: {path}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    p_build = sub.add_parser("build")
    p_build.add_argument(
        "--swift-archive-dir",
        type=Path,
        default=ROOT / "m12-evidence-archive/sealed/m12-macos-arm64-49505385199/packages/swift",
    )
    p_build.add_argument("--output", type=Path, required=True)
    p_build.add_argument("--version", default=DEFAULT_VERSION)
    p_build.add_argument("--release-base-url", default=DEFAULT_RELEASE_BASE)
    p_build.add_argument("--repo-base-url", default=DEFAULT_REPO_BASE)

    p_verify = sub.add_parser("verify")
    p_verify.add_argument("--stage", type=Path, required=True)
    p_verify.add_argument("--version", default=DEFAULT_VERSION)

    args = parser.parse_args()
    try:
        if args.command == "build":
            build(args)
        else:
            verify_stage(args.stage.resolve(), args.version)
            print(f"Verified Decision B2 remote SwiftPM distribution in {args.stage}")
    except (OSError, ValueError, KeyError) as exc:
        parser.exit(1, f"SwiftPM release preparation failed: {exc}\n")


if __name__ == "__main__":
    main()
