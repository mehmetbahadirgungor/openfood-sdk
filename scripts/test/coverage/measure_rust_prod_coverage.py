#!/usr/bin/env python3
"""Measure production-only Rust line coverage across workspace, native provider, and Dart bridge tests.

Uses an isolated CARGO_TARGET_DIR with `cargo llvm-cov --no-cfg-coverage` and filters out:
- Non-`src/` files (integration tests, examples, benchmarks)
- Inline `#[cfg(test)]` / `#[cfg(all(test, ...))]` items inside `src/**/*.rs`
- Flutter Rust Bridge generated code (`frb_generated.rs`)

Browser-only sources are measured separately by measure_wasm_coverage.py.
"""

import argparse
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[3]

# (crate_name, rel_dir, min_prod_percent)
CRATE_SPECS: tuple[tuple[str, str, float], ...] = (
    ("openfood-types", "crates/openfood-types", 90.0),
    ("openfood-provider", "crates/openfood-provider", 90.0),
    ("openfood-core", "crates/openfood-core", 90.0),
    ("openfood-off", "crates/providers/openfood-off", 85.0),
    ("openfood-usda", "crates/providers/openfood-usda", 85.0),
    ("openfood-provider-wire", "bindings/provider-wire", 80.0),
    ("openfood-client-wire", "bindings/client-wire", 80.0),
    ("openfood-provider-native", "bindings/provider-native", 80.0),
    ("openfood-off-native", "bindings/provider-native/off", 80.0),
    ("openfood-usda-native", "bindings/provider-native/usda", 80.0),
    ("openfood-dart-bridge", "bindings/dart", 80.0),
)

BRIDGE_SPECS = {
    name: (f"openfood-{name}", f"bindings/{name}", 80.0)
    for name in ("csharp", "uniffi", "python", "javascript")
}

NATIVE_EXCLUSIONS = {
    # Module declarations and re-exports with no executable production code.
    "bindings/client-wire/src/lib.rs",
    "bindings/dart/src/lib.rs",
    "bindings/javascript/src/lib.rs",
    "bindings/provider-native/src/lib.rs",
    "crates/openfood-core/src/lib.rs",
    "crates/openfood-types/src/lib.rs",
    # Generated binding, developer-only generator and browser-only implementations.
    "bindings/dart/src/frb_generated.rs",
    "bindings/uniffi/src/bin/openfood-bindgen.rs",
    "crates/openfood-core/src/transport/browser.rs",
    "bindings/dart/src/web_provider.rs",
    "bindings/javascript/src/web.rs",
    "bindings/javascript/src/web/wasm_callback.rs",
    "bindings/javascript/src/web/wasm_provider.rs",
}

_CFG_TEST_RE = re.compile(r"^\s*#\[cfg\(\s*(?:test|all\(\s*test\b.*\))\s*\)\]\s*$")


def _raw_string_end(text: str, pos: int) -> int | None:
    """If `pos` starts a Rust raw string (`r"..."` or `r#"... "#` or `br#"..."#`), return closing end index."""
    n = len(text)
    if pos >= n:
        return None
    if text[pos] == "b" and pos + 1 < n and text[pos + 1] == "r":
        i = pos + 2
    elif text[pos] == "r":
        i = pos + 1
    else:
        return None
    hashes = 0
    while i < n and text[i] == "#":
        hashes += 1
        i += 1
    if i >= n or text[i] != '"':
        return None
    i += 1
    closing = '"' + ("#" * hashes)
    end = text.find(closing, i)
    return n if end == -1 else end + len(closing)


