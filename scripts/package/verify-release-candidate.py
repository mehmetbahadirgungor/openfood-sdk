#!/usr/bin/env python3
"""Verify the exact artifacts staged by release-candidate workflows."""

from argparse import ArgumentParser
from email.parser import BytesParser
from hashlib import sha256
import json
from pathlib import Path
import plistlib
import re
import tarfile
from xml.etree import ElementTree
from zipfile import BadZipFile, ZipFile


SDK_NAMES = ("openfood", "openfood-off", "openfood-usda")
CARGO_NAMES = (*SDK_NAMES, "openfood-core", "openfood-provider", "openfood-types")
NUGET_NAMES = ("OpenFood", "OpenFood.Off", "OpenFood.Usda")
NOTICE_PATH = Path(__file__).resolve().parents[2] / "THIRD_PARTY_NOTICES.txt"


def field(text, key, delimiter):
    values = [line.split(delimiter, 1)[1].strip().strip('"') for line in text.splitlines()
              if line.startswith(key + delimiter)]
    if len(values) != 1:
        raise ValueError(f"Expected one {key} field, found {len(values)}")
    return values[0]


def tar_bytes(archive, entry):
    with tarfile.open(archive) as package:
        member = package.getmember(entry)
        if not member.isfile():
            raise ValueError(f"{archive.name}: {entry} is not a regular file")
        return package.extractfile(member).read()


def tar_text(archive, entry):
    return tar_bytes(archive, entry).decode("utf-8")


def check(artifact, expected_name, expected_version, actual_name, actual_version):
    if (actual_name, actual_version) != (expected_name, expected_version):
        raise ValueError(f"{artifact.name}: expected {expected_name} {expected_version}, "
                         f"found {actual_name} {actual_version}")


def verify_notice(artifact, expected):
    suffix = "/THIRD_PARTY_NOTICES.txt"
    if artifact.name.endswith((".tar.gz", ".tgz")):
        with tarfile.open(artifact) as archive:
            members = [member for member in archive.getmembers() if member.name.endswith(suffix) and member.isfile()]
            actual = archive.extractfile(members[0]).read() if len(members) == 1 else None
    else:
        with ZipFile(artifact) as archive:
            members = [name for name in archive.namelist() if name.endswith(suffix)]
            actual = archive.read(members[0]) if len(members) == 1 else None
    if actual != expected:
        raise ValueError(f"{artifact.name}: missing or stale third-party notices")


def python_pep440_version(version):
    """Map SemVer 2.0 prerelease versions to canonical PEP 440 wheel versions."""
    match = re.fullmatch(r"([0-9]+\.[0-9]+\.[0-9]+)-(alpha|beta|rc)\.([0-9]+)", version)
    if match:
        base, label, num = match.groups()
        prefix = {"alpha": "a", "beta": "b", "rc": "rc"}[label]
        return f"{base}{prefix}{num}"
    return version


