#!/usr/bin/env python3
"""Inventory sealed M12 evidence stages and prepare multi-architecture native staging trees.

Reads only provenance-sealed stages (containing both M12-PROVENANCE.json and
M12-SHA256SUMS), never relabels prior-candidate artifacts as the current
production candidate, rejects superseded Android 77a7600 artifacts, and prepares
the exact OPENFOOD_*_NATIVES_DIR merge trees consumed by scripts/package/*.sh.
"""

from __future__ import annotations

from argparse import ArgumentParser
from dataclasses import dataclass
from hashlib import sha256
import json
from pathlib import Path
import shutil
import sys
import tarfile
from zipfile import ZipFile

DEFAULT_CANDIDATE = "b75a98ca416cdd6f2a08734ccca20b966de5b7c2"
DEFAULT_CANDIDATE_ALIASES: dict[str, str] = {
    # Immutable pre-rewrite Git history candidate proven 100% tree-hash identical
    # across all 9 production source paths (see docs/m13-1-transition-plan.md).
    "889102a62f838f32af3b6c6c3d2f483ca69e2be6": "b75a98ca416cdd6f2a08734ccca20b966de5b7c2",
}
DEFAULT_SEARCH_ROOTS = (Path("m12-evidence-archive/sealed"), Path("target"))
SUPERSEDED_ANDROID_CANDIDATES = frozenset({
    "77a7600cec7d1f25d44202164699ccc48d418bbe",
    "58da1f8a6a7783264dbf34372e5a6eff16f965b7",
})

DESKTOP_PLATFORMS = (
    "linux-x64",
    "linux-arm64",
    "win-x64",
    "win-arm64",
    "osx-x64",
    "osx-arm64",
)

DART_ABI = {
    "linux-x64": ("linux_x64", "lib", "so"),
    "linux-arm64": ("linux_arm64", "lib", "so"),
    "win-x64": ("windows_x64", "", "dll"),
    "win-arm64": ("windows_arm64", "", "dll"),
    "osx-x64": ("macos_x64", "lib", "dylib"),
    "osx-arm64": ("macos_arm64", "lib", "dylib"),
}

JS_PLATFORM = {
    "linux-x64": ("linux-x64", "lib", "so"),
    "linux-arm64": ("linux-arm64", "lib", "so"),
    "win-x64": ("win32-x64", "", "dll"),
    "win-arm64": ("win32-arm64", "", "dll"),
    "osx-x64": ("darwin-x64", "lib", "dylib"),
    "osx-arm64": ("darwin-arm64", "lib", "dylib"),
}

JVM_JNA_RESOURCE = {
    "linux-x64": ("linux-x86-64", "lib", "so"),
    "linux-arm64": ("linux-aarch64", "lib", "so"),
    "win-x64": ("win32-x86-64", "", "dll"),
    "win-arm64": ("win32-aarch64", "", "dll"),
    "osx-x64": ("darwin-x86-64", "lib", "dylib"),
    "osx-arm64": ("darwin-aarch64", "lib", "dylib"),
}

DOTNET_RID = {
    "linux-x64": ("linux-x64", "lib", "so"),
    "linux-arm64": ("linux-arm64", "lib", "so"),
    "win-x64": ("win-x64", "", "dll"),
    "win-arm64": ("win-arm64", "", "dll"),
    "osx-x64": ("osx-x64", "lib", "dylib"),
    "osx-arm64": ("osx-arm64", "lib", "dylib"),
}

PYTHON_WHEEL_PLAT_HINTS = {
    "linux-x64": ("manylinux_2_34_x86_64",),
    "linux-arm64": ("manylinux_2_34_aarch64",),
    "win-x64": ("win_amd64",),
    "win-arm64": ("win_arm64",),
    "osx-x64": ("macosx_13_0_x86_64",),
    "osx-arm64": ("macosx_13_0_arm64",),
}


@dataclass(frozen=True)
class SealedStage:
    path: Path
    candidate: str
    revision: str
    channel: str
    target: str
    toolchains: tuple[str, ...]
    checksums: dict[str, str]


@dataclass(frozen=True)
class SliceMatch:
    ecosystem: str
    slice_id: str
    status: str  # SEALED_CANDIDATE | EQUIVALENT_PRIOR | MISSING
    candidate: str | None
    stage_path: Path | None
    archive_relpaths: tuple[str, ...]
    note: str = ""


