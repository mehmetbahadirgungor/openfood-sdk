#!/usr/bin/env python3
"""Preserve verified M12 release evidence and failure diagnostics in a durable archive.

Stores immutable, read-only (a-w) copies of verified sealed stages and bounded
diagnostics outside target/ (default: m12-evidence-archive/, git-ignored) so
cargo clean or build-directory cleanup cannot remove release evidence.
"""

from __future__ import annotations

from argparse import ArgumentParser
from datetime import datetime, timezone
from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import stat
import sys

DEFAULT_ARCHIVE = Path("m12-evidence-archive")

README_TEXT = """OpenFood SDK — Durable M12 Release Evidence Archive
===================================================

DO NOT DELETE THIS DIRECTORY DURING BUILD OR DISK CLEANUP.

This git-ignored directory sits intentionally outside `target/` so `cargo clean`
and build-cache pruning cannot remove verified release-candidate artifacts,
checksums, provenance manifests, or validation logs.

Layout:
  sealed/       Immutable, read-only (a-w) copies of provenance-sealed M12 stages
                (`M12-PROVENANCE.json` + `M12-SHA256SUMS`).
  diagnostics/  Immutable, read-only (a-w) copies of failed-run bounded diagnostics
                (`M12-DIAGNOSTICS.json` + `M12-DIAGNOSTIC-SHA256SUMS`), strictly
                separated from sealed release packages.
  ARCHIVE-MANIFEST.json  Structured index of all preserved stages and diagnostics.
  ARCHIVE-SHA256SUMS     Top-level SHA-256 manifest of every preserved file.

Verify integrity anytime with:
  python3 scripts/package/m12-preserve-evidence.py verify
Inventory release readiness anytime with:
  python3 scripts/package/m12-assemble-inventory.py inventory
"""


def file_sha256(path: Path) -> str:
    digest = sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def verify_checksum_manifest(stage_dir: Path, manifest_name: str) -> dict[str, str]:
    manifest_path = stage_dir / manifest_name
    if not manifest_path.is_file() or manifest_path.is_symlink():
        raise ValueError(f"Missing checksum manifest: {manifest_path}")
    stage_root = stage_dir.resolve()
    entries: dict[str, str] = {}
    for raw_line in manifest_path.read_text(encoding="utf-8").splitlines():
        if not raw_line.strip():
            continue
        parts = raw_line.split("  ", 1)
        if len(parts) != 2:
            raise ValueError(f"{manifest_path}: malformed checksum line: {raw_line!r}")
        expected_hex, rel = parts
        rel_path = Path(rel)
        if rel_path.is_absolute() or ".." in rel_path.parts:
            raise ValueError(f"{manifest_path}: unsafe relative path {rel!r}")
        target = stage_dir / rel_path
        if target.is_symlink() or not target.is_file() or not target.resolve().is_relative_to(stage_root):
            raise ValueError(f"{manifest_path}: missing or unsafe file {rel!r}")
        actual = file_sha256(target)
        if actual != expected_hex:
            raise ValueError(f"{manifest_path}: digest mismatch for {rel}")
        entries[rel] = expected_hex
    if not entries:
        raise ValueError(f"{manifest_path}: empty checksum manifest")
    return entries


