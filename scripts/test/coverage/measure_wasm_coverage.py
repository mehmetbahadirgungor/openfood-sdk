#!/usr/bin/env python3
"""Measure Rust source coverage from real browser Wasm modules."""

import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import tempfile

from coverage_reports import enforce
from measure_dart_coverage import measure_browser, stage_packages
from measure_js_coverage import PACKAGE_NAMES, ROOT, resolve_executable, run_browser
from measure_rust_prod_coverage import attributed_regions, covered_lines, production_lines, read_lcov

TOOLCHAIN = "+1.96.0"
TARGET = "wasm32-unknown-unknown"
MODULES = {
    "openfood": "openfood_javascript",
    "openfood-off": "openfood_off_web",
    "openfood-usda": "openfood_usda_web",
}
FLAGS = ["-Cinstrument-coverage", "-Zno-profiler-runtime", "-Clink-arg=--no-gc-sections"]
WASM_CFG = re.compile(r'^\s*#\[cfg\(target_arch\s*=\s*"wasm32"\)\]\s*$')


def run(*command, **options):
    return subprocess.run(command, cwd=ROOT, check=True, **options)


def one_artifact(directory: pathlib.Path, pattern: str) -> pathlib.Path:
    files = sorted(directory.glob(pattern))
    if len(files) != 1:
        raise ValueError(f"Expected one {pattern} artifact in {directory}, found {len(files)}")
    return files[0]


def compiled_artifacts(output: str) -> tuple[pathlib.Path, pathlib.Path]:
    core = []
    minicov = []
    for line in output.splitlines():
        if not line.startswith("{"):
            print(line)
            continue
        record = json.loads(line)
        if record.get("reason") != "compiler-artifact":
            continue
        if record["target"]["name"] == "openfood_core" and record["profile"]["test"]:
            core.append(record["executable"])
        if record["target"]["name"] == "minicov":
            minicov.extend(file for file in record["filenames"] if file.endswith(".rlib"))
    if len(core) != 1 or len(minicov) != 1:
        raise ValueError("Cargo did not identify the browser test binary and minicov profiler library")
    return pathlib.Path(core[0]), pathlib.Path(minicov[0])


def build_env(target: pathlib.Path, flags: list[str]) -> dict[str, str]:
    return {
        **os.environ,
        "RUSTC_BOOTSTRAP": "1",  # Use the pinned LLVM profile format and the locked minicov runtime.
        "CARGO_TARGET_DIR": str(target),
        "CARGO_ENCODED_RUSTFLAGS": "\x1f".join(flags),
        "CARGO_PROFILE_RELEASE_STRIP": "none",
        "TMPDIR": "/tmp",  # The browser's own profile socket needs a short path.
    }


def export_lcov(llvm: pathlib.Path, raw: list[pathlib.Path], binary: pathlib.Path,
                work: pathlib.Path, label: str) -> dict[pathlib.Path, dict[int, int]]:
    profile = work / f"{label}.profdata"
    report = work / f"{label}.lcov"
    run(llvm / "llvm-profdata", "merge", "-sparse", *raw, "-o", profile)
    with report.open("w", encoding="utf-8") as output:
        run(llvm / "llvm-cov", "export", "--format=lcov", f"--instr-profile={profile}", binary, stdout=output)
    return read_lcov(report, ROOT)


def copy_js_fixture(site: pathlib.Path, tsc: str, bindgen: str, binaries: pathlib.Path) -> dict[str, str]:
    tests = ROOT / "packages/javascript/openfood/tests"
    shutil.copy2(tests / "browser.html", site / "index.html")
    shutil.copy2(tests / "browser-smoke.mjs", site)
    shutil.copy2(ROOT / "tests/fixtures/off/product.json", site)
    shutil.copy2(ROOT / "tests/fixtures/usda/foundation-detail.json", site)
    module_urls = {}
    for package in PACKAGE_NAMES:
        staging = site / "node_modules" / package
        stem = MODULES[package]
        output = staging / "wasm"
        output.mkdir(parents=True)
        shutil.copy2(ROOT / "packages/javascript" / package / "browser.mjs", staging)
        run(bindgen, "--target", "web", "--no-typescript", "--keep-lld-exports", "--out-dir", output,
            binaries / f"{stem}.wasm")
        module_urls[stem] = f"/node_modules/{package}/wasm/{stem}.js"
    run(tsc, "--project", "packages/javascript/openfood/tsconfig.json", "--outDir",
        site / "node_modules/openfood/dist")
    return module_urls


