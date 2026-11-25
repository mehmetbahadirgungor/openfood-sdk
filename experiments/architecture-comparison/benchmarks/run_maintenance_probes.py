#!/usr/bin/env python3
"""Apply three small maintenance changes in disposable copies and test their behavior."""

import json
import os
import shutil
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]
ARCH_A = ROOT / "architecture-a"
ARCH_B = ROOT / "architecture-b"
RESULTS = ROOT / "results"
TARGET = Path(
    os.environ.get(
        "ARCH_COMPARISON_TARGET_DIR",
        Path.home() / ".cache" / "openfood-architecture-comparison-targets",
    )
) / "cargo-node"


def replace_region(source, start, end, replacement):
    begin = source.index(start)
    finish = source.index(end, begin)
    return source[:begin] + replacement + source[finish:]


def run_timed(label, command, cwd, env=None):
    started = time.perf_counter_ns()
    completed = subprocess.run(
        command, cwd=cwd, env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE
    )
    duration = time.perf_counter_ns() - started
    if completed.returncode:
        raise RuntimeError(
            f"{label} failed ({completed.returncode})\n"
            f"stdout:\n{completed.stdout[-4000:]}\nstderr:\n{completed.stderr[-4000:]}"
        )
    return {
        "label": label,
        "command": list(map(str, command)),
        "duration_ns": duration,
        "stdout": completed.stdout[-1000:],
    }


def apply_normalization(root):
    rust_path = root / "architecture-a" / "rust-core" / "src" / "lib.rs"
    rust = rust_path.read_text()
    rust = replace_region(
        rust,
        "pub fn normalize_gtin(value: &str) -> Option<String> {",
        "\nfn parse_off",
        """pub fn normalize_gtin(value: &str) -> Option<String> {
    let digits = value
        .chars()
        .filter(|character| !character.is_ascii_whitespace() && *character != '-')
        .collect::<String>();
    if !matches!(digits.len(), 8 | 12 | 13 | 14)
        || !digits.bytes().all(|digit| digit.is_ascii_digit())
    {
        return None;
    }
    let bytes = digits.as_bytes();
    let mut total = 0;
    for (index, digit) in bytes[..bytes.len() - 1].iter().rev().enumerate() {
        total += usize::from(digit - b'0') * if index % 2 == 0 { 3 } else { 1 };
    }
    if (10 - total % 10) % 10 != usize::from(bytes[bytes.len() - 1] - b'0') {
        return None;
    }
    Some(format!("{:0>14}", digits))
}
""",
    )
    rust_path.write_text(rust)

    py_path = root / "architecture-b" / "python" / "sdk.py"
    py = py_path.read_text()
    py = replace_region(
        py,
        "def normalize_gtin(value):",
        "\n\ndef _number",
        """def normalize_gtin(value):
    if not isinstance(value, str):
        return None
    value = "".join(character for character in value if not character.isspace() and character != "-")
    if not value.isdigit() or len(value) not in {8, 12, 13, 14}:
        return None
    check = int(value[-1])
    total = sum(int(digit) * (3 if index % 2 == 0 else 1)
                for index, digit in enumerate(reversed(value[:-1])))
    if (10 - total % 10) % 10 != check:
        return None
    return value.zfill(14)
""",
    )
    py_path.write_text(py)

    js_path = root / "architecture-b" / "javascript" / "sdk.mjs"
    js = js_path.read_text()
    js = replace_region(
        js,
        "export function normalizeGtin(value) {",
        "\nfunction nutrient",
        """export function normalizeGtin(value) {
  if (typeof value !== 'string') return null;
  value = value.replace(/[\\s-]/g, '');
  if (!/^\\d+$/.test(value) || ![8, 12, 13, 14].includes(value.length)) return null;
  const digits = [...value.slice(0, -1)].reverse();
  const total = digits.reduce((sum, digit, index) => sum + Number(digit) * (index % 2 === 0 ? 3 : 1), 0);
  if ((10 - (total % 10)) % 10 !== Number(value.at(-1))) return null;
  return value.padStart(14, '0');
}
""",
    )
    js_path.write_text(js)

    dart_path = root / "architecture-b" / "dart" / "sdk.dart"
    dart = dart_path.read_text()
    dart = replace_region(
        dart,
        "String? normalizeGtin(Object? value) {",
        "\nMap<String, dynamic> _nutrient",
        """String? normalizeGtin(Object? value) {
  if (value is! String) return null;
  value = value.replaceAll(RegExp(r'[\\s-]'), '');
  if (!RegExp(r'^\\d+$').hasMatch(value)) return null;
  if (![8, 12, 13, 14].contains(value.length)) return null;
  final digits = value.substring(0, value.length - 1).split('').reversed;
  var total = 0;
  var index = 0;
  for (final digit in digits) {
    total += int.parse(digit) * (index.isEven ? 3 : 1);
    index++;
  }
  if ((10 - total % 10) % 10 != int.parse(value[value.length - 1])) return null;
  return value.padLeft(14, '0');
}
""",
    )
    dart_path.write_text(dart)


