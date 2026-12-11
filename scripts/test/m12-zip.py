#!/usr/bin/env python3
"""Safe, portable ZIP inspection and extraction using Python's standard library."""

from __future__ import annotations

import argparse
import os
from pathlib import Path, PurePosixPath
import shutil
import stat
import sys
import tempfile
import zipfile


CHUNK_SIZE = 1024 * 1024


def validate_entry(info: zipfile.ZipInfo, dest_resolved: Path | None = None) -> PurePosixPath:
    name = info.filename
    if not name or "\0" in name or "\\" in name or name.startswith("/"):
        raise ValueError(f"Unsafe ZIP entry name: {name!r}")
    if stat.S_ISLNK(info.external_attr >> 16):
        raise ValueError(f"Refusing symlink ZIP entry: {name}")
    rel = PurePosixPath(name)
    if not rel.parts or ".." in rel.parts or ":" in rel.parts[0]:
        raise ValueError(f"Unsafe ZIP entry path: {name}")
    if dest_resolved is not None:
        candidate = (dest_resolved / rel).resolve()
        if not candidate.is_relative_to(dest_resolved):
            raise ValueError(f"ZIP entry escapes destination: {name}")
    return rel


def cmd_test(archive: Path) -> None:
    with zipfile.ZipFile(archive, "r") as zf:
        for info in zf.infolist():
            validate_entry(info)
        bad = zf.testzip()
        if bad is not None:
            raise ValueError(f"Corrupt ZIP entry: {bad}")


def cmd_list(archive: Path) -> None:
    with zipfile.ZipFile(archive, "r") as zf:
        lines = "".join(f"{info.filename}\n" for info in zf.infolist())
    sys.stdout.buffer.write(lines.encode("utf-8"))
    sys.stdout.buffer.flush()


def cmd_extract(archive: Path, destination: Path) -> None:
    pre_dest = destination.resolve()
    with zipfile.ZipFile(archive, "r") as zf:
        entries = [(info, validate_entry(info, pre_dest)) for info in zf.infolist()]
        bad = zf.testzip()
        if bad is not None:
            raise ValueError(f"Corrupt ZIP entry: {bad}")

        destination.mkdir(parents=True, exist_ok=True)
        real_dest = destination.resolve()
        for info, rel in entries:
            target = (real_dest / rel).resolve()
            if not target.is_relative_to(real_dest):
                raise ValueError(f"ZIP entry escapes destination: {info.filename}")
            if info.is_dir():
                target.mkdir(parents=True, exist_ok=True)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                with zf.open(info, "r") as src, target.open("wb") as dst:
                    shutil.copyfileobj(src, dst, CHUNK_SIZE)
            if os.name != "nt":
                mode = (info.external_attr >> 16) & 0o777
                if mode:
                    target.chmod(mode | (0o700 if info.is_dir() else 0o600))


def cmd_extract_file(archive: Path, member: str, output: Path) -> None:
    with zipfile.ZipFile(archive, "r") as zf:
        info = zf.getinfo(member)
        if info.is_dir():
            raise ValueError(f"ZIP entry is a directory: {member}")
        if stat.S_ISLNK(info.external_attr >> 16):
            raise ValueError(f"Refusing symlink ZIP entry: {member}")
        output.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp_name = tempfile.mkstemp(prefix=".m12-zip-", dir=output.parent)
        tmp_path = Path(tmp_name)
        try:
            with os.fdopen(fd, "wb") as dst, zf.open(info, "r") as src:
                shutil.copyfileobj(src, dst, CHUNK_SIZE)
            os.replace(tmp_path, output)
        except Exception:
            tmp_path.unlink(missing_ok=True)
            raise


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    p_test = subparsers.add_parser("test")
    p_test.add_argument("archive", type=Path)

    p_list = subparsers.add_parser("list")
    p_list.add_argument("archive", type=Path)

    p_extract = subparsers.add_parser("extract")
    p_extract.add_argument("archive", type=Path)
    p_extract.add_argument("destination", type=Path)

    p_file = subparsers.add_parser("extract-file")
    p_file.add_argument("archive", type=Path)
    p_file.add_argument("member")
    p_file.add_argument("output", type=Path)

    args = parser.parse_args()
    try:
        if args.command == "test":
            cmd_test(args.archive)
        elif args.command == "list":
            cmd_list(args.archive)
        elif args.command == "extract":
            cmd_extract(args.archive, args.destination)
        elif args.command == "extract-file":
            cmd_extract_file(args.archive, args.member, args.output)
    except (OSError, ValueError, KeyError, zipfile.BadZipFile, zipfile.LargeZipFile) as error:
        print(f"m12-zip {args.command} failed for {args.archive}: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
