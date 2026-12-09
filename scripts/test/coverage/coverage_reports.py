#!/usr/bin/env python3
"""Check production-file inventories before enforcing host coverage thresholds."""

import json
import pathlib
import sys
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parents[3]
PROVIDERS = ("openfood", "openfood-off", "openfood-usda")


def verify_inventory(expected: set, reported: set, label: str) -> None:
    if not expected or expected - reported:
        missing = ", ".join(map(str, sorted(expected - reported))) or "empty source inventory"
        raise ValueError(f"{label} is missing required production coverage: {missing}")


def enforce(label: str, covered: int, total: int, unit: str = "lines", minimum: float = 80.0) -> None:
    percent = 100.0 * covered / total if total else 0.0
    print(f"{label}: {covered}/{total} {unit} ({percent:.2f}%), minimum {minimum:.0f}%")
    if not total or percent < minimum:
        raise ValueError(f"{label} coverage is below {minimum:.0f}%")


def jvm_lines(report: ET.Element) -> dict[str, dict[int, int]]:
    files: dict[str, dict[int, int]] = {}
    for package in report.findall("./package"):
        for source in package.findall("./sourcefile"):
            file = f"{package.attrib['name']}/{source.attrib['name']}"
            lines = files.setdefault(file, {})
            for entry in source.findall("./line"):
                line = int(entry.attrib["nr"])
                lines[line] = max(lines.get(line, 0), int(entry.attrib["ci"]))
    return files


def jvm_main_archive(directory: pathlib.Path, package: str) -> pathlib.Path:
    archives = [path for path in directory.glob(f"{package}-jvm-*.jar")
                if path.is_file() and not path.name.endswith(("-sources.jar", "-javadoc.jar"))]
    if len(archives) != 1:
        raise ValueError(f"Expected one JVM archive for {package}, found {len(archives)}")
    return archives[0]


def jvm(path: pathlib.Path) -> None:
    expected = set()
    for name in PROVIDERS:
        source = ROOT / "packages/jvm" / name / "src/main/kotlin"
        expected.update(file.relative_to(source).as_posix() for file in source.rglob("*.kt"))
    files = jvm_lines(ET.parse(path).getroot())
    verify_inventory(expected, {file for file, lines in files.items() if lines}, "JVM")
    enforce("JVM production", sum(hit > 0 for file in expected for hit in files[file].values()),
            sum(len(files[file]) for file in expected))


def swift(path: pathlib.Path) -> None:
    expected = {
        file for name in PROVIDERS for file in (ROOT / "packages/swift" / name / "Sources").rglob("*.swift")
    }
    report = json.loads(path.read_text(encoding="utf-8"))["data"][0]
    files = {pathlib.Path(file["filename"]).resolve(): file["summary"]["lines"] for file in report["files"]}
    verify_inventory(expected, {file for file, stat in files.items() if stat["count"]}, "Swift")
    enforce("Swift production", sum(files[file]["covered"] for file in expected),
            sum(files[file]["count"] for file in expected))


def csharp(path: pathlib.Path) -> None:
    expected = {
        file for name in ("OpenFood", "OpenFood.Off", "OpenFood.Usda")
        for file in (ROOT / "packages/dotnet" / name).rglob("*.cs")
        if not {"obj", "bin"} & set(file.parts)
    }
    names = {file.name: file for file in expected}
    if len(names) != len(expected):
        raise ValueError("Ambiguous C# source filenames in coverage inventory")
    files: dict[pathlib.Path, dict[int, int]] = {}
    for report in sorted(path.glob("*/cov.xml")):
        for package in ET.parse(report).getroot().findall(".//package"):
            if package.attrib.get("name") not in {"OpenFood", "OpenFood.Off", "OpenFood.Usda"}:
                continue
            for source in package.findall(".//class"):
                filename = source.attrib.get("filename", "").replace("\\", "/")
                file = names.get(pathlib.PurePosixPath(filename).name)
                if file is None:
                    continue
                lines = files.setdefault(file, {})
                for entry in source.findall("./lines/line"):
                    line = int(entry.attrib["number"])
                    lines[line] = max(lines.get(line, 0), int(entry.attrib["hits"]))
    verify_inventory(expected, {file for file, lines in files.items() if lines}, "C#")
    enforce("C# production", sum(hit > 0 for file in expected for hit in files[file].values()),
            sum(len(files[file]) for file in expected))


def python(path: pathlib.Path, site: pathlib.Path) -> None:
    expected = {
        site / package / file.relative_to(source)
        for name in PROVIDERS
        for package in [name.replace("-", "_")]
        for source in [ROOT / "packages/python" / name / package]
        for file in source.rglob("*.py")
    }
    verify_inventory(expected, {file for file in expected if file.is_file()}, "Installed Python wheel")
    report = json.loads(path.read_text(encoding="utf-8"))
    files = {pathlib.Path(file).resolve(): data["summary"] for file, data in report["files"].items()}
    verify_inventory(expected, set(files), "Python")
    enforce("Python production", sum(files[file]["covered_lines"] for file in expected),
            sum(files[file]["num_statements"] for file in expected), "statements")


if __name__ == "__main__":
    try:
        if sys.argv[1] == "jvm-artifact":
            print(jvm_main_archive(pathlib.Path(sys.argv[2]), sys.argv[3]))
        else:
            reporters = {"jvm": jvm, "swift": swift, "csharp": csharp, "python": python}
            reporters[sys.argv[1]](*map(pathlib.Path, sys.argv[2:]))
    except ValueError as error:
        raise SystemExit(str(error)) from error