def verify_sealed_stage(stage_dir: Path) -> dict:
    prov_path = stage_dir / "M12-PROVENANCE.json"
    sums_path = stage_dir / "M12-SHA256SUMS"
    if not prov_path.is_file() or prov_path.is_symlink():
        raise ValueError(f"Missing M12-PROVENANCE.json in {stage_dir}")
    prov = json.loads(prov_path.read_text(encoding="utf-8"))
    if prov.get("classification") == "failed-run diagnostics only":
        raise ValueError(f"Refusing to archive failed-run diagnostics under sealed/: {stage_dir}")
    for key in ("candidate", "channel", "target"):
        if not isinstance(prov.get(key), str) or not prov[key]:
            raise ValueError(f"{prov_path}: missing required field {key}")
    revision = prov.get("validation_revision") or prov.get("revision")
    if not isinstance(revision, str) or not revision:
        raise ValueError(f"{prov_path}: missing validation_revision")
    entries = verify_checksum_manifest(stage_dir, "M12-SHA256SUMS")
    actual_manifest_sha = file_sha256(sums_path)
    if "checksum_manifest_sha256" in prov:
        expected_manifest_sha = prov["checksum_manifest_sha256"]
        if not isinstance(expected_manifest_sha, str) or not expected_manifest_sha:
            raise ValueError(f"{prov_path}: invalid empty or non-string checksum_manifest_sha256")
        if actual_manifest_sha != expected_manifest_sha:
            raise ValueError(f"{prov_path}: checksum_manifest_sha256 mismatch")
    elif "M12-PROVENANCE.json" not in entries:
        raise ValueError(f"{prov_path}: provenance is not bound to M12-SHA256SUMS (missing checksum_manifest_sha256)")
    if "files" in prov:
        prov_files = prov["files"]
        if not isinstance(prov_files, dict):
            raise ValueError(f"{prov_path}: invalid files mapping")
        entries_without_prov = {k: v for k, v in entries.items() if k != "M12-PROVENANCE.json"}
        if set(prov_files) != set(entries_without_prov):
            raise ValueError(f"{prov_path}: files mapping keys do not match M12-SHA256SUMS")
        for rel, meta in prov_files.items():
            if not isinstance(meta, dict) or meta.get("sha256") != entries_without_prov[rel]:
                raise ValueError(f"{prov_path}: files[{rel!r}] sha256 mismatch against M12-SHA256SUMS")
    # Ensure no unexpected unsealed files sit inside the stage directory.
    expected_files = set(entries) | {"M12-PROVENANCE.json", "M12-SHA256SUMS"}
    actual_files = {
        p.relative_to(stage_dir).as_posix()
        for p in stage_dir.rglob("*")
        if p.is_file() or p.is_symlink()
    }
    unexpected = sorted(actual_files - expected_files)
    if unexpected:
        raise ValueError(f"{stage_dir}: unexpected unsealed files: {', '.join(unexpected)}")
    return {
        "candidate": prov["candidate"],
        "validation_revision": revision,
        "channel": prov["channel"],
        "target": prov["target"],
        "file_count": len(entries),
        "checksum_manifest_sha256": actual_manifest_sha,
    }


def verify_diagnostics_dir(diag_dir: Path) -> dict:
    meta_path = diag_dir / "M12-DIAGNOSTICS.json"
    if not meta_path.is_file() or meta_path.is_symlink():
        raise ValueError(f"Missing M12-DIAGNOSTICS.json in {diag_dir}")
    meta = json.loads(meta_path.read_text(encoding="utf-8"))
    if meta.get("classification") != "failed-run diagnostics only":
        raise ValueError(f"{meta_path}: unexpected classification {meta.get('classification')!r}")
    entries = verify_checksum_manifest(diag_dir, "M12-DIAGNOSTIC-SHA256SUMS")
    expected_files = set(entries) | {"M12-DIAGNOSTIC-SHA256SUMS"}
    actual_files = {
        p.relative_to(diag_dir).as_posix()
        for p in diag_dir.rglob("*")
        if p.is_file() or p.is_symlink()
    }
    unexpected = sorted(actual_files - expected_files)
    if unexpected:
        raise ValueError(f"{diag_dir}: unexpected files in diagnostic bundle: {', '.join(unexpected)}")
    return {
        "classification": meta["classification"],
        "validation_revision": meta.get("validation_revision"),
        "run_id": meta.get("run_id"),
        "suite": meta.get("suite"),
        "file_count": len(entries),
        "checksum_manifest_sha256": file_sha256(diag_dir / "M12-DIAGNOSTIC-SHA256SUMS"),
    }


def make_tree_readonly(root: Path) -> None:
    # Make files read-only first, then directories bottom-up so traversal completes cleanly.
    dirs: list[Path] = []
    for dirpath, _, filenames in os.walk(root):
        d = Path(dirpath)
        dirs.append(d)
        for name in filenames:
            p = d / name
            if not p.is_symlink():
                mode = p.stat().st_mode
                p.chmod(mode & ~(stat.S_IWUSR | stat.S_IWGRP | stat.S_IWOTH))
    for d in reversed(dirs):
        mode = d.stat().st_mode
        d.chmod(mode & ~(stat.S_IWUSR | stat.S_IWGRP | stat.S_IWOTH))