def attributed_regions(path: pathlib.Path, attribute: re.Pattern[str]) -> list[range]:
    """Return 1-based line ranges of Rust items with this attribute."""
    text = path.read_text(encoding="utf-8")
    lines = text.splitlines(keepends=True)
    line_starts = [0]
    for line in lines:
        line_starts.append(line_starts[-1] + len(line))

    def offset_to_line(offset: int) -> int:
        # Binary search 1-based line number for `offset`.
        lo, hi = 0, len(lines) - 1
        while lo <= hi:
            mid = (lo + hi) // 2
            if line_starts[mid] <= offset < line_starts[mid + 1]:
                return mid + 1
            if offset < line_starts[mid]:
                hi = mid - 1
            else:
                lo = mid + 1
        return len(lines)

    regions = []
    n = len(text)
    idx = 0
    while idx < len(lines):
        if not attribute.match(lines[idx]):
            idx += 1
            continue
        start_line = idx + 1
        pos = line_starts[idx + 1]
        depth = 0
        found_brace = False
        end_line = start_line
        while pos < n:
            ch = text[pos]
            if text.startswith("//", pos):
                nl = text.find("\n", pos)
                pos = n if nl == -1 else nl + 1
                continue
            if text.startswith("/*", pos):
                block_depth = 1
                pos += 2
                while pos < n and block_depth > 0:
                    if text.startswith("/*", pos):
                        block_depth += 1
                        pos += 2
                    elif text.startswith("*/", pos):
                        block_depth -= 1
                        pos += 2
                    else:
                        pos += 1
                continue
            raw_end = _raw_string_end(text, pos)
            if raw_end is not None:
                pos = raw_end
                continue
            if ch == '"':
                pos += 1
                while pos < n:
                    if text[pos] == "\\":
                        pos += 2
                        continue
                    if text[pos] == '"':
                        pos += 1
                        break
                    pos += 1
                continue
            if ch == "'":
                # Distinguish char literals ('a', '\'', '{', '\u{7B}') from lifetimes ('a).
                if pos + 2 < n and text[pos + 1] == "\\" and pos + 2 < n:
                    # Escaped char literal ends at next unescaped single quote on same line.
                    q = text.find("'", pos + 3)
                    nl = text.find("\n", pos)
                    if q != -1 and (nl == -1 or q < nl):
                        pos = q + 1
                        continue
                elif pos + 2 < n and text[pos + 2] == "'":
                    pos += 3
                    continue
                pos += 1
                continue
            if ch == "{":
                depth += 1
                found_brace = True
            elif ch == "}":
                depth -= 1
                if found_brace and depth <= 0:
                    end_line = offset_to_line(pos)
                    break
            elif ch == ";" and not found_brace:
                end_line = offset_to_line(pos)
                break
            pos += 1
        else:
            end_line = len(lines)
        regions.append(range(start_line, end_line + 1))
        idx = end_line
    return regions


def attributed_lines(path: pathlib.Path, attribute: re.Pattern[str]) -> set[int]:
    return {line for region in attributed_regions(path, attribute) for line in region}


def test_only_lines(path: pathlib.Path) -> set[int]:
    return attributed_lines(path, _CFG_TEST_RE)


def read_lcov(lcov_path: pathlib.Path, root: pathlib.Path) -> dict[pathlib.Path, dict[int, int]]:
    files: dict[pathlib.Path, dict[int, int]] = {}
    lines: dict[int, int] | None = None
    for raw in lcov_path.read_text(encoding="utf-8").splitlines():
        if raw.startswith("SF:"):
            raw_path = pathlib.Path(raw[3:])
            lines = files.setdefault((root / raw_path).resolve(), {})
        elif raw.startswith("DA:") and lines is not None:
            line, hits = map(int, raw[3:].split(",")[:2])
            lines[line] = max(hits, lines.get(line, 0))
        elif raw == "end_of_record":
            lines = None
    return files


def production_lines(path: pathlib.Path, file_hits: dict[int, int]) -> dict[int, int]:
    excluded = test_only_lines(path)
    return {line: hits for line, hits in file_hits.items() if line not in excluded}


def native_inventory(root: pathlib.Path, relative: str) -> set[pathlib.Path]:
    return {
        path.resolve() for path in (root / relative / "src").rglob("*.rs")
        if path.relative_to(root).as_posix() not in NATIVE_EXCLUSIONS
    }


def covered_lines(files: dict[pathlib.Path, dict[int, int]], inventory: set[pathlib.Path]) -> tuple[int, int]:
    covered = total = 0
    for path in sorted(inventory):
        lines = production_lines(path, files.get(path, {}))
        if not lines:
            raise ValueError(f"No executable Rust coverage data for required production file: {path}")
        covered += sum(hits > 0 for hits in lines.values())
        total += len(lines)
    return covered, total


def require_tool(cmd: str, label: str, env_var: str | None = None) -> str:
    candidate = os.environ.get(env_var) if env_var else None
    val = candidate or cmd
    resolved = shutil.which(val) if os.sep not in val else (val if os.access(val, os.X_OK) else None)
    if not resolved:
        hint = f"Set {env_var} or install {label} on PATH." if env_var else f"Install {label} on PATH."
        raise SystemExit(f"Missing prerequisite: {label}. {hint}")
    return os.path.abspath(resolved)