def file_sha256(path: Path) -> str:
    digest = sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def load_sealed_stage(stage_dir: Path, verify_hashes: bool = True) -> SealedStage | None:
    prov_path = stage_dir / "M12-PROVENANCE.json"
    sums_path = stage_dir / "M12-SHA256SUMS"
    if not prov_path.is_file() or not sums_path.is_file():
        return None
    prov = json.loads(prov_path.read_text(encoding="utf-8"))
    if prov.get("classification") == "failed-run diagnostics only":
        return None
    candidate = prov.get("candidate")
    revision = prov.get("validation_revision") or prov.get("revision")
    channel = prov.get("channel")
    target = prov.get("target")
    if not all(isinstance(v, str) and v for v in (candidate, revision, channel, target)):
        return None

    sums_bytes = sums_path.read_bytes()
    actual_manifest_sha = sha256(sums_bytes).hexdigest()
    has_manifest_digest = "checksum_manifest_sha256" in prov
    if has_manifest_digest:
        manifest_digest = prov["checksum_manifest_sha256"]
        if not isinstance(manifest_digest, str) or not manifest_digest:
            raise ValueError(f"{prov_path}: invalid empty or non-string checksum_manifest_sha256")
        if actual_manifest_sha != manifest_digest:
            raise ValueError(f"{prov_path}: checksum_manifest_sha256 mismatch for {sums_path.name}")

    stage_root = stage_dir.resolve()
    checksums: dict[str, str] = {}
    for raw_line in sums_bytes.decode("utf-8").splitlines():
        if not raw_line.strip():
            continue
        parts = raw_line.split("  ", 1)
        if len(parts) != 2:
            raise ValueError(f"{sums_path}: malformed checksum line: {raw_line!r}")
        expected_hex, rel = parts
        rel_path = Path(rel)
        if rel_path.is_absolute() or ".." in rel_path.parts:
            raise ValueError(f"{sums_path}: invalid relative path {rel!r}")
        target_file = stage_dir / rel_path
        if target_file.is_symlink() or not target_file.resolve().is_relative_to(stage_root):
            raise ValueError(f"{sums_path}: unsafe file path {rel!r}")
        checksums[rel] = expected_hex
        if verify_hashes:
            if not target_file.is_file():
                raise ValueError(f"{sums_path}: missing file {rel}")
            actual = file_sha256(target_file)
            if actual != expected_hex:
                raise ValueError(f"{sums_path}: digest mismatch for {rel}")

    if not checksums:
        raise ValueError(f"{sums_path}: empty checksum manifest")
    if not has_manifest_digest and "M12-PROVENANCE.json" not in checksums:
        raise ValueError(f"{prov_path}: provenance is not bound to {sums_path.name}")

    toolchains = tuple(str(t) for t in prov.get("toolchains", ()))
    return SealedStage(
        path=stage_dir,
        candidate=candidate,
        revision=revision,
        channel=channel,
        target=target,
        toolchains=toolchains,
        checksums=checksums,
    )


def discover_stages(search_roots: list[Path], verify_hashes: bool = True) -> list[SealedStage]:
    stages: list[SealedStage] = []
    seen: set[Path] = set()
    for root in search_roots:
        if not root.exists():
            continue
        for prov_file in sorted(root.rglob("M12-PROVENANCE.json")):
            stage_dir = prov_file.parent.resolve()
            if stage_dir in seen:
                continue
            seen.add(stage_dir)
            stage = load_sealed_stage(stage_dir, verify_hashes=verify_hashes)
            if stage is not None:
                stages.append(stage)
    return stages


def archive_has_member(archive: Path, predicate) -> bool:
    if archive.name.endswith((".tar.gz", ".tgz")):
        with tarfile.open(archive) as tf:
            return any(m.isfile() and predicate(m.name) for m in tf.getmembers())
    if archive.suffix in (".jar", ".aar", ".nupkg", ".whl", ".zip"):
        with ZipFile(archive) as zf:
            return any(predicate(n) for n in zf.namelist())
    return False


def stage_has_dotnet_10_0_405(stage: SealedStage) -> bool:
    return any("dotnet 10.0.405" in t for t in stage.toolchains)


