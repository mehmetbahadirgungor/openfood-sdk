#!/usr/bin/env python3
"""Measure Dart SDK source coverage across the native and browser packages."""

import json
import os
import pathlib
import shutil
import subprocess
import tempfile

from coverage_reports import enforce, verify_inventory
from measure_js_coverage import ROOT, collect_ranges, line_coverage, resolve_executable, run_browser

MODULES = {"openfood": "openfood_dart_bridge", "openfood_off": "openfood_off_web", "openfood_usda": "openfood_usda_web"}
NATIVE = {"openfood": "openfood_dart_bridge", "openfood_off": "openfood_off_native", "openfood_usda": "openfood_usda_native"}
PACKAGES = ROOT / "packages/dart"
FIXTURE = ROOT / "tests/integration/dart-packages"
SCRIPTS = ROOT / "scripts/test/coverage"
PASS = "PASS independent OFF and USDA Dart Web archives"


def run(*command, cwd=ROOT, **options):
    return subprocess.run(command, cwd=cwd, check=True, **options)


def stage_packages(project: pathlib.Path, dart: str, native: pathlib.Path | None = None) -> pathlib.Path:
    project.mkdir()
    packages = {}
    for name in MODULES:
        dest = project / "packages" / name
        shutil.copytree(PACKAGES / name / "lib", dest / "lib")
        shutil.copy2(PACKAGES / name / "pubspec.yaml", dest)
        if native is not None:
            libdir = dest / "lib/src/native/linux_x64"
            libdir.mkdir(parents=True)
            shutil.copy2(native / f"lib{NATIVE[name]}.so", libdir)
        packages[name] = {"path": f"packages/{name}"}
    pubspec = {"name": "openfood_coverage", "publish_to": "none", "environment": {"sdk": ">=3.10.0 <4.0.0"},
               "dependencies": packages, "dependency_overrides": packages,
               "dev_dependencies": {"test": "1.31.1", "coverage": "1.16.0"}}
    (project / "pubspec.yaml").write_text(json.dumps(pubspec), encoding="utf-8")
    run(dart, "pub", "get", "--offline", cwd=project)
    return project / ".dart_tool/package_config.json"


def measure_browser(project: pathlib.Path, site: pathlib.Path, dart: str, bindgen: str,
                    chromium: str, binaries: pathlib.Path, coverage: pathlib.Path,
                    profile_output: pathlib.Path | None = None) -> dict[str, list]:
    package_config = project / ".dart_tool/package_config.json"
    site.mkdir()
    assets = site / "pkg"
    assets.mkdir()
    shutil.copy2(PACKAGES / "openfood/test/browser/index.html", site)
    shutil.copy2(FIXTURE / "web_start.mjs", site / "start.mjs")
    shutil.copy2(ROOT / "tests/fixtures/off/product.json", site)
    shutil.copy2(ROOT / "tests/fixtures/usda/foundation-detail.json", site)
    urls = {}
    for name, stem in MODULES.items():
        loader = PACKAGES / name / "web"
        for module in loader.glob("*.mjs"):
            shutil.copy2(module, assets)
        flags = ("--keep-lld-exports",) if profile_output is not None else ()
        run(bindgen, "--target", "web", "--no-typescript", *flags, "--out-dir", assets, binaries / f"{stem}.wasm")
        urls[stem] = f"/pkg/{stem}.js"
    compiled = site / "main.dart.js"
    run(dart, "compile", "js", f"--packages={package_config}", "-O0", "-o", compiled, FIXTURE / "web.dart")
    traces = run_browser(site, chromium, PASS, wasm_modules=urls if profile_output is not None else None,
                         output=profile_output)
    compiled_traces = [trace for trace in traces if trace["url"].endswith("/main.dart.js")]
    input_path = site / "dart-v8.json"
    input_path.write_text(json.dumps(compiled_traces), encoding="utf-8")
    run(dart, f"--packages={package_config}", SCRIPTS / "convert_dart_browser_coverage.dart",
        input_path, compiled, package_config, coverage / "browser.json")
    bootstrap_traces: dict[str, list] = {}
    collect_ranges(traces, lambda url: url.partition("/pkg/")[2] or None, bootstrap_traces)
    return bootstrap_traces