def collect_workspace_lcov(lcov_out: pathlib.Path) -> None:
    cargo = require_tool("cargo", "Rust cargo toolchain")
    llvm_cov_check = subprocess.run([cargo, "llvm-cov", "--version"], capture_output=True, text=True)
    if llvm_cov_check.returncode != 0:
        raise SystemExit("Missing prerequisite: cargo-llvm-cov (`cargo llvm-cov --version` failed).")
    dart = require_tool("dart", "Dart SDK (for scripts/test/dart-native.sh)", env_var="DART")

    with tempfile.TemporaryDirectory() as tmp:
        work = pathlib.Path(tmp)
        env = os.environ.copy()
        env["CARGO_TARGET_DIR"] = str(work / "target")
        env_proc = subprocess.run(
            [cargo, "llvm-cov", "show-env", "--no-cfg-coverage"],
            cwd=ROOT,
            env=env,
            capture_output=True,
            text=True,
            check=True,
        )
        for line in env_proc.stdout.splitlines():
            m = re.match(r"^(?:export\s+)?([A-Za-z0-9_]+)=(.*)$", line.strip())
            if m:
                val = m.group(2).strip()
                if (val.startswith("'") and val.endswith("'")) or (val.startswith('"') and val.endswith('"')):
                    val = val[1:-1]
                env[m.group(1)] = val

        subprocess.run([cargo, "llvm-cov", "clean", "--workspace"], cwd=ROOT, env=env, check=True)
        subprocess.run([cargo, "test", "--locked", "--workspace", "--all-targets"], cwd=ROOT, env=env, check=True)
        subprocess.run([cargo, "test", "--locked", "-p", "openfood-client-wire", "--all-features"], cwd=ROOT, env=env, check=True)
        subprocess.run(["bash", "scripts/test/provider-native.sh"], cwd=ROOT, env=env, check=True)

        dart_env = env.copy()
        dart_env["DART"] = dart
        subprocess.run(["bash", "scripts/test/dart-native.sh"], cwd=ROOT, env=dart_env, check=True)

        subprocess.run(
            [
                cargo,
                "llvm-cov",
                "report",
                "--lcov",
                "--output-path",
                str(lcov_out),
                "--ignore-filename-regex",
                r"frb_generated\.rs",
            ],
            cwd=ROOT,
            env=env,
            check=True,
        )


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=(
            "Measure production-only Rust line coverage across workspace crates, native provider tests, "
            "and Dart bridge tests, enforcing tier thresholds (90%% core/types/provider, 85%% adapters, 80%% bridges)."
        ),
    )
    parser.add_argument(
        "--lcov-file",
        type=pathlib.Path,
        help="Evaluate an existing LCOV export instead of rebuilding and re-running instrumented Rust tests.",
    )
    parser.add_argument("--bridge", choices=BRIDGE_SPECS, help="Evaluate the selected native foreign-harness bridge LCOV export.")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    if args.bridge and args.lcov_file is None:
        raise SystemExit("--bridge requires a foreign-harness --lcov-file")
    specs = [BRIDGE_SPECS[args.bridge]] if args.bridge else CRATE_SPECS
    with tempfile.TemporaryDirectory() as tmp:
        if args.lcov_file is not None:
            if not args.lcov_file.is_file():
                raise SystemExit(f"LCOV file not found: {args.lcov_file}")
            lcov_path = args.lcov_file
        else:
            lcov_path = pathlib.Path(tmp) / "workspace.lcov"
            collect_workspace_lcov(lcov_path)

        files = read_lcov(lcov_path, ROOT)
        print(f"{'Crate':28s} {'Prod Lines':>14s} {'Prod %':>8s} {'Req %':>7s} {'Status':>7s}")
        print("-" * 70)
        failures: list[str] = []
        for name, relative, required in specs:
            try:
                cp, tp = covered_lines(files, native_inventory(ROOT, relative))
            except ValueError as error:
                failures.append(f"{name}: {error}")
                continue
            pp = (100.0 * cp / tp) if tp else 0.0
            ok = tp > 0 and pp >= required
            status = "PASS" if ok else "FAIL"
            if not ok:
                failures.append(f"{name} ({pp:.2f}% < {required:.0f}%, lines={cp}/{tp})")
            print(f"{name:28s} {cp:6d}/{tp:<7d} {pp:7.2f}% {required:6.0f}% {status:>7s}")

        if failures:
            print("FAIL: Threshold check failed for: " + ", ".join(failures), file=sys.stderr)
            return 1
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
