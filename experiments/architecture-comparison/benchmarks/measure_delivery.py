#!/usr/bin/env python3
"""Measure representative prototype package payloads, installs, and Dart consumer builds."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]
ARCH_A = ROOT / "architecture-a"
ARCH_B = ROOT / "architecture-b"
RESULTS = ROOT / "results"
sys.path.insert(0, str(ROOT / "benchmarks"))
import run_benchmarks as bench

PYTHON_DEPENDENCIES = [
    "aiohttp==3.14.3",
    "aiohappyeyeballs==2.7.1",
    "aiosignal==1.4.0",
    "attrs==26.1.0",
    "frozenlist==1.8.0",
    "idna==3.20",
    "multidict==6.9.1",
    "propcache==0.5.4",
    "yarl==1.25.1",
]


def timed(label, command, cwd, env=None):
    start = time.perf_counter_ns()
    completed = subprocess.run(
        command,
        cwd=cwd,
        env=env,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    duration = time.perf_counter_ns() - start
    record = {"label": label, "command": list(map(str, command)), "duration_ns": duration}
    if completed.returncode:
        raise RuntimeError(
            f"{label} failed ({completed.returncode})\n"
            f"stdout:\n{completed.stdout[-5000:]}\nstderr:\n{completed.stderr[-5000:]}"
        )
    return record, completed.stdout


def save_build(record):
    path = RESULTS / "build-raw.jsonl"
    with path.open("a", encoding="utf-8") as output:
        output.write(json.dumps(record, separators=(",", ":")) + "\n")


def directory_bytes(root):
    return sum(path.stat().st_size for path in root.rglob("*") if path.is_file())


def pack_sources(root, source_paths, output):
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for source in source_paths:
            path = root / source
            if path.is_dir():
                for file in sorted(path.rglob("*")):
                    if file.is_file():
                        archive.write(file, file.relative_to(root))
            elif path.is_file():
                archive.write(path, path.relative_to(root))
    return output.stat().st_size


def package_file_bytes(package, names, python):
    script = (
        "import importlib.metadata as m,json;"
        f"names={names!r};out={{}};"
        "for_name=None\n"
        "for name in names:\n"
        " d=m.distribution(name)\n"
        " out[name]=sum((d.locate_file(f).stat().st_size for f in (d.files or []) if d.locate_file(f).is_file()),0)\n"
        "print(json.dumps(out))\n"
    )
    raw = subprocess.check_output([str(python), "-c", script], text=True)
    return json.loads(raw)


def main():
    RESULTS.mkdir(parents=True, exist_ok=True)
    output = {"host": {"platform": sys.platform, "python": sys.version}}
    output_path = RESULTS / "delivery-results.json"

    def save_output():
        output_path.write_text(json.dumps(output, indent=2) + "\n")

    with tempfile.TemporaryDirectory(prefix="openfood-delivery-measure-") as temp_name:
        temp = Path(temp_name)

        # JavaScript/TypeScript native addon and package tarballs.
        node_target = temp / "cargo-node"
        node_crate = ARCH_A / "javascript" / "native"
        record, _ = timed(
            "delivery_node_a_clean_release_build",
            [
                "cargo", "build", "--locked", "--release",
                "--manifest-path", str(node_crate / "Cargo.toml"),
                "--target-dir", str(node_target),
            ],
            REPO,
        )
        save_build(record)
        addon = node_target / "release" / "libopenfood_comparison_node.so"
        if not addon.exists():
            raise FileNotFoundError(addon)
        node_stage = temp / "node-stage"
        node_out = temp / "node-tarballs"
        node_out.mkdir()
        js_packages = {}
        for architecture in ("a", "b"):
            source = ARCH_A / "javascript" if architecture == "a" else ARCH_B / "javascript"
            stage = node_stage / architecture
            stage.mkdir(parents=True)
            filenames = (
                ["package.json", "index.mjs", "index.d.ts"]
                if architecture == "a"
                else ["package.json", "sdk.mjs", "sdk.d.mts", "index.d.ts"]
            )
            for filename in filenames:
                shutil.copy2(source / filename, stage / filename)
            if architecture == "a":
                shutil.copy2(addon, stage / "core.node")
            record, stdout = timed(
                f"delivery_node_{architecture}_pack",
                ["npm", "pack", "--json", "--ignore-scripts", "--pack-destination", str(node_out)],
                stage,
            )
            save_build(record)
            package = json.loads(stdout)[0]
            tarball = node_out / package["filename"]
            installs = []
            install_bytes = []
            for repeat in range(3):
                prefix = temp / f"npm-{architecture}-{repeat}"
                record, _ = timed(
                    f"delivery_node_{architecture}_install_{repeat + 1}",
                    [
                        "npm", "install", "--offline", "--ignore-scripts", "--no-audit",
                        "--no-fund", "--prefix", str(prefix), str(tarball),
                    ],
                    REPO,
                )
                save_build(record)
                installs.append(record["duration_ns"])
                install_bytes.append(directory_bytes(prefix / "node_modules" / package["name"]))
            js_packages[architecture] = {
                "tarball": package["filename"],
                "download_bytes": package["size"],
                "unpacked_bytes": package["unpackedSize"],
                "installed_package_bytes": install_bytes,
                "install_ns_repeated_3": installs,
                "native_addon_bytes": addon.stat().st_size if architecture == "a" else None,
            }
        output["javascript"] = js_packages
        save_output()

        # Python wheels and repeatable offline installations.
        venv = temp / "python-build-venv"
        subprocess.run([sys.executable, "-m", "venv", str(venv)], check=True)
        python = venv / "bin" / "python"
        pip = [str(python), "-m", "pip"]
        record, _ = timed(
            "delivery_python_build_tools_install",
            pip + ["install", "--disable-pip-version-check", "maturin==1.10.2", "setuptools==80.9.0"],
            REPO,
        )
        save_build(record)
        wheels = temp / "python-wheels"
        wheelhouse = temp / "python-wheelhouse"
        wheels.mkdir()
        wheelhouse.mkdir()
        python_env = os.environ.copy()
        python_env["CARGO_TARGET_DIR"] = str(temp / "cargo-python")
        record, _ = timed(
            "delivery_python_a_clean_wheel_build",
            [
                str(venv / "bin" / "maturin"), "build", "--release", "--locked",
                "--manifest-path", str(ARCH_A / "python" / "native" / "Cargo.toml"),
                "--interpreter", str(python), "--out", str(wheels),
            ],
            REPO,
            python_env,
        )
        save_build(record)
        record, _ = timed(
            "delivery_python_b_wheel_build",
            pip + [
                "wheel", "--no-deps", "--no-build-isolation",
                "--wheel-dir", str(wheels), str(ARCH_B / "python"),
            ],
            REPO,
        )
        save_build(record)
        record, _ = timed(
            "delivery_python_dependency_wheelhouse",
            pip + ["download", "--only-binary=:all:", "--dest", str(wheelhouse)] + PYTHON_DEPENDENCIES,
            REPO,
        )
        save_build(record)
        wheel_by_architecture = {
            "a": next(wheels.glob("openfood_architecture_comparison_a-*.whl")),
            "b": next(wheels.glob("openfood_architecture_comparison_b-*.whl")),
        }
        python_packages = {}
        distribution_names = {
            "a": ["openfood-architecture-comparison-a"],
            "b": ["openfood-architecture-comparison-b", "aiohttp", "aiohappyeyeballs", "aiosignal", "attrs",
                  "frozenlist", "idna", "multidict", "propcache", "yarl"],
        }
        for architecture, wheel in wheel_by_architecture.items():
            installs = []
            footprints = []
            for repeat in range(3):
                install_env_dir = temp / f"python-{architecture}-{repeat}"
                subprocess.run([sys.executable, "-m", "venv", str(install_env_dir)], check=True)
                install_python = install_env_dir / "bin" / "python"
                install_command = [
                    str(install_python), "-m", "pip", "install", "--disable-pip-version-check",
                    "--no-index", "--find-links", str(wheelhouse), str(wheel),
                ]
                if architecture == "a":
                    install_command += ["--no-deps"]
                record, _ = timed(
                    f"delivery_python_{architecture}_install_{repeat + 1}",
                    install_command,
                    REPO,
                )
                save_build(record)
                installs.append(record["duration_ns"])
                footprints.append(
                    package_file_bytes(None, distribution_names[architecture], install_python)
                )
            python_packages[architecture] = {
                "wheel": wheel.name,
                "download_bytes": wheel.stat().st_size,
                "installed_distribution_bytes_repeated_3": footprints,
                "install_ns_repeated_3": installs,
                "runtime_dependencies": PYTHON_DEPENDENCIES if architecture == "b" else [],
            }
        output["python"] = python_packages
        save_output()

        # Dart/Flutter package payloads and a release-mode consumer binary probe.
        dart_root = temp / "dart-projects"
        dart_root.mkdir()
        app, library, dart_env = bench.create_dart_a_project(
            dart_root, temp / "cargo-dart", os.environ.copy(), save_build
        )
        (app / "lib" / "consumer.dart").write_text(
            "import 'dart:io';\n"
            "import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart' "
            "show ExternalLibrary;\n"
            "import 'src/rust/api/comparison.dart';\n"
            "import 'src/rust/frb_generated.dart';\n"
            "Future<void> main() async {\n"
            "  await RustLib.init(externalLibrary: ExternalLibrary.open(Platform.environment['OPENFOOD_RUST_LIB']!));\n"
            "  final fixtureDir = Platform.environment['FIXTURES_DIR']!;\n"
            "  final result = processDocuments(offJson: File('$fixtureDir/off-apple.json').readAsStringSync(), "
            "usdaJson: File('$fixtureDir/usda-apple.json').readAsStringSync());\n"
            "  if (result.isEmpty) throw StateError('empty result');\n"
            "  stdout.writeln(result.length);\n"
            "}\n"
        )
        b_stage = temp / "dart-b-package"
        b_stage.mkdir()
        shutil.copy2(ARCH_B / "dart" / "sdk.dart", b_stage / "sdk.dart")
        shutil.copy2(ARCH_B / "dart" / "pubspec.yaml", b_stage / "pubspec.yaml")
        (b_stage / "consumer.dart").write_text(
            "import 'dart:io';\n"
            "import 'sdk.dart' as sdk;\n"
            "void main() {\n"
            "  final fixtureDir = Platform.environment['FIXTURES_DIR']!;\n"
            "  final result = sdk.processDocuments(File('$fixtureDir/off-apple.json').readAsStringSync(), "
            "File('$fixtureDir/usda-apple.json').readAsStringSync());\n"
            "  if (result.isEmpty) throw StateError('empty result');\n"
            "  stdout.writeln(result.length);\n"
            "}\n"
        )
        consumer_sizes = {}
        for architecture, source, package_root in (
            ("a", app / "lib" / "consumer.dart", app),
            ("b", b_stage / "consumer.dart", b_stage),
        ):
            executable = temp / f"dart-consumer-{architecture}"
            command = ["dart", "compile", "exe", str(source), "-o", str(executable)]
            record, _ = timed(
                f"delivery_dart_{architecture}_consumer_cold_build",
                command,
                package_root,
                dart_env,
            )
            save_build(record)
            first_build = record["duration_ns"]
            record, _ = timed(
                f"delivery_dart_{architecture}_consumer_repeat_build",
                command,
                package_root,
                dart_env,
            )
            save_build(record)
            run_env = os.environ.copy()
            run_env["FIXTURES_DIR"] = str(ROOT / "fixtures")
            if architecture == "a":
                run_env["OPENFOOD_RUST_LIB"] = str(library)
            subprocess.run([str(executable)], cwd=REPO, env=run_env, check=True, stdout=subprocess.PIPE)
            consumer_sizes[architecture] = {
                "executable_bytes": executable.stat().st_size,
                "cold_build_ns": first_build,
                "repeat_build_ns": record["duration_ns"],
            }
        a_native_bytes = library.stat().st_size
        a_generated_bytes = directory_bytes(app / "lib" / "src" / "rust")
        a_package_stage = temp / "dart-a-package"
        a_package_stage.mkdir()
        shutil.copy2(app / "pubspec.yaml", a_package_stage / "pubspec.yaml")
        shutil.copytree(app / "lib" / "src" / "rust", a_package_stage / "lib" / "src" / "rust")
        native_dir = a_package_stage / "lib" / "native"
        native_dir.mkdir(parents=True)
        shutil.copy2(library, native_dir / library.name)
        a_package_bytes = pack_sources(
            a_package_stage, ["pubspec.yaml", "lib"], temp / "dart-a-package.zip"
        )
        b_package_bytes = pack_sources(
            b_stage, ["sdk.dart", "pubspec.yaml"], temp / "dart-b-package.zip"
        )
        output["dart"] = {
            "a": {
                "native_library_bytes": a_native_bytes,
                "generated_binding_source_bytes": a_generated_bytes,
                "staged_compressed_payload_bytes": a_package_bytes,
                "consumer": consumer_sizes["a"],
            },
            "b": {
                "source_bytes": (b_stage / "sdk.dart").stat().st_size,
                "staged_compressed_payload_bytes": b_package_bytes,
                "consumer": consumer_sizes["b"],
            },
            "consumer_combined_deployable_bytes_a_exe_plus_native_library": (
                consumer_sizes["a"]["executable_bytes"] + a_native_bytes
            ),
            "consumer_executable_delta_a_combined_minus_b_bytes": (
                consumer_sizes["a"]["executable_bytes"] + a_native_bytes
                - consumer_sizes["b"]["executable_bytes"]
            ),
            "package_note": (
                "A is a staged Linux x64 generated FRB binding plus native library payload, "
                "not a published package; B is a compressed source payload."
            ),
        }
        save_output()

    print(f"Delivery measurements: {output_path}")


if __name__ == "__main__":
    main()
