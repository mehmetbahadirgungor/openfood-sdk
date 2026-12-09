#!/usr/bin/env python3
"""Regression checks using a locally staged Linux release candidate."""

from argparse import ArgumentParser
from io import BytesIO
from pathlib import Path
import subprocess
import tarfile
from tempfile import TemporaryDirectory


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("version")
    parser.add_argument("stage", type=Path)
    args = parser.parse_args()
    verifier = Path(__file__).resolve().parents[1] / "package" / "verify-release-candidate.py"

    def verify(directory, expected_error=None, *flags):
        run = subprocess.run(["python3", str(verifier), args.version, str(directory), *flags], capture_output=True, text=True)
        if expected_error is None:
            run.check_returncode()
            return
        if run.returncode != 1 or expected_error not in run.stderr:
            raise RuntimeError(f"Expected {expected_error!r}, got exit {run.returncode}\n{run.stderr}")

    verify(args.stage)
    checksums = (args.stage / "SHA256SUMS.txt").read_text(encoding="utf-8").splitlines()
    if len(checksums) != 33 or sum("  cargo/" in line for line in checksums) != 6:
        raise RuntimeError("Expected exactly 33 artifact checksums, including six Cargo packages")

    with TemporaryDirectory() as temporary:
        stage = Path(temporary)
        for upstream in args.stage.resolve().glob("*/*"):
            local = stage / upstream.relative_to(args.stage.resolve())
            local.parent.mkdir(parents=True, exist_ok=True)
            local.symlink_to(upstream)

        rust = stage / "cargo" / f"openfood-{args.version}.crate"
        moved = rust.with_suffix(".missing")
        rust.rename(moved)
        verify(stage, "Missing artifact cargo/openfood-")
        moved.rename(rust)

        swift = stage / "swift" / f"openfood-swift-{args.version}.tar.gz"
        moved = swift.with_name("openfood-swift-99.9.9.tar.gz")
        swift.rename(moved)
        verify(stage, "Missing artifact swift/openfood-swift-")
        moved.unlink()

        def package_swift(version):
            pkgconfig = f"Name: openfood-swift-core\nVersion: {version}\n".encode()
            with tarfile.open(swift, "w:gz") as archive:
                member = tarfile.TarInfo("openfood/Native/lib/pkgconfig/openfood-swift-core.pc")
                member.size = len(pkgconfig)
                archive.addfile(member, BytesIO(pkgconfig))

        package_swift("99.9.9")
        verify(stage, "found openfood-swift-core 99.9.9")
        package_swift(args.version)
        verify(stage, "missing or stale third-party notices")

        for archive in (stage / "swift").glob("*.tar.gz"):
            archive.unlink()
        verify(stage, "Missing artifact swift/")
        verify(stage, None, "--native-desktop")
        native_checksums = (stage / "SHA256SUMS.txt").read_text(encoding="utf-8").splitlines()
        if len(native_checksums) != 30 or any("  swift/" in line for line in native_checksums):
            raise RuntimeError("Expected 30 native desktop artifact checksums")

    print("Release candidate checksum and version regressions passed.")


if __name__ == "__main__":
    main()