def assert_tree_readonly(root: Path) -> None:
    for dirpath, _, filenames in os.walk(root):
        d = Path(dirpath)
        if d.stat().st_mode & (stat.S_IWUSR | stat.S_IWGRP | stat.S_IWOTH):
            raise ValueError(f"Archived directory is writable (expected read-only): {d}")
        for name in filenames:
            p = d / name
            if p.is_symlink():
                raise ValueError(f"Symlink prohibited inside durable archive: {p}")
            if p.stat().st_mode & (stat.S_IWUSR | stat.S_IWGRP | stat.S_IWOTH):
                raise ValueError(f"Archived file is writable (expected read-only): {p}")


def ensure_archive_skeleton(archive_dir: Path) -> None:
    (archive_dir / "sealed").mkdir(parents=True, exist_ok=True)
    (archive_dir / "diagnostics").mkdir(parents=True, exist_ok=True)
    (archive_dir / "README.txt").write_text(README_TEXT, encoding="utf-8", newline="\n")
    (archive_dir / "DO_NOT_DELETE_RELEASE_EVIDENCE").write_text(
        "Durable M12 release evidence archive — do not delete during build cleanup.\n",
        encoding="utf-8",
        newline="\n",
    )


def rebuild_archive_index(archive_dir: Path) -> dict:
    sealed_root = archive_dir / "sealed"
    diag_root = archive_dir / "diagnostics"
    sealed_records: list[dict] = []
    diag_records: list[dict] = []

    if sealed_root.is_dir():
        for entry in sorted(sealed_root.iterdir()):
            if entry.is_symlink() or not entry.is_dir():
                raise ValueError(f"{sealed_root}: unexpected non-directory entry {entry.name!r}")
            meta = verify_sealed_stage(entry)
            meta["archive_path"] = entry.relative_to(archive_dir).as_posix()
            sealed_records.append(meta)
    if diag_root.is_dir():
        for entry in sorted(diag_root.iterdir()):
            if entry.is_symlink() or not entry.is_dir():
                raise ValueError(f"{diag_root}: unexpected non-directory entry {entry.name!r}")
            meta = verify_diagnostics_dir(entry)
            meta["archive_path"] = entry.relative_to(archive_dir).as_posix()
            diag_records.append(meta)

    manifest = {
        "schema": 1,
        "updated_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "sealed_stages": sealed_records,
        "diagnostic_bundles": diag_records,
    }
    manifest_path = archive_dir / "ARCHIVE-MANIFEST.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8", newline="\n")

    tracked_files: list[Path] = []
    for sub in (sealed_root, diag_root):
        if sub.is_dir():
            for p in sorted(sub.rglob("*")):
                if p.is_file():
                    tracked_files.append(p)
    for top in ("README.txt", "DO_NOT_DELETE_RELEASE_EVIDENCE", "ARCHIVE-MANIFEST.json"):
        p = archive_dir / top
        if p.is_file():
            tracked_files.append(p)
    tracked_files = sorted(set(tracked_files), key=lambda p: p.relative_to(archive_dir).as_posix())
    sums_lines = [
        f"{file_sha256(p)}  {p.relative_to(archive_dir).as_posix()}\n"
        for p in tracked_files
    ]
    (archive_dir / "ARCHIVE-SHA256SUMS").write_text("".join(sums_lines), encoding="utf-8", newline="\n")
    return manifest


def copy_stage_strict(source: Path, dest: Path) -> None:
    if dest.exists() or dest.is_symlink():
        raise ValueError(f"Refusing to overwrite existing durable archive entry: {dest}")
    shutil.copytree(source, dest, symlinks=False)


def cmd_preserve_sealed(source: Path, archive_dir: Path, name: str | None) -> int:
    source = source.resolve()
    verify_sealed_stage(source)
    ensure_archive_skeleton(archive_dir)
    dest_name = name or source.name
    if "/" in dest_name or "\\" in dest_name or dest_name in ("", ".", ".."):
        raise ValueError(f"Invalid archive entry name: {dest_name!r}")
    dest = archive_dir / "sealed" / dest_name
    copy_stage_strict(source, dest)
    meta = verify_sealed_stage(dest)
    make_tree_readonly(dest)
    rebuild_archive_index(archive_dir)
    print(
        f"Preserved sealed stage {dest} "
        f"(candidate={meta['candidate'][:7]}, target={meta['target']}, files={meta['file_count']}, read-only)"
    )
    return 0


