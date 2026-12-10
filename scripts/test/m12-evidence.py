#!/usr/bin/env python3
"""Record and verify the exact files and revisions in a private M12 evidence stage."""

import argparse
import hashlib
import json
from pathlib import Path
import platform
import re
import subprocess


ROOT = Path(__file__).resolve().parents[2]
CHECKSUMS = "M12-SHA256SUMS"
PROVENANCE = "M12-PROVENANCE.json"
PRODUCTION_PATHS = (
    "Cargo.toml", "Cargo.lock", "rust-toolchain.toml", "LICENSE-APACHE", "LICENSE-MIT",
    "THIRD_PARTY_NOTICES.txt", "crates", "bindings", "packages",
    ":(exclude,glob)packages/**/tests/**",
)


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


def inventory(stage):
    files = {}
    for path in sorted(stage.rglob("*")):
        name = path.relative_to(stage).as_posix()
        if any(ord(char) < 32 for char in name) or "\\" in name:
            raise ValueError("Unsafe evidence filename")
        if path.is_symlink() or not (path.is_file() or path.is_dir()):
            raise ValueError(f"Evidence stage requires regular files and directories: {name}")
        if path.is_file() and name not in (CHECKSUMS, PROVENANCE):
            files[name] = {"sha256": digest(path), "bytes": path.stat().st_size}
    if not files:
        raise ValueError("The evidence stage contains no payload files")
    return files


def checksum_bytes(files):
    return "".join(f"{files[name]['sha256']}  {name}\n" for name in sorted(files)).encode("utf-8")


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def sha(value):
    if not re.fullmatch(r"[0-9a-f]{40}", value):
        raise argparse.ArgumentTypeError("Provide a full, lowercase Git commit SHA")
    return value


def label(value):
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9 _.:+=()\-]{0,119}", value):
        raise argparse.ArgumentTypeError("Use an unqualified public label or tool name and version")
    return value


def check_candidate(candidate, revision):
    subprocess.run(["git", "merge-base", "--is-ancestor", candidate, revision], cwd=ROOT, check=True)
    change = subprocess.run(["git", "diff", "--quiet", candidate, revision, "--", *PRODUCTION_PATHS], cwd=ROOT)
    if change.returncode == 1:
        raise ValueError("The SDK sources, dependency lock or licenses differ from the accepted candidate")
    change.check_returncode()


def record(args):
    revision = git("rev-parse", "HEAD")
    if args.revision is not None and args.revision != revision:
        raise ValueError("The checkout differs from the expected validation revision")
    if git("status", "--porcelain"):
        raise ValueError("Record release evidence from a clean checkout")
    check_candidate(args.candidate, revision)
    for filename in (CHECKSUMS, PROVENANCE):
        if (args.stage / filename).exists() or (args.stage / filename).is_symlink():
            raise ValueError("Use a fresh stage for each evidence record")
    files = inventory(args.stage)
    checksums = checksum_bytes(files)
    data = {
        "schema": 1,
        "candidate": args.candidate,
        "validation_revision": revision,
        "channel": args.channel,
        "target": args.target,
        "host": {"os": platform.system(), "release": platform.release(), "machine": platform.machine()},
        "cargo_lock_sha256": digest(ROOT / "Cargo.lock"),
        "toolchains": args.toolchain,
        "files": files,
        "checksum_manifest_sha256": hashlib.sha256(checksums).hexdigest(),
    }
    (args.stage / CHECKSUMS).write_bytes(checksums)
    (args.stage / PROVENANCE).write_bytes((json.dumps(data, indent=2, sort_keys=True) + "\n").encode("utf-8"))
    return verify(args)


def verify(args):
    actual = inventory(args.stage)
    data = json.loads((args.stage / PROVENANCE).read_text(encoding="utf-8"))
    if not isinstance(data, dict) or data.get("schema") != 1 or data.get("files") != actual:
        raise ValueError("Evidence inventory or content differs from provenance")
    for field in ("candidate", "channel", "target"):
        expected = getattr(args, field)
        if expected is not None and data.get(field) != expected:
            raise ValueError(f"The recorded {field} differs from the expected {field}")
    if args.revision is not None and data.get("validation_revision") != args.revision:
        raise ValueError("The recorded validation revision differs from the expected revision")
    sums = (args.stage / CHECKSUMS).read_bytes()
    if sums != checksum_bytes(actual) or hashlib.sha256(sums).hexdigest() != data.get("checksum_manifest_sha256"):
        raise ValueError("The checksum manifest differs from the captured artifact inventory")
    print(f"Verified {len(actual)} staged files for {data['channel']} / {data['target']}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("record", "verify"):
        command = commands.add_parser(name)
        required = name == "record"
        command.add_argument("--stage", type=Path, required=True)
        command.add_argument("--candidate", type=sha, required=required)
        command.add_argument("--revision", type=sha, help="expected validation checkout commit")
        command.add_argument("--channel", type=label, required=required)
        command.add_argument("--target", type=label, required=required)
        if required:
            command.add_argument("--toolchain", type=label, action="append", default=[])
    args = parser.parse_args()
    try:
        if not args.stage.is_dir() or args.stage.is_symlink():
            raise ValueError("The stage must be an existing directory")
        (record if args.command == "record" else verify)(args)
    except (OSError, ValueError, KeyError, TypeError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"M12 evidence check failed: {error}\n")


if __name__ == "__main__":
    main()
