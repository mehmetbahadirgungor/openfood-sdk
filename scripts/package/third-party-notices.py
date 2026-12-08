#!/usr/bin/env python3
"""Generate or verify deterministic THIRD_PARTY_NOTICES.txt from locked workspace metadata."""

from __future__ import annotations

import argparse
from collections import defaultdict
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_OUTPUT = ROOT / "THIRD_PARTY_NOTICES.txt"
FALLBACK_LICENSES = Path(__file__).resolve().with_name("third-party-licenses")
LEGAL_FILENAME = re.compile(
    r"^(?:licen[cs]e|notice|copying|copyrights?|unlicense|third[._-]party)(?:$|[._-])",
    re.IGNORECASE,
)
MIRRORED_OUTPUTS = (
    ROOT / "packages/python/openfood/THIRD_PARTY_NOTICES.txt",
    ROOT / "packages/python/openfood-off/THIRD_PARTY_NOTICES.txt",
    ROOT / "packages/python/openfood-usda/THIRD_PARTY_NOTICES.txt",
)

CLARIFIED_LICENSES = {
    "allo-isolate": "Apache-2.0 (per upstream LICENSE)",
}

NON_RUST_RUNTIMES = [
    ("Dart / Flutter", [
        ("flutter_rust_bridge", "2.13.0", "MIT", "https://github.com/fzyzcjy/flutter_rust_bridge"),
        ("test", "1.31.1 (dev-only)", "BSD-3-Clause", "https://github.com/dart-lang/tools"),
    ]),
    ("Python", [
        ("maturin", "1.10.2 (build-only)", "MIT OR Apache-2.0", "https://github.com/PyO3/maturin"),
        ("setuptools", "80.9.0 (build-only)", "MIT", "https://github.com/pypa/setuptools"),
    ]),
    ("Kotlin / Java / Android", [
        ("org.jetbrains.kotlin:kotlin-stdlib", "2.2.21", "Apache-2.0", "https://kotlinlang.org/"),
        ("org.jetbrains.kotlinx:kotlinx-coroutines-core-jvm", "1.8.0", "Apache-2.0", "https://github.com/Kotlin/kotlinx.coroutines"),
        ("org.jetbrains.kotlinx:kotlinx-serialization-json-jvm", "1.9.0", "Apache-2.0", "https://github.com/Kotlin/kotlinx.serialization"),
        ("net.java.dev.jna:jna", "5.17.0", "LGPL-2.1-or-later OR Apache-2.0 (dual-licensed; consumed under Apache-2.0)", "https://github.com/java-native-access/jna"),
    ]),
]


def packaged_license_texts(package: dict, fallbacks: list[dict]) -> dict[str, Path]:
    label = f"{package['name']} {package['version']}"
    directory = Path(package["manifest_path"]).parent
    # Nested files also cover vendored code, including ring's Fiat and once_cell.
    sources = {path.relative_to(directory).as_posix(): path for path in directory.rglob("*")
               if path.is_file() and LEGAL_FILENAME.match(path.name)}
    if package["license_file"]:
        path = package["license_file"]
        sources[path] = directory / path
    for fallback in fallbacks:
        if label in fallback["packages"]:
            for filename in fallback["files"]:
                path = FALLBACK_LICENSES / fallback["directory"] / filename
                origins = f"{fallback['source']}/{filename}"
                sources[f"{filename} ({origins})"] = path
    if label == "r-efi 6.0.0":
        # Upstream offers a choice of licenses and records copyrights in AUTHORS.
        sources["AUTHORS"] = directory / "AUTHORS"
        sources["Apache-2.0 (selected from upstream's license options)"] = ROOT / "LICENSE-APACHE"
    if not sources:
        raise ValueError(f"Missing license texts for {label}; add the pinned upstream files")
    return sources