def dart_lines(coverage: pathlib.Path) -> dict[str, dict[int, int]]:
    sources = {}
    for report in coverage.rglob("*.json"):
        for entry in json.loads(report.read_text(encoding="utf-8"))["coverage"]:
            source = entry["source"]
            if not source.startswith(tuple(f"package:{name}/" for name in MODULES)):
                continue
            lines = sources.setdefault(source, {})
            values = entry["hits"]
            for line, hit in zip(values[::2], values[1::2], strict=True):
                lines[line] = max(lines.get(line, 0), hit)
    return sources


def report_coverage(coverage: pathlib.Path, bootstrap_traces: dict[str, list]) -> None:
    expected = {
        f"package:{name}/{path.relative_to(PACKAGES / name / 'lib').as_posix()}"
        for name in MODULES for path in (PACKAGES / name / "lib").rglob("*.dart")
        if "generated" not in path.parts and path != PACKAGES / "openfood/lib/openfood.dart"
    }
    sources = dart_lines(coverage)
    verify_inventory(expected, {source for source, counts in sources.items() if counts}, "Dart")
    covered = total = 0
    for uri in sorted(expected):
        lines = sources[uri]
        hits = sum(count > 0 for count in lines.values())
        print(f"  {uri}: {hits}/{len(lines)}")
        covered += hits
        total += len(lines)
    for name in MODULES:
        for bootstrap in sorted((PACKAGES / name / "web").glob("*.mjs")):
            hits, lines = line_coverage(bootstrap.read_text(encoding="utf-8"), bootstrap_traces.get(bootstrap.name, []))
            if not lines:
                raise ValueError(f"No coverage for Dart production browser bootstrap {bootstrap}")
            print(f"  {bootstrap.relative_to(ROOT)}: {hits}/{lines}")
            covered += hits
            total += lines
    enforce("Dart production", covered, total)


def main() -> None:
    dart = resolve_executable(("DART",), ("dart",), None, "Dart SDK")
    bindgen = resolve_executable(("WASM_BINDGEN",), ("wasm-bindgen",),
                                ROOT / "target/openfood-tools/wasm-bindgen-0.2.130/bin/wasm-bindgen", "wasm-bindgen")
    chromium = resolve_executable(("CHROMIUM_BIN",), ("chromium", "chromium-browser", "google-chrome"), None, "Chromium")
    target = (ROOT / os.environ.get("CARGO_TARGET_DIR", "target")).resolve()
    run("cargo", "build", "--locked", *(arg for name in NATIVE.values() for arg in ("-p", name.replace("_", "-"))))
    run("cargo", "build", "--locked", "--release", "--target", "wasm32-unknown-unknown",
        *(arg for name in MODULES.values() for arg in ("-p", name.replace("_", "-"))))
    native = target / "debug"
    with tempfile.TemporaryDirectory(prefix="openfood-dart-coverage-") as directory:
        work = pathlib.Path(directory)
        project = work / "project"
        coverage = work / "profiles"
        coverage.mkdir()
        stage_packages(project, dart, native)
        test = project / "test"
        test.mkdir()
        shutil.copy2(FIXTURE / "providers.dart", test)
        shutil.copy2(SCRIPTS / "dart_providers_test.dart", test)
        env = {**os.environ, "OPENFOOD_DART_LIBRARY": str(native / "libopenfood_dart_bridge.so"),
               "OPENFOOD_OFF_LIBRARY": str(native / "libopenfood_off_native.so"),
               "OPENFOOD_USDA_LIBRARY": str(native / "libopenfood_usda_native.so")}
        run(dart, "pub", "get", "--offline", cwd=PACKAGES / "openfood")
        run(dart, "test", f"--coverage={coverage / 'core'}", env=env, cwd=PACKAGES / "openfood")
        run(dart, "test", f"--coverage={coverage / 'providers'}", env=env, cwd=project)
        bootstrap = measure_browser(project, work / "site", dart, bindgen, chromium,
                                    target / "wasm32-unknown-unknown/release", coverage)
        report_coverage(coverage, bootstrap)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError) as error:
        raise SystemExit(str(error)) from error