def merge_reports(*reports: dict[pathlib.Path, dict[int, int]]) -> dict[pathlib.Path, dict[int, int]]:
    result: dict[pathlib.Path, dict[int, int]] = {}
    for report in reports:
        for source, counts in report.items():
            lines = result.setdefault(source, {})
            for line, count in counts.items():
                lines[line] = max(count, lines.get(line, 0))
    return result


def wasm_group(label: str, report: dict, inventory: set[pathlib.Path], floor: float) -> None:
    group_covered = group_total = 0
    for path in sorted(inventory):
        covered, total = covered_lines(report, {path})
        print(f"  {path.relative_to(ROOT)}: {covered}/{total}")
        group_covered += covered
        group_total += total
    try:
        enforce(label, group_covered, group_total, minimum=floor)
    except ValueError:
        for path in sorted(inventory):
            missed = [line for line, hits in production_lines(path, report[path]).items() if not hits]
            if missed:
                print(f"  Uncovered {path.relative_to(ROOT)}: {','.join(map(str, sorted(missed)))}")
        raise


def dart_browser_scope(report: dict[pathlib.Path, dict[int, int]]) -> dict[pathlib.Path, dict[int, int]]:
    source = ROOT / "bindings/dart/src"
    browser_files = (source / "handle.rs", source / "web_provider.rs")
    files = {path: report.get(path, {}) for path in browser_files}
    for name in ("api.rs", "wire.rs"):
        path = source / name
        regions = attributed_regions(path, WASM_CFG)
        if not regions:
            raise ValueError(f"No browser-conditional inventory in required source: {path}")
        files[path] = {}
        for region in regions:
            lines = {line: hits for line, hits in report.get(path, {}).items() if line in region}
            if not lines:
                raise ValueError(f"No executable Rust browser coverage for {path}:{region.start}")
            files[path].update(lines)
    return files


