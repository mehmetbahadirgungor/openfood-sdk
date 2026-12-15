#!/usr/bin/env python3
"""Create a portable, deterministic gzip-compressed tar archive with normalized ownership.

Replaces platform-dependent `tar -czf` invocations so release archives never embed
local workstation usernames, group names, UIDs, GIDs, or gzip FNAME metadata.
"""

from __future__ import annotations

import gzip
import os
from pathlib import Path
import sys
import tarfile


def build_tar_gz(base_dir: Path, target: str, archive_path: Path) -> None:
    root = base_dir.resolve()
    src = root if target == "." else (root / target)
    if not src.exists():
        raise FileNotFoundError(f"Tar input path does not exist: {src}")

    entries: list[tuple[str, Path]] = []
    if target == ".":
        for dirpath, dirnames, filenames in os.walk(src):
            dirnames.sort()
            filenames.sort()
            rel_dir = Path(dirpath).relative_to(src)
            for name in dirnames:
                p = Path(dirpath) / name
                rel = (rel_dir / name).as_posix()
                entries.append((f"./{rel}", p))
            for name in filenames:
                p = Path(dirpath) / name
                rel = (rel_dir / name).as_posix()
                entries.append((f"./{rel}", p))
    else:
        entries.append((target, src))
        if src.is_dir() and not src.is_symlink():
            for dirpath, dirnames, filenames in os.walk(src):
                dirnames.sort()
                filenames.sort()
                rel_dir = Path(dirpath).relative_to(root)
                for name in dirnames:
                    p = Path(dirpath) / name
                    entries.append(((rel_dir / name).as_posix(), p))
                for name in filenames:
                    p = Path(dirpath) / name
                    entries.append(((rel_dir / name).as_posix(), p))

    entries.sort(key=lambda item: item[0])
    archive_path.parent.mkdir(parents=True, exist_ok=True)
    with archive_path.open("wb") as raw_out:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw_out) as gz_out:
            with tarfile.open(fileobj=gz_out, mode="w", format=tarfile.PAX_FORMAT) as tf:
                for arcname, path in entries:
                    ti = tf.gettarinfo(str(path), arcname=arcname)
                    ti.uid = 0
                    ti.gid = 0
                    ti.uname = ""
                    ti.gname = ""
                    if ti.isfile():
                        with path.open("rb") as stream:
                            tf.addfile(ti, stream)
                    else:
                        tf.addfile(ti)


def main(argv: list[str]) -> int:
    if len(argv) != 4:
        sys.stderr.write("Usage: create-tar-gz.py <base_dir> <entry_or_dot> <output.tar.gz>\n")
        return 2
    build_tar_gz(Path(argv[1]), argv[2], Path(argv[3]))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