def render_notices() -> str:
    metadata = json.loads(
        subprocess.check_output(
            ["cargo", "metadata", "--locked", "--format-version", "1"],
            cwd=ROOT,
            text=True,
        )
    )
    workspace_ids = set(metadata["workspace_members"])
    crates: dict[tuple[str, str], tuple[str, str]] = {}
    texts = defaultdict(list)
    fallbacks = json.loads((FALLBACK_LICENSES / "sources.json").read_text(encoding="utf-8"))
    for pkg in sorted(metadata["packages"], key=lambda pkg: (pkg["name"], pkg["version"])):
        if pkg["id"] in workspace_ids:
            continue
        name = pkg["name"]
        version = pkg["version"]
        lic = CLARIFIED_LICENSES.get(name) or pkg.get("license") or pkg.get("license_file") or "UNKNOWN"
        repo = pkg.get("repository") or pkg.get("homepage") or ""
        crates[(name, version)] = (lic, repo)
        for source, path in sorted(packaged_license_texts(pkg, fallbacks).items()):
            contents = "\n".join(line.rstrip() for line in path.read_text(encoding="utf-8-sig").splitlines()).strip()
            if not contents:
                raise ValueError(f"Empty license text for {name} {version}: {source}")
            texts[contents].append(f"{name} {version} / {source}")

    lines = [
        "OpenFood SDK — Third-Party Software Notices",
        "===========================================",
        "",
        "This file summarizes third-party components used by OpenFood SDK source",
        "packages and prebuilt native/WebAssembly artifacts.",
        "",
        "Notes on Binary & Weak-Copyleft Notices:",
        "- Section 3 reproduces the locked crates' license, notice and copyright texts,",
        "  including vendored code. Identical texts are grouped and crate archives that",
        "  omit texts use copies from their pinned upstream source.",
        "- `uniffi` crates (MPL-2.0) are used in prebuilt FFI bridges (`bindings/uniffi`)",
        "  for Swift and Kotlin/Java artifacts, and are NOT dependencies of the 6",
        "  publishable Rust crates (`openfood`, `openfood-types`, `openfood-core`,",
        "  `openfood-provider`, `openfood-off`, `openfood-usda`). Upstream source:",
        "  https://github.com/mozilla/uniffi-rs",
        "- Official food data sources (Open Food Facts ODbL, USDA FoodData Central CC0-1.0)",
        "  retain their own terms; see docs/security-license-compliance.md.",
        "",
        f"1. Locked Rust Crate Dependencies ({len(crates)} packages from Cargo.lock)",
        "-----------------------------------------------------------------------",
    ]
    for (name, version), (lic, repo) in sorted(crates.items()):
        entry = f"- {name} {version} — {lic}"
        if repo:
            entry += f" ({repo})"
        lines.append(entry)

    lines.extend(["", "2. Language Runtime / Packaging Dependencies", "--------------------------------------------"])
    for ecosystem, deps in NON_RUST_RUNTIMES:
        lines.append(f"[{ecosystem}]")
        for name, version, lic, url in deps:
            lines.append(f"- {name} {version} — {lic} ({url})")
        lines.append("")

    lines.extend([
        "3. Required Binary License & Copyright Texts",
        "--------------------------------------------",
    ])
    for contents, sources in texts.items():
        lines.extend(f"[{source}]" for source in sources)
        lines.append(contents)
        lines.append("")

    return "\n".join(lines).rstrip() + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--check", action="store_true", help="Verify output matches generated notices.")
    args = parser.parse_args()

    rendered = render_notices()
    output_path = args.output if args.output.is_absolute() else (ROOT / args.output)
    targets = [output_path]
    if args.output == DEFAULT_OUTPUT:
        targets.extend(MIRRORED_OUTPUTS)
    if args.check:
        for target in targets:
            if not target.is_file():
                print(f"Missing third-party notices file: {target}", file=sys.stderr)
                return 1
            existing = target.read_text(encoding="utf-8")
            if existing != rendered:
                print(f"Stale third-party notices in {target}; run scripts/package/third-party-notices.py", file=sys.stderr)
                return 1
            print(f"Verified {target} matches Cargo.lock cleanly.")
        return 0

    for target in targets:
        target.write_text(rendered, encoding="utf-8")
        print(f"Wrote {target}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
