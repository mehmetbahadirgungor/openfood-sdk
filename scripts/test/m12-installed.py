#!/usr/bin/env python3
"""Run the checked-in SDK fixtures against exact staged Python wheels or npm archives."""

import argparse
from email.parser import BytesParser
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[2]


def clean_path(*tools):
    env = os.environ.copy()
    env["PATH"] = os.pathsep.join(str(path) for path in tools)
    for program in ("cargo", "rustc", "rustup"):
        if shutil.which(program, path=env["PATH"]):
            raise ValueError(f"Rust tool on consumer PATH: {program}")
    for key in ("PYTHONPATH", "LD_LIBRARY_PATH", "DYLD_LIBRARY_PATH", "NODE_PATH"):
        env.pop(key, None)
    return env


def run(*args, cwd, env):
    return subprocess.check_call(args, cwd=cwd, env=env)


def checked_wheels(stage):
    wheels = {}
    notices = (ROOT / "THIRD_PARTY_NOTICES.txt").read_bytes()
    for wheel in stage.glob("*.whl"):
        with ZipFile(wheel) as package:
            names = package.namelist()
            metadata, = (name for name in names if name.endswith(".dist-info/METADATA"))
            headers = BytesParser().parsebytes(package.read(metadata))
            project = headers["Name"]
            if project in wheels or headers["Version"] != "0.1.0":
                raise ValueError(f"Unexpected project or version in {wheel.name}")
            name, = (name for name in names if name.endswith("/THIRD_PARTY_NOTICES.txt"))
            if package.read(name) != notices:
                raise ValueError(f"Missing current third-party notices in {wheel.name}")
            wheels[project] = wheel
    if set(wheels) != {"openfood", "openfood-off", "openfood-usda"}:
        raise ValueError("Expected the SDK wheel and both independent provider wheels")
    return wheels


def python_consumer(stage, work):
    checked_wheels(stage)
    for scenario in ("core", "off", "usda", "both"):
        directory = work / scenario
        subprocess.check_call([sys.executable, "-m", "venv", directory])
        tools = directory / ("Scripts" if os.name == "nt" else "bin")
        interpreter = tools / ("python.exe" if os.name == "nt" else "python")
        env = clean_path(tools)
        dependencies = {
            "core": ("openfood",), "off": ("openfood-off",),
            "usda": ("openfood-usda",), "both": ("openfood-off", "openfood-usda"),
        }
        run(interpreter, "-m", "pip", "install", "--no-index", "--find-links", stage,
            *dependencies[scenario], cwd=directory, env=env)
        run(interpreter, "-m", "pip", "check", cwd=directory, env=env)
        if scenario == "core":
            run(interpreter, ROOT / "examples/python/pantry.py", cwd=directory, env=env)
        else:
            run(interpreter, ROOT / "packages/python/tests/provider_wheels.py", scenario, cwd=directory, env=env)
        if scenario == "both":
            libraries = subprocess.check_output([interpreter, "-c", """
from openfood_off import OpenFoodFactsProvider
from openfood_usda import UsdaProvider
print(OpenFoodFactsProvider(user_agent='OpenFood Fixture/0.1 (contact@example.invalid)').library_path)
print(UsdaProvider.with_proxy(base_url='https://127.0.0.1/fdc/v1').library_path)
"""], cwd=directory, env=env, text=True).splitlines()
            env["OPENFOOD_OFF_LIBRARY"], env["OPENFOOD_USDA_LIBRARY"] = libraries
            run(interpreter, "-m", "unittest", "discover", "-s", ROOT / "packages/python/openfood/tests",
                "-v", cwd=directory, env=env)
            # Outside the Rust-free consumer environment, check the two installed ABI files with real transport fixtures.
            check_env = {**os.environ, "OPENFOOD_OFF_LIBRARY": libraries[0], "OPENFOOD_USDA_LIBRARY": libraries[1]}
            run("cargo", "test", "--locked", "-p", "openfood-provider-native", "--test", "libraries",
                "--", "--ignored", cwd=ROOT, env=check_env)


def npm_cli(node):
    npm = Path(shutil.which("npm") or "npm")
    resolved = npm.resolve()
    for path in (resolved, npm.parent / "node_modules/npm/bin/npm-cli.js",
                 node.parent / "node_modules/npm/bin/npm-cli.js"):
        if path.name == "npm-cli.js" and path.is_file():
            return path
    raise ValueError("Cannot find npm-cli.js beside the installed Node toolchain")


def javascript_consumer(stage, work):
    node = Path(shutil.which("node") or "node").resolve(strict=True)
    npm = npm_cli(node)
    tools = work / "tools"
    tools.mkdir()
    env = clean_path(tools)
    fixtures = ROOT / "packages/javascript/openfood/tests"
    core = stage / "openfood-0.1.0.tgz"
    off = stage / "openfood-off-0.1.0.tgz"
    usda = stage / "openfood-usda-0.1.0.tgz"
    if set(stage.glob("*.tgz")) != {core, off, usda}:
        raise ValueError("Expected the SDK npm archive and both independent provider archives")
    for mode, suppliers in (("core", ()), ("off", (off,)), ("usda", (usda,)), ("both", (off, usda))):
        directory = work / mode
        directory.mkdir()
        (directory / "package.json").write_text('{"name":"openfood-fixture","private":true}', encoding="utf-8")
        run(node, npm, "install", "--offline", "--ignore-scripts", "--no-fund", "--no-audit", core,
            *suppliers, cwd=directory, env=env)
        if mode == "core":
            shutil.copy2(fixtures / "installed.test.mjs", directory)
            run(node, "--expose-gc", "--test", "installed.test.mjs", cwd=directory, env=env)
        else:
            shutil.copy2(fixtures / "installed-providers.mjs", directory)
            run(node, "installed-providers.mjs", mode, cwd=directory, env=env)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("consumer", choices=("python", "javascript"))
    parser.add_argument("stage", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="openfood-m12-consumer-") as temporary:
        (python_consumer if args.consumer == "python" else javascript_consumer)(
            args.stage.resolve(strict=True), Path(temporary))


if __name__ == "__main__":
    main()