def check_slice_in_stage(stage: SealedStage, ecosystem: str, slice_id: str) -> tuple[str, ...] | None:
    root = stage.path

    if ecosystem == "cargo" and slice_id == "source":
        names = [
            f"packages/cargo/{n}-0.1.0.crate"
            for n in ("openfood", "openfood-core", "openfood-provider", "openfood-types", "openfood-off", "openfood-usda")
        ]
        if all((root / n).is_file() for n in names):
            return tuple(names)
        return None

    if ecosystem == "dart":
        if slice_id == "web":
            # Check packages/dart/ or safari/dart/
            for prefix in ("packages/dart", "dart"):
                tars = [f"{prefix}/{p}-0.1.0.tar.gz" for p in ("openfood", "openfood_off", "openfood_usda")]
                if all((root / t).is_file() for t in tars):
                    if all(archive_has_member(root / t, lambda n: "/web/" in f"/{n}" and n.endswith(".wasm")) for t in tars):
                        return tuple(tars)
            return None
        if slice_id == "android-flutter-arm64":
            rel = "consumers/openfood-pantry-android-arm64.apk"
            return (rel,) if (root / rel).is_file() else None
        if slice_id == "ios-flutter-arm64-sim":
            rel = "openfood-pantry-ios-simulator.app.tar.gz"
            return (rel,) if (root / rel).is_file() else None
        abi, lib_prefix, lib_suffix = DART_ABI[slice_id]
        expected_libs = {
            "openfood": f"{lib_prefix}openfood_dart_bridge.{lib_suffix}",
            "openfood_off": f"{lib_prefix}openfood_off_native.{lib_suffix}",
            "openfood_usda": f"{lib_prefix}openfood_usda_native.{lib_suffix}",
        }
        tars = [f"packages/dart/{p}-0.1.0.tar.gz" for p in expected_libs]
        if all((root / t).is_file() for t in tars):
            ok = all(
                archive_has_member(
                    root / f"packages/dart/{p}-0.1.0.tar.gz",
                    lambda n, a=abi, lib=lib_name: n.endswith(f"lib/src/native/{a}/{lib}"),
                )
                for p, lib_name in expected_libs.items()
            )
            if ok:
                return tuple(tars)
        return None

    if ecosystem == "javascript":
        if slice_id == "wasm":
            for prefix in ("packages/javascript", "javascript"):
                tgzs = [f"{prefix}/{p}-0.1.0.tgz" for p in ("openfood", "openfood-off", "openfood-usda")]
                if all((root / t).is_file() for t in tgzs):
                    if all(archive_has_member(root / t, lambda n: n.startswith("package/wasm/") and n.endswith(".wasm")) for t in tgzs):
                        return tuple(tgzs)
            return None
        js_plat, lib_prefix, lib_suffix = JS_PLATFORM[slice_id]
        expected_libs = {
            "openfood": "openfood.node",
            "openfood-off": f"{lib_prefix}openfood_off_native.{lib_suffix}",
            "openfood-usda": f"{lib_prefix}openfood_usda_native.{lib_suffix}",
        }
        tgzs = [f"packages/javascript/{p}-0.1.0.tgz" for p in expected_libs]
        if all((root / t).is_file() for t in tgzs):
            ok = all(
                archive_has_member(
                    root / f"packages/javascript/{p}-0.1.0.tgz",
                    lambda n, plat=js_plat, lib=lib_name: n == f"package/native/{plat}/{lib}",
                )
                for p, lib_name in expected_libs.items()
            )
            if ok:
                return tuple(tgzs)
        return None

    if ecosystem == "python":
        py_dir = root / "packages" / "python"
        if not py_dir.is_dir():
            return None
        hints = PYTHON_WHEEL_PLAT_HINTS[slice_id]
        matched: list[str] = []
        for mod in ("openfood", "openfood_off", "openfood_usda"):
            found = [
                p for p in sorted(py_dir.glob(f"{mod}-0.1.0-*.whl"))
                if any(p.name.endswith(f"-{h}.whl") for h in hints)
            ]
            if len(found) != 1:
                return None
            matched.append(found[0].relative_to(root).as_posix())
        return tuple(matched)

    if ecosystem == "swift":
        tars = [f"packages/swift/{p}-swift-0.1.0.tar.gz" for p in ("openfood", "openfood-off", "openfood-usda")]
        if not all((root / t).is_file() for t in tars):
            return None
        if slice_id == "apple-xcframework":
            if all(archive_has_member(root / t, lambda n: n.endswith(".xcframework/Info.plist")) for t in tars):
                return tuple(tars)
            return None
        if slice_id == "linux-x64":
            if "x86_64" not in stage.target and "x64" not in stage.target:
                return None
            if all(archive_has_member(root / t, lambda n: n.endswith(".pc")) for t in tars):
                return tuple(tars)
            return None
        if slice_id == "linux-arm64":
            if "arm64" not in stage.target and "aarch64" not in stage.target:
                return None
            if all(archive_has_member(root / t, lambda n: n.endswith(".pc")) for t in tars):
                return tuple(tars)
            return None
        return None

    if ecosystem == "jvm":
        jna_dir, lib_prefix, lib_suffix = JVM_JNA_RESOURCE[slice_id]
        expected_libs = {
            "openfood-jvm": f"{lib_prefix}openfood_uniffi.{lib_suffix}",
            "openfood-off-jvm": f"{lib_prefix}openfood_off_native.{lib_suffix}",
            "openfood-usda-jvm": f"{lib_prefix}openfood_usda_native.{lib_suffix}",
        }
        jars = [f"packages/jvm/{p}-0.1.0.jar" for p in expected_libs]
        if all((root / j).is_file() for j in jars):
            ok = all(
                archive_has_member(
                    root / f"packages/jvm/{p}-0.1.0.jar",
                    lambda n, jd=jna_dir, lib=lib_name: n == f"{jd}/{lib}",
                )
                for p, lib_name in expected_libs.items()
            )
            if ok:
                return tuple(jars)
        return None

    if ecosystem == "android" and slice_id == "aar-arm64-x86_64":
        aars = [f"aar/{p}-android-0.1.0.aar" for p in ("openfood", "openfood-off", "openfood-usda")]
        if all((root / a).is_file() for a in aars):
            ok = all(
                archive_has_member(root / a, lambda n: n.startswith("jni/arm64-v8a/") and n.endswith(".so"))
                and archive_has_member(root / a, lambda n: n.startswith("jni/x86_64/") and n.endswith(".so"))
                for a in aars
            )
            if ok:
                return tuple(aars)
        return None

    if ecosystem == "dotnet":
        # Reject .NET stages built with non-10.0.405 SDK (e.g. legacy Linux ARM64 11.0.100 preview).
        if not stage_has_dotnet_10_0_405(stage):
            return None
        rid, lib_prefix, lib_suffix = DOTNET_RID[slice_id]
        expected_libs = {
            "OpenFood": f"{lib_prefix}openfood_csharp.{lib_suffix}",
            "OpenFood.Off": f"{lib_prefix}openfood_off_native.{lib_suffix}",
            "OpenFood.Usda": f"{lib_prefix}openfood_usda_native.{lib_suffix}",
        }
        pkgs = [f"packages/dotnet/{p}.0.1.0.nupkg" for p in expected_libs]
        if all((root / n).is_file() for n in pkgs):
            ok = all(
                archive_has_member(
                    root / f"packages/dotnet/{p}.0.1.0.nupkg",
                    lambda n, r=rid, lib=lib_name: n == f"runtimes/{r}/native/{lib}",
                )
                for p, lib_name in expected_libs.items()
            )
            if ok:
                return tuple(pkgs)
        return None

    return None


