#!/usr/bin/env python3
"""Measure production-only Rust line coverage across workspace, native provider, and Dart bridge tests.

Uses an isolated CARGO_TARGET_DIR with `cargo llvm-cov --no-cfg-coverage` and filters out:
- Non-`src/` files (integration tests, examples, benchmarks)
- Inline `#[cfg(test)]` / `#[cfg(all(test, ...))]` items inside `src/**/*.rs`
- Flutter Rust Bridge generated code (`frb_generated.rs`)

Note: `wasm32-unknown-unknown` targets cannot be source-instrumented because the Rust toolchain lacks
`profiler_builtins` on `wasm32-unknown-unknown`. Browser runtime coverage is verified via `measure_js_coverage.py`.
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
    ("openfood-dart-bridge", "bindings/dart", 80.0),
)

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


def test_only_lines(path: pathlib.Path) -> set[int]:
    """Return 1-based line numbers belonging to `#[cfg(test)]` / `#[cfg(all(test, ...))]` items."""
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

    excluded: set[int] = set()
    n = len(text)
    idx = 0
    while idx < len(lines):
        if not _CFG_TEST_RE.match(lines[idx]):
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
        excluded.update(range(start_line, end_line + 1))
        idx = end_line
    return excluded


def parse_lcov(lcov_path: pathlib.Path, root: pathlib.Path = ROOT) -> dict[str, list[int]]:
    stats = {name: [0, 0, 0, 0] for name, _, _ in CRATE_SPECS}  # cov_all, tot_all, cov_prod, tot_prod
    cur_crate: str | None = None
    cur_is_src = False
    cur_excluded: set[int] = set()
    resolved_crates = [(name, (root / rel).resolve()) for name, rel, _ in CRATE_SPECS]

    for raw in lcov_path.read_text(encoding="utf-8").splitlines():
        if raw.startswith("SF:"):
            raw_path = pathlib.Path(raw[3:])
            p = raw_path.resolve() if raw_path.is_absolute() else (root / raw_path).resolve()
            cur_crate = None
            cur_is_src = False
            cur_excluded = set()
            if p.name == "frb_generated.rs":
                continue
            for name, cdir in resolved_crates:
                try:
                    rel = p.relative_to(cdir)
                    cur_crate = name
                    cur_is_src = len(rel.parts) > 0 and rel.parts[0] == "src"
                    cur_excluded = test_only_lines(p) if (cur_is_src and p.exists()) else set()
                    break
                except ValueError:
                    pass
        elif raw.startswith("DA:") and cur_crate is not None:
            parts = raw[3:].split(",")
            lineno = int(parts[0])
            hits = int(parts[1])
            st = stats[cur_crate]
            st[1] += 1
            if hits > 0:
                st[0] += 1
            if cur_is_src and lineno not in cur_excluded:
                st[3] += 1
                if hits > 0:
                    st[2] += 1
        elif raw == "end_of_record":
            cur_crate = None
            cur_is_src = False
            cur_excluded = set()
    return stats


def require_tool(cmd: str, label: str, env_var: str | None = None) -> str:
    candidate = os.environ.get(env_var) if env_var else None
    val = candidate or cmd
    resolved = shutil.which(val) if os.sep not in val else (val if os.access(val, os.X_OK) else None)
    if not resolved:
        hint = f"Set {env_var} or install {label} on PATH." if env_var else f"Install {label} on PATH."
        raise SystemExit(f"Missing prerequisite: {label}. {hint}")
    return resolved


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
        dart_bin_dir = str(pathlib.Path(dart).resolve().parent)
        dart_env["PATH"] = dart_bin_dir + os.pathsep + dart_env.get("PATH", "")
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
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    with tempfile.TemporaryDirectory() as tmp:
        if args.lcov_file is not None:
            if not args.lcov_file.is_file():
                raise SystemExit(f"LCOV file not found: {args.lcov_file}")
            lcov_path = args.lcov_file
        else:
            lcov_path = pathlib.Path(tmp) / "workspace.lcov"
            collect_workspace_lcov(lcov_path)

        stats = parse_lcov(lcov_path)
        print(f"{'Crate':28s} {'Prod Lines':>14s} {'Prod %':>8s} {'Req %':>7s} {'All Lines':>14s} {'All %':>8s} {'Status':>7s}")
        print("-" * 92)
        failures: list[str] = []
        for name, _, required in CRATE_SPECS:
            ca, ta, cp, tp = stats[name]
            pp = (100.0 * cp / tp) if tp else 0.0
            pa = (100.0 * ca / ta) if ta else 0.0
            ok = tp > 0 and pp >= required
            status = "PASS" if ok else "FAIL"
            if not ok:
                failures.append(f"{name} ({pp:.2f}% < {required:.0f}%, lines={cp}/{tp})")
            print(f"{name:28s} {cp:6d}/{tp:<7d} {pp:7.2f}% {required:6.0f}% {ca:6d}/{ta:<7d} {pa:7.2f}% {status:>7s}")

        if failures:
            print("FAIL: Threshold check failed for: " + ", ".join(failures), file=sys.stderr)
            return 1
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