def verify(directory, version, *, native_desktop=False, apple_desktop=False):
    files = []

    def expect(relative):
        path = directory / relative
        if not path.is_file():
            raise ValueError(f"Missing artifact {relative}")
        files.append(path)
        return path

    for name in CARGO_NAMES:
        archive = expect(f"cargo/{name}-{version}.crate")
        manifest = tar_text(archive, f"{name}-{version}/Cargo.toml")
        package = manifest.partition("\n[package]\n")[2].split("\n[", 1)[0]
        check(archive, name, version, field(package, "name", " = "), field(package, "version", " = "))

    for name in SDK_NAMES:
        module = name.replace("-", "_")
        archive = expect(f"dart/{module}-{version}.tar.gz")
        manifest = tar_text(archive, "./pubspec.yaml")
        check(archive, module, version, field(manifest, "name", ":"), field(manifest, "version", ":"))

        archive = expect(f"javascript/{name}-{version}.tgz")
        manifest = json.loads(tar_text(archive, "package/package.json"))
        check(archive, name, version, manifest["name"], manifest["version"])

        py_version = python_pep440_version(version)
        wheels = list((directory / "python").glob(f"{module}-{py_version}-*.whl"))
        if len(wheels) != 1:
            raise ValueError(f"Expected one {name} wheel for {py_version}, found {len(wheels)}")
        archive, = wheels
        files.append(archive)
        with ZipFile(archive) as package:
            metadata = package.read(f"{module}-{py_version}.dist-info/METADATA")
        headers = BytesParser().parsebytes(metadata)
        check(archive, name, py_version, headers["Name"], headers["Version"])

        maven_name = f"{name}-jvm"
        pom = expect(f"jvm/{maven_name}-{version}.pom")
        project = ElementTree.parse(pom)
        check(pom, maven_name, version, project.findtext("./{*}artifactId"), project.findtext("./{*}version"))
        for suffix in ("", "-javadoc", "-sources"):
            archive = expect(f"jvm/{maven_name}-{version}{suffix}.jar")
            with ZipFile(archive) as package:
                headers = BytesParser().parsebytes(package.read("META-INF/MANIFEST.MF"))
            check(archive, maven_name, version, maven_name, headers["Implementation-Version"])

        if apple_desktop:
            archive = expect(f"swift/{name}-swift-{version}.tar.gz")
            module = {
                "openfood": "OpenFoodBridgeFFI",
                "openfood-off": "OpenFoodOffNative",
                "openfood-usda": "OpenFoodUsdaNative",
            }[name]
            manifest = tar_text(archive, f"{name}/Package.swift")
            if f'name: "{name}"' not in manifest:
                raise ValueError(f"{archive.name}: Package.swift missing package name {name}")
            plist = plistlib.loads(tar_bytes(archive, f"{name}/Native/{module}.xcframework/Info.plist"))
            libraries = plist.get("AvailableLibraries", [])
            slices = {
                (
                    entry.get("SupportedPlatform"),
                    entry.get("SupportedPlatformVariant", ""),
                    tuple(sorted(entry.get("SupportedArchitectures", ()))),
                )
                for entry in libraries
            }
            expected_slices = {
                ("macos", "", ("arm64", "x86_64")),
                ("ios", "", ("arm64",)),
                ("ios", "simulator", ("arm64", "x86_64")),
            }
            if slices != expected_slices:
                raise ValueError(f"{archive.name}: unexpected XCFramework slices: {sorted(slices)}")
        elif not native_desktop:
            archive = expect(f"swift/{name}-swift-{version}.tar.gz")
            pkgconfig_name = "openfood-swift-" + ("core" if name == "openfood" else name.removeprefix("openfood-"))
            pkgconfig = tar_text(archive, f"{name}/Native/lib/pkgconfig/{pkgconfig_name}.pc")
            check(archive, pkgconfig_name, version, field(pkgconfig, "Name", ":"), field(pkgconfig, "Version", ":"))

    for name in NUGET_NAMES:
        archive = expect(f"dotnet/{name}.{version}.nupkg")
        with ZipFile(archive) as package:
            manifest = ElementTree.fromstring(package.read(f"{name}.nuspec"))
        check(archive, name, version, manifest.findtext("./{*}metadata/{*}id"),
              manifest.findtext("./{*}metadata/{*}version"))

    unexpected = set(path for path in directory.rglob("*") if path.is_file()) - set(files)
    checksums = directory / "SHA256SUMS.txt"
    unexpected.discard(checksums)
    if unexpected:
        raise ValueError("Unexpected artifacts: " + ", ".join(str(p.relative_to(directory)) for p in sorted(unexpected)))
    notices = NOTICE_PATH.read_bytes()
    for artifact in files:
        # Cargo archives contain SDK source, and POMs contain only dependency metadata.
        if artifact.suffix not in (".crate", ".pom"):
            verify_notice(artifact, notices)
    return sorted(files)


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("version")
    parser.add_argument("directory", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--native-desktop", action="store_true",
                      help="verify the six ecosystems staged by the Windows and Linux ARM64 batch")
    mode.add_argument("--apple-desktop", action="store_true",
                      help="verify all seven ecosystems with Apple XCFramework Swift archives")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(?:[-+][0-9A-Za-z.+-]+)?", args.version):
        parser.error("expected a semantic version")
    try:
        files = verify(args.directory, args.version, native_desktop=args.native_desktop,
                       apple_desktop=args.apple_desktop)
        with (args.directory / "SHA256SUMS.txt").open("w", encoding="utf-8", newline="\n") as output:
            for artifact in files:
                with artifact.open("rb") as stream:
                    digest = sha256()
                    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                        digest.update(chunk)
                output.write(f"{digest.hexdigest()}  {artifact.relative_to(args.directory).as_posix()}\n")
    except (ValueError, OSError, KeyError, BadZipFile, tarfile.TarError, ElementTree.ParseError) as error:
        parser.exit(1, f"Release candidate verification failed: {error}\n")
    print(f"Verified {len(files)} release candidate {args.version} artifacts")


if __name__ == "__main__":
    main()