def apply_model_field(root):
    rust_path = root / "architecture-a" / "rust-core" / "src" / "lib.rs"
    rust = rust_path.read_text()
    rust = rust.replace(
        "    #[serde(default = \"default_retrieved_at\")]\n    pub retrieved_at: String,\n",
        "    #[serde(default = \"default_retrieved_at\")]\n    pub retrieved_at: String,\n"
        "    #[serde(default = \"default_source_version\")]\n    pub source_version: u8,\n",
        1,
    )
    rust = rust.replace(
        "fn default_retrieved_at() -> String {\n    RETRIEVED_AT.to_owned()\n}\n",
        "fn default_retrieved_at() -> String {\n    RETRIEVED_AT.to_owned()\n}\n\n"
        "fn default_source_version() -> u8 { 1 }\n",
        1,
    )
    rust = rust.replace(
        "            retrieved_at: RETRIEVED_AT.to_owned(),\n            nutrients,\n",
        "            retrieved_at: RETRIEVED_AT.to_owned(),\n            source_version: 1,\n            nutrients,\n",
    )
    rust_path.write_text(rust)

    for relative in (
        Path("architecture-b/python/sdk.py"),
        Path("architecture-b/javascript/sdk.mjs"),
        Path("architecture-b/dart/sdk.dart"),
    ):
        path = root / relative
        source = path.read_text()
        markers = {
            ".py": ('"retrievedAt": RETRIEVED_AT,', '"retrievedAt": RETRIEVED_AT,\n            "sourceVersion": 1,'),
            ".mjs": ("retrievedAt: RETRIEVED_AT,", "retrievedAt: RETRIEVED_AT,\n      sourceVersion: 1,"),
            ".dart": ("'retrievedAt': retrievedAt,", "'retrievedAt': retrievedAt,\n      'sourceVersion': 1,"),
        }
        old, new = markers[path.suffix]
        source = source.replace(old, new)
        path.write_text(source)
    declaration = root / "architecture-b" / "javascript" / "sdk.d.mts"
    declaration.write_text(
        declaration.read_text().replace("  retrievedAt: string;\n", "  retrievedAt: string;\n  sourceVersion: number;\n", 1)
    )
    a_declaration = root / "architecture-a" / "javascript" / "index.d.ts"
    a_declaration.write_text(
        a_declaration.read_text().replace("  retrievedAt: string;\n", "  retrievedAt: string;\n  sourceVersion: number;\n", 1)
    )


def apply_brand_bugfix(root):
    rust_path = root / "architecture-a" / "rust-core" / "src" / "lib.rs"
    rust = rust_path.read_text()
    rust = rust.replace("collections::{HashMap, VecDeque}", "collections::{HashMap, HashSet, VecDeque}", 1)
    rust = replace_region(
        rust,
        "        let brands = product",
        "\n        foods.push(Food {",
        """        let mut brands = product
            .get(\"brands\")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .split(',')
            .map(str::trim)
            .filter(|brand| !brand.is_empty())
            .map(str::to_owned)
            .collect::<Vec<_>>();
        let mut seen = HashSet::new();
        brands.retain(|brand| seen.insert(brand.clone()));
""",
    )
    rust_path.write_text(rust)

    path = root / "architecture-b" / "python" / "sdk.py"
    source = path.read_text()
    source = source.replace(
        '"brands": [part.strip() for part in product.get("brands", "").split(",") if part.strip()],',
        '"brands": list(dict.fromkeys(part.strip() for part in product.get("brands", "").split(",") if part.strip())),',
        1,
    )
    path.write_text(source)
    path = root / "architecture-b" / "javascript" / "sdk.mjs"
    source = path.read_text().replace(
        "brands: (product.brands ?? '').split(',').map((item) => item.trim()).filter(Boolean),",
        "brands: [...new Set((product.brands ?? '').split(',').map((item) => item.trim()).filter(Boolean))],",
        1,
    )
    path.write_text(source)
    path = root / "architecture-b" / "dart" / "sdk.dart"
    source = path.read_text().replace(
        "'brands': rawBrands.split(',').map((item) => item.trim()).where((item) => item.isNotEmpty).toList(),",
        "'brands': rawBrands.split(',').map((item) => item.trim()).where((item) => item.isNotEmpty).toSet().toList(),",
        1,
    )
    path.write_text(source)