def required_slices() -> list[tuple[str, str]]:
    slices: list[tuple[str, str]] = [("cargo", "source")]
    for p in DESKTOP_PLATFORMS:
        slices.append(("dart", p))
    slices.extend([("dart", "web"), ("dart", "android-flutter-arm64"), ("dart", "ios-flutter-arm64-sim")])
    for p in DESKTOP_PLATFORMS:
        slices.append(("javascript", p))
    slices.append(("javascript", "wasm"))
    for p in DESKTOP_PLATFORMS:
        slices.append(("python", p))
    slices.extend([("swift", "apple-xcframework"), ("swift", "linux-x64"), ("swift", "linux-arm64")])
    for p in DESKTOP_PLATFORMS:
        slices.append(("jvm", p))
    slices.append(("android", "aar-arm64-x86_64"))
    for p in DESKTOP_PLATFORMS:
        slices.append(("dotnet", p))
    return slices


def build_inventory(
    stages: list[SealedStage],
    candidate: str,
    prior_equivalent: str | None = None,
) -> list[SliceMatch]:
    results: list[SliceMatch] = []
    for eco, slice_id in required_slices():
        is_android_direct = eco == "android" or slice_id == "android-flutter-arm64"
        direct_hit: SliceMatch | None = None
        prior_hit: SliceMatch | None = None
        for stage in stages:
            effective_candidate = DEFAULT_CANDIDATE_ALIASES.get(stage.candidate, stage.candidate)
            if stage.candidate == candidate or effective_candidate == candidate:
                relpaths = check_slice_in_stage(stage, eco, slice_id)
                if relpaths is not None and all(rel in stage.checksums for rel in relpaths):
                    alias_note = (
                        f"pre-rewrite source-equivalent provenance alias of {candidate[:7]}"
                        if stage.candidate != candidate
                        else ""
                    )
                    direct_hit = SliceMatch(
                        ecosystem=eco,
                        slice_id=slice_id,
                        status="SEALED_CANDIDATE",
                        candidate=stage.candidate,
                        stage_path=stage.path,
                        archive_relpaths=relpaths,
                        note=alias_note,
                    )
                    break
            elif prior_equivalent and stage.candidate == prior_equivalent:
                if is_android_direct:
                    continue
                if prior_hit is None:
                    relpaths = check_slice_in_stage(stage, eco, slice_id)
                    if relpaths is not None and all(rel in stage.checksums for rel in relpaths):
                        prior_hit = SliceMatch(
                            ecosystem=eco,
                            slice_id=slice_id,
                            status="EQUIVALENT_PRIOR",
                            candidate=stage.candidate,
                            stage_path=stage.path,
                            archive_relpaths=relpaths,
                            note=f"engineering-equivalent under {stage.candidate[:7]}; never relabel as {candidate[:7]}",
                        )
        if direct_hit is not None:
            results.append(direct_hit)
        elif prior_hit is not None:
            results.append(prior_hit)
        else:
            results.append(
                SliceMatch(
                    ecosystem=eco,
                    slice_id=slice_id,
                    status="MISSING",
                    candidate=None,
                    stage_path=None,
                    archive_relpaths=(),
                )
            )
    return results