def cmd_preserve_diagnostics(source: Path, archive_dir: Path, name: str | None) -> int:
    source = source.resolve()
    verify_diagnostics_dir(source)
    ensure_archive_skeleton(archive_dir)
    dest_name = name or source.name
    if "/" in dest_name or "\\" in dest_name or dest_name in ("", ".", ".."):
        raise ValueError(f"Invalid archive entry name: {dest_name!r}")
    dest = archive_dir / "diagnostics" / dest_name
    copy_stage_strict(source, dest)
    meta = verify_diagnostics_dir(dest)
    make_tree_readonly(dest)
    rebuild_archive_index(archive_dir)
    print(
        f"Preserved diagnostics bundle {dest} "
        f"(suite={meta['suite']}, files={meta['file_count']}, read-only)"
    )
    return 0


def cmd_verify(archive_dir: Path) -> int:
    if not archive_dir.is_dir():
        raise ValueError(f"Archive directory does not exist: {archive_dir}")
    top_entries = verify_checksum_manifest(archive_dir, "ARCHIVE-SHA256SUMS")
    actual_files = {
        p.relative_to(archive_dir).as_posix()
        for p in archive_dir.rglob("*")
        if p.is_file() or p.is_symlink()
    }
    unexpected = sorted(actual_files - (set(top_entries) | {"ARCHIVE-SHA256SUMS"}))
    if unexpected:
        raise ValueError(f"{archive_dir}: unexpected unindexed archive files: {', '.join(unexpected)}")
    sealed_count = 0
    diag_count = 0
    sealed_root = archive_dir / "sealed"
    diag_root = archive_dir / "diagnostics"
    if sealed_root.is_dir():
        for entry in sorted(sealed_root.iterdir()):
            if entry.is_symlink() or not entry.is_dir():
                raise ValueError(f"{sealed_root}: unexpected non-directory entry {entry.name!r}")
            verify_sealed_stage(entry)
            assert_tree_readonly(entry)
            sealed_count += 1
    if diag_root.is_dir():
        for entry in sorted(diag_root.iterdir()):
            if entry.is_symlink() or not entry.is_dir():
                raise ValueError(f"{diag_root}: unexpected non-directory entry {entry.name!r}")
            verify_diagnostics_dir(entry)
            assert_tree_readonly(entry)
            diag_count += 1
    print(
        f"Verified durable archive {archive_dir}: "
        f"{sealed_count} sealed stage(s), {diag_count} diagnostic bundle(s), "
        f"{len(top_entries)} checksummed file(s) (all archived stages/diagnostics read-only)."
    )
    return 0


def main() -> int:
    parser = ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    ps = sub.add_parser("preserve-sealed", help="Verify and archive a sealed M12 evidence stage")
    ps.add_argument("source", type=Path)
    ps.add_argument("--archive", type=Path, default=DEFAULT_ARCHIVE)
    ps.add_argument("--name", default=None)

    pd = sub.add_parser("preserve-diagnostics", help="Verify and archive a bounded failure diagnostics bundle")
    pd.add_argument("source", type=Path)
    pd.add_argument("--archive", type=Path, default=DEFAULT_ARCHIVE)
    pd.add_argument("--name", default=None)

    vf = sub.add_parser("verify", help="Verify all checksums, provenance, and read-only durability of the archive")
    vf.add_argument("--archive", type=Path, default=DEFAULT_ARCHIVE)

    args = parser.parse_args()
    try:
        if args.command == "preserve-sealed":
            return cmd_preserve_sealed(args.source, args.archive, args.name)
        if args.command == "preserve-diagnostics":
            return cmd_preserve_diagnostics(args.source, args.archive, args.name)
        return cmd_verify(args.archive)
    except (ValueError, OSError, json.JSONDecodeError) as err:
        print(f"ERROR: {err}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