def append_rust_model_test(root):
    path = root / "architecture-a" / "rust-core" / "src" / "lib.rs"
    source = path.read_text()
    source += """
#[cfg(test)]
mod maintenance_probe_model {
    #[test]
    fn serializes_new_common_model_field() {
        let groups = super::process_documents(
            r#\"{\"products\":[{\"code\":\"036000291452\"}]}\"#,
            r#\"{\"foods\":[]}\"#,
        ).unwrap();
        let value = serde_json::to_value(&groups[0].foods[0]).unwrap();
        assert_eq!(value[\"sourceVersion\"], 1);
    }
}
"""
    path.write_text(source)


def append_rust_test(root, variant):
    if variant == "model":
        append_rust_model_test(root)
        return
    tests = {
        "normalization": """
#[cfg(test)]
mod maintenance_probe_normalization {
    #[test]
    fn accepts_spaced_and_hyphenated_gtin() {
        assert_eq!(super::normalize_gtin(\" 0360-0029-1452 \"), Some(\"00036000291452\".to_owned()));
    }
}
""",
        "brand_bugfix": """
#[cfg(test)]
mod maintenance_probe_brand_bugfix {
    #[test]
    fn removes_duplicate_brands_preserving_first_seen_order() {
        let foods = super::parse_off(&serde_json::json!({
            \"products\": [{\"code\": \"036000291452\", \"brands\": \"North, Fresh, North\"}]
        })).unwrap();
        assert_eq!(foods[0].brands, vec![\"North\", \"Fresh\"]);
    }
}
""",
    }
    path = root / "architecture-a" / "rust-core" / "src" / "lib.rs"
    path.write_text(path.read_text() + tests[variant])


def test_language(root, language, variant):
    sdk = root / "architecture-b" / language / {
        "python": "sdk.py",
        "javascript": "sdk.mjs",
        "dart": "sdk.dart",
    }[language]
    test_root = root / "checkers"
    test_root.mkdir(exist_ok=True)
    if language == "python":
        test_path = test_root / f"{variant}.py"
        check = {
            "normalization": "assert sdk.normalize_gtin(' 0360-0029-1452 ') == '00036000291452'",
            "model": "assert sdk.process_documents(off, usda)[0]['foods'][0]['sourceVersion'] == 1",
            "brand_bugfix": "assert sdk.parse_off({'products':[{'code':'036000291452','brands':'North, Fresh, North'}]})[0]['brands'] == ['North','Fresh']",
        }[variant]
        test_path.write_text(
            "import sys\n"
            f"sys.path.insert(0, {str(sdk.parent)!r})\n"
            "import sdk\n"
            "off='{\"products\":[{\"code\":\"036000291452\"}]}'\n"
            "usda='{\"foods\":[]}'\n"
            f"{check}\n"
        )
        return ["python3", str(test_path)], REPO
    if language == "javascript":
        test_path = test_root / f"{variant}.mjs"
        check = {
            "normalization": "assert.equal(sdk.normalizeGtin(' 0360-0029-1452 '), '00036000291452');",
            "model": "assert.equal(sdk.processDocuments(off, usda)[0].foods[0].sourceVersion, 1);",
            "brand_bugfix": "assert.deepEqual(sdk.parseOff({products:[{code:'036000291452',brands:'North, Fresh, North'}]})[0].brands, ['North','Fresh']);",
        }[variant]
        test_path.write_text(
            "import assert from 'node:assert/strict';\n"
            f"import * as sdk from {sdk.as_uri()!r};\n"
            "const off='{\"products\":[{\"code\":\"036000291452\"}]}';\n"
            "const usda='{\"foods\":[]}';\n"
            f"{check}\n"
        )
        return ["node", str(test_path)], REPO

    test_path = test_root / f"{variant}.dart"
    check = {
        "normalization": "assert(sdk.normalizeGtin(' 0360-0029-1452 ') == '00036000291452');",
        "model": "assert(sdk.processDocuments(off, usda).first['foods'].first['sourceVersion'] == 1);",
        "brand_bugfix": "assert((sdk.parseOff({'products':[{'code':'036000291452','brands':'North, Fresh, North'}]}).first['brands'] as List).join(',') == 'North,Fresh');",
    }[variant]
    test_path.write_text(
        "import 'dart:convert';\n"
        f"import {sdk.as_uri()!r} as sdk;\n"
        "const off='{\"products\":[{\"code\":\"036000291452\"}]}';\n"
        "const usda='{\"foods\":[]}';\n"
        f"void main() {{ {check} }}\n"
    )
    return ["dart", str(test_path)], REPO