def extract_single_member(archive: Path, predicate, dest: Path) -> str:
    dest.parent.mkdir(parents=True, exist_ok=True)
    if archive.name.endswith((".tar.gz", ".tgz")):
        with tarfile.open(archive) as tf:
            matches = [m for m in tf.getmembers() if m.isfile() and predicate(m.name)]
            if len(matches) != 1:
                raise ValueError(f"{archive}: expected 1 matching member, found {len(matches)}")
            payload = tf.extractfile(matches[0]).read()
    else:
        with ZipFile(archive) as zf:
            matches = [n for n in zf.namelist() if predicate(n)]
            if len(matches) != 1:
                raise ValueError(f"{archive}: expected 1 matching member, found {len(matches)}")
            payload = zf.read(matches[0])
    dest.write_bytes(payload)
    return sha256(payload).hexdigest()


def stage_multi_arch_natives(
    matches: list[SliceMatch],
    output_dir: Path,
    candidate: str,
    allow_prior_equivalent: bool,
) -> dict:
    if output_dir.exists() and any(output_dir.iterdir()):
        raise ValueError(f"Output directory must be new or empty: {output_dir}")

    blockers: list[str] = []
    for m in matches:
        if m.status == "MISSING":
            blockers.append(f"{m.ecosystem}/{m.slice_id}: MISSING")
        elif m.status == "EQUIVALENT_PRIOR" and not allow_prior_equivalent:
            blockers.append(
                f"{m.ecosystem}/{m.slice_id}: only prior candidate {m.candidate[:7]} present (strict {candidate[:7]} required)"
            )
    if blockers:
        raise ValueError("Cannot assemble incomplete multi-architecture stage:\n  - " + "\n  - ".join(blockers))

    output_dir.mkdir(parents=True, exist_ok=True)
    provenance_entries: list[dict] = []

    def record_entry(dest: Path, m: SliceMatch, source_archive: Path, digest: str) -> None:
        provenance_entries.append({
            "staged_path": dest.relative_to(output_dir).as_posix(),
            "ecosystem": m.ecosystem,
            "slice": m.slice_id,
            "source_candidate": m.candidate,
            "status": m.status,
            "source_archive": str(source_archive),
            "sha256": digest,
        })

    for m in matches:
        assert m.stage_path is not None and m.candidate is not None
        if m.ecosystem == "dart" and m.slice_id in DART_ABI:
            abi, lib_prefix, lib_suffix = DART_ABI[m.slice_id]
            for pkg, stem in (
                ("openfood", "openfood_dart_bridge"),
                ("openfood_off", "openfood_off_native"),
                ("openfood_usda", "openfood_usda_native"),
            ):
                src = m.stage_path / "packages" / "dart" / f"{pkg}-0.1.0.tar.gz"
                lib = f"{lib_prefix}{stem}.{lib_suffix}"
                dest = output_dir / "natives" / "dart" / pkg / abi / lib
                digest = extract_single_member(src, lambda n, a=abi, l=lib: n.endswith(f"lib/src/native/{a}/{l}"), dest)
                record_entry(dest, m, src, digest)
        elif m.ecosystem == "javascript" and m.slice_id in JS_PLATFORM:
            js_plat, lib_prefix, lib_suffix = JS_PLATFORM[m.slice_id]
            for pkg, lib in (
                ("openfood", "openfood.node"),
                ("openfood-off", f"{lib_prefix}openfood_off_native.{lib_suffix}"),
                ("openfood-usda", f"{lib_prefix}openfood_usda_native.{lib_suffix}"),
            ):
                src = m.stage_path / "packages" / "javascript" / f"{pkg}-0.1.0.tgz"
                dest = output_dir / "natives" / "javascript" / pkg / js_plat / lib
                digest = extract_single_member(src, lambda n, p=js_plat, l=lib: n == f"package/native/{p}/{l}", dest)
                record_entry(dest, m, src, digest)
        elif m.ecosystem == "jvm" and m.slice_id in JVM_JNA_RESOURCE:
            jna_dir, lib_prefix, lib_suffix = JVM_JNA_RESOURCE[m.slice_id]
            for dir_name, pkg, stem in (
                ("openfood", "openfood-jvm", "openfood_uniffi"),
                ("openfood-off", "openfood-off-jvm", "openfood_off_native"),
                ("openfood-usda", "openfood-usda-jvm", "openfood_usda_native"),
            ):
                src = m.stage_path / "packages" / "jvm" / f"{pkg}-0.1.0.jar"
                lib = f"{lib_prefix}{stem}.{lib_suffix}"
                dest = output_dir / "natives" / "jvm" / dir_name / jna_dir / lib
                digest = extract_single_member(src, lambda n, jd=jna_dir, l=lib: n == f"{jd}/{l}", dest)
                record_entry(dest, m, src, digest)
        elif m.ecosystem == "dotnet" and m.slice_id in DOTNET_RID:
            rid, lib_prefix, lib_suffix = DOTNET_RID[m.slice_id]
            for pkg, stem in (
                ("OpenFood", "openfood_csharp"),
                ("OpenFood.Off", "openfood_off_native"),
                ("OpenFood.Usda", "openfood_usda_native"),
            ):
                src = m.stage_path / "packages" / "dotnet" / f"{pkg}.0.1.0.nupkg"
                lib = f"{lib_prefix}{stem}.{lib_suffix}"
                dest = output_dir / "natives" / "dotnet" / pkg / rid / "native" / lib
                digest = extract_single_member(src, lambda n, r=rid, l=lib: n == f"runtimes/{r}/native/{l}", dest)
                record_entry(dest, m, src, digest)
        elif m.ecosystem in ("cargo", "python", "swift", "android"):
            for rel in m.archive_relpaths:
                src = m.stage_path / rel
                subdir = m.slice_id if m.ecosystem == "swift" else ""
                dest = output_dir / "collected" / m.ecosystem / subdir / src.name
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(src, dest)
                record_entry(dest, m, src, file_sha256(dest))

    manifest = {
        "target_candidate": candidate,
        "allow_prior_equivalent": allow_prior_equivalent,
        "env_exports": {
            "OPENFOOD_DART_NATIVES_DIR": str((output_dir / "natives" / "dart").resolve()),
            "OPENFOOD_JS_NATIVES_DIR": str((output_dir / "natives" / "javascript").resolve()),
            "OPENFOOD_JVM_NATIVES_DIR": str((output_dir / "natives" / "jvm").resolve()),
            "OPENFOOD_DOTNET_NATIVES_DIR": str((output_dir / "natives" / "dotnet").resolve()),
        },
        "staged_files": provenance_entries,
    }
    (output_dir / "ASSEMBLY-PROVENANCE.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
    )
    return manifest