def main() -> None:
    tools = ROOT / "target/openfood-tools/wasm-bindgen-0.2.130/bin"
    bindgen = resolve_executable(("WASM_BINDGEN",), ("wasm-bindgen",), tools / "wasm-bindgen", "wasm-bindgen")
    runner = resolve_executable(("WASM_BINDGEN_TEST_RUNNER",), ("wasm-bindgen-test-runner",),
                                pathlib.Path(bindgen).parent / "wasm-bindgen-test-runner", "wasm-bindgen-test-runner")
    tsc = resolve_executable(("TSC",), ("tsc",), None, "TypeScript compiler")
    dart = resolve_executable(("DART",), ("dart",), None, "Dart SDK")
    chromium = resolve_executable(("CHROMIUM_BIN",), ("chromium", "chromium-browser", "google-chrome"), None, "Chromium")
    driver = resolve_executable(("CHROMEDRIVER",), ("chromedriver",), None, "ChromeDriver")
    if run(bindgen, "--version", capture_output=True, text=True).stdout.strip() != "wasm-bindgen 0.2.130":
        raise ValueError("Rust Web coverage requires wasm-bindgen 0.2.130")
    if run(tsc, "--version", capture_output=True, text=True).stdout.strip() != "Version 5.9.3":
        raise ValueError("Rust Web coverage requires TypeScript 5.9.3")
    sysroot = pathlib.Path(run("rustc", TOOLCHAIN, "--print", "sysroot", capture_output=True, text=True).stdout.strip())
    version = run("rustc", TOOLCHAIN, "-vV", capture_output=True, text=True).stdout.splitlines()
    host = next(line.removeprefix("host: ") for line in version if line.startswith("host: "))
    llvm = sysroot / "lib/rustlib" / host / "bin"
    cache = (ROOT / os.environ.get("OPENFOOD_WASM_COVERAGE_BUILD_DIR", "target/coverage-wasm")).resolve()
    cache.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="openfood-wasm-coverage-") as directory:
        work = pathlib.Path(directory)
        base = cache / "core"
        core_env = build_env(base, FLAGS + ["--cfg=wasm_bindgen_unstable_test_coverage"])
        webdriver = work / "webdriver.json"
        webdriver.write_text(json.dumps({"goog:chromeOptions": {"binary": chromium,
                                                                "args": ["--disable-background-networking"]}}))
        core_env.update({
            "CARGO_TARGET_WASM32_UNKNOWN_UNKNOWN_RUNNER": runner,
            "CHROMEDRIVER": driver,
            "LLVM_PROFILE_FILE": str(work / "core-%p-%m.profraw"),
            "WASM_BINDGEN_TEST_ONLY_WEB": "1",
            "WASM_BINDGEN_TEST_TIMEOUT": "40",
            "WASM_BINDGEN_TEST_WEBDRIVER_JSON": str(webdriver),
        })
        cargo_test = run("cargo", TOOLCHAIN, "test", "--locked", "--target", TARGET, "-p", "openfood-core", "--lib",
                         "--message-format=json", "browser_fetch_streaming_and_abort",
                         env=core_env, stdout=subprocess.PIPE, text=True)
        core_binary, minicov = compiled_artifacts(cargo_test.stdout)
        core_report = export_lcov(llvm, [one_artifact(work, "core-*.profraw")],
                                  core_binary, work, "browser-transport")
        hook_source = ROOT / "scripts/test/coverage/wasm_profile.rs"
        fingerprint = hashlib.sha256(hook_source.read_bytes() + str(minicov).encode()).hexdigest()[:16]
        profile_hook = cache / f"profile-{fingerprint}.o"
        if not profile_hook.is_file():
            temporary_hook = work / "profile.o"
            run("rustc", TOOLCHAIN, "--edition=2024", "--target", TARGET, "--crate-type=rlib", "--emit=obj",
                "--extern", f"minicov={minicov}", "-o", temporary_hook, hook_source)
            shutil.move(temporary_hook, profile_hook)
        modules = cache / "modules"
        module_env = build_env(modules, FLAGS + ["-Clink-arg=--export=openfood_wasm_coverage",
                                                f"-Clink-arg={profile_hook}", f"-Clink-arg={minicov}"])
        run("cargo", TOOLCHAIN, "build", "--locked", "--release", "--target", TARGET,
            "-p", "openfood-javascript", "-p", "openfood-dart-bridge", "-p", "openfood-off-web",
            "-p", "openfood-usda-web", env=module_env)
        binaries = modules / TARGET / "release"
        site = work / "js"
        site.mkdir()
        urls = copy_js_fixture(site, tsc, bindgen, binaries)
        js_profiles = work / "js-profiles"
        js_profiles.mkdir()
        run_browser(site, chromium, wasm_modules=urls, output=js_profiles)

        dart_project = work / "dart-project"
        dart_profiles = work / "dart-profiles"
        dart_profiles.mkdir()
        stage_packages(dart_project, dart)
        measure_browser(dart_project, work / "dart-site", dart, bindgen, chromium, binaries, dart_profiles, dart_profiles)

        profiles = {stem: list(work.glob(f"*-profiles/{stem}.profraw")) for stem in (*urls, "openfood_dart_bridge")}
        reports = {stem: export_lcov(llvm, raw, binaries / f"{stem}.wasm", work, stem) for stem, raw in profiles.items()}

        js_source = ROOT / "bindings/javascript/src"
        dart_scope = dart_browser_scope(reports["openfood_dart_bridge"])
        providers = ROOT / "bindings/provider-web"
        groups = [
            ("Rust browser transport", core_report, {ROOT / "crates/openfood-core/src/transport/browser.rs"}, 90.0),
            ("JavaScript Wasm bridge", reports["openfood_javascript"], {js_source / "web.rs", *js_source.joinpath("web").rglob("*.rs")}, 80.0),
            ("Dart Wasm bridge", dart_scope, set(dart_scope), 80.0),
            ("Browser client-wire diagnostics", merge_reports(reports["openfood_javascript"], reports["openfood_dart_bridge"]),
             {ROOT / "bindings/client-wire/src/diagnostics.rs"}, 80.0),
            ("Web provider ABI", merge_reports(reports["openfood_off_web"], reports["openfood_usda_web"]),
             set((providers / "src").rglob("*.rs")), 80.0),
            ("OFF Web provider entry", reports["openfood_off_web"], set((providers / "off/src").rglob("*.rs")), 80.0),
            ("USDA Web provider entry", reports["openfood_usda_web"], set((providers / "usda/src").rglob("*.rs")), 80.0),
        ]
        failures = []
        for label, report, inventory, floor in groups:
            try:
                wasm_group(label, report, inventory, floor)
            except ValueError as error:
                failures.append(str(error))
        if failures:
            raise ValueError("; ".join(failures))


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError) as error:
        raise SystemExit(str(error)) from error