def prepare_variant(base, case, mutator):
    copy = base / case
    copy.mkdir()
    (copy / "architecture-a").mkdir()
    (copy / "architecture-b").mkdir()
    shutil.copytree(ARCH_A / "rust-core", copy / "architecture-a" / "rust-core")
    shutil.copytree(ARCH_B / "python", copy / "architecture-b" / "python")
    shutil.copytree(ARCH_B / "javascript", copy / "architecture-b" / "javascript")
    shutil.copytree(ARCH_B / "dart", copy / "architecture-b" / "dart")
    a_javascript = copy / "architecture-a" / "javascript"
    a_javascript.mkdir()
    shutil.copy2(ARCH_A / "javascript" / "index.d.ts", a_javascript / "index.d.ts")
    shutil.copytree(ROOT / "fixtures", copy / "fixtures")
    mutator(copy)
    append_rust_test(copy, case)
    return copy


def main():
    RESULTS.mkdir(parents=True, exist_ok=True)
    variants = {
        "normalization": apply_normalization,
        "model": apply_model_field,
        "brand_bugfix": apply_brand_bugfix,
    }
    results = {
        "scope": "Disposable source copies; representative Dart, Python, JavaScript/TypeScript prototypes plus Architecture A Rust core.",
        "changes": [],
        "human_effort": "Not measured; script/test elapsed times are machine execution time only.",
    }
    with tempfile.TemporaryDirectory(prefix="openfood-maintenance-probes-") as temp_name:
        base = Path(temp_name)
        for case, mutator in variants.items():
            variant_root = prepare_variant(base, case, mutator)
            checks = []
            rust_manifest = variant_root / "architecture-a" / "rust-core" / "Cargo.toml"
            rust_command = [
                "cargo", "test", "--offline", "--locked", "--release",
                "--manifest-path", str(rust_manifest), "--target-dir", str(TARGET),
            ]
            checks.append(run_timed(f"{case}-architecture-a-rust", rust_command, REPO))
            for language in ("python", "javascript", "dart"):
                command, cwd = test_language(variant_root, language, case)
                checks.append(run_timed(f"{case}-architecture-b-{language}", command, cwd))
            implementation_files = []
            for relative in (
                "architecture-a/rust-core/src/lib.rs",
                "architecture-a/javascript/index.d.ts",
                "architecture-b/python/sdk.py",
                "architecture-b/javascript/sdk.mjs",
                "architecture-b/javascript/sdk.d.mts",
                "architecture-b/dart/sdk.dart",
            ):
                path = variant_root / relative
                source_path = (ARCH_A if relative.startswith("architecture-a/") else ARCH_B) / Path(relative).relative_to("architecture-a" if relative.startswith("architecture-a/") else "architecture-b")
                if path.read_text() != source_path.read_text():
                    implementation_files.append(relative)
            results["changes"].append(
                {
                    "case": case,
                    "implementation_files_changed": implementation_files,
                    "checks": checks,
                    "check_count": len(checks),
                    "wall_time_ns": sum(check["duration_ns"] for check in checks),
                }
            )
            (RESULTS / "maintenance-probes.json").write_text(json.dumps(results, indent=2) + "\n")
            print(f"PASS {case}: {len(checks)} checks")
    print(f"Maintenance probe results: {RESULTS / 'maintenance-probes.json'}")


if __name__ == "__main__":
    main()