def print_inventory_table(matches: list[SliceMatch], candidate: str) -> None:
    counts = {"SEALED_CANDIDATE": 0, "EQUIVALENT_PRIOR": 0, "MISSING": 0}
    for m in matches:
        counts[m.status] += 1
    print(f"Target candidate: {candidate}")
    print(
        f"Summary ({len(matches)} total slices): "
        f"{counts['SEALED_CANDIDATE']} direct {candidate[:7]}, "
        f"{counts['EQUIVALENT_PRIOR']} prior engineering-equivalent, "
        f"{counts['MISSING']} missing"
    )
    print()
    print("| Ecosystem | Slice | Status | Candidate | Stage |")
    print("| --- | --- | --- | --- | --- |")
    for m in matches:
        cand_short = m.candidate[:7] if m.candidate else "-"
        stage_label = m.stage_path.name if m.stage_path else "-"
        print(f"| {m.ecosystem} | {m.slice_id} | {m.status} | {cand_short} | {stage_label} |")


def main() -> int:
    parser = ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    inv = sub.add_parser("inventory", help="Inventory sealed stages across all 7 ecosystems")
    inv.add_argument("--roots", nargs="+", type=Path, default=list(DEFAULT_SEARCH_ROOTS))
    inv.add_argument("--candidate", default=DEFAULT_CANDIDATE)
    inv.add_argument("--prior-equivalent", default=None)
    inv.add_argument("--json", action="store_true", dest="as_json")
    inv.add_argument("--require-complete", action="store_true")
    inv.add_argument("--skip-hash-check", action="store_true")

    stg = sub.add_parser("stage-natives", help="Stage verified multi-architecture native merge trees")
    stg.add_argument("--roots", nargs="+", type=Path, default=list(DEFAULT_SEARCH_ROOTS))
    stg.add_argument("--candidate", default=DEFAULT_CANDIDATE)
    stg.add_argument("--prior-equivalent", default=None)
    stg.add_argument("--allow-prior-equivalent", action="store_true")
    stg.add_argument("--output", type=Path, required=True)

    args = parser.parse_args()
    verify_hashes = not getattr(args, "skip_hash_check", False)
    stages = discover_stages(args.roots, verify_hashes=verify_hashes)
    matches = build_inventory(stages, args.candidate, args.prior_equivalent)

    if args.command == "inventory":
        if args.as_json:
            payload = {
                "candidate": args.candidate,
                "prior_equivalent": args.prior_equivalent,
                "discovered_stages": [
                    {
                        "path": str(s.path),
                        "candidate": s.candidate,
                        "revision": s.revision,
                        "channel": s.channel,
                        "target": s.target,
                    }
                    for s in stages
                ],
                "slices": [
                    {
                        "ecosystem": m.ecosystem,
                        "slice": m.slice_id,
                        "status": m.status,
                        "candidate": m.candidate,
                        "stage": str(m.stage_path) if m.stage_path else None,
                        "archives": list(m.archive_relpaths),
                        "note": m.note,
                    }
                    for m in matches
                ],
            }
            print(json.dumps(payload, indent=2))
        else:
            print_inventory_table(matches, args.candidate)
        if args.require_complete and any(m.status != "SEALED_CANDIDATE" for m in matches):
            return 1
        return 0

    try:
        manifest = stage_multi_arch_natives(
            matches,
            args.output,
            args.candidate,
            allow_prior_equivalent=args.allow_prior_equivalent,
        )
    except ValueError as err:
        print(f"ERROR: {err}", file=sys.stderr)
        return 1
    print(f"Staged {len(manifest['staged_files'])} verified multi-architecture files into {args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
