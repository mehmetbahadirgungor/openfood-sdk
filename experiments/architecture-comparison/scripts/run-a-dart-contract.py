#!/usr/bin/env python3
"""Generate and execute the disposable Architecture A Dart/FRB consumer."""

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]
PROJECT_SOURCE = ROOT / "architecture-a" / "dart"
CORE = ROOT / "architecture-a" / "rust-core"


def run(command, cwd, env=None):
    print(f"$ {' '.join(map(str, command))}", flush=True)
    subprocess.run(command, cwd=cwd, env=env, check=True)


def main():
    server = subprocess.Popen(
        [sys.executable, str(ROOT / "server.py")],
        cwd=REPO,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    try:
        line = server.stdout.readline().strip()
        if not line.startswith("PORT="):
            raise RuntimeError(f"fixture server failed to start: {line} {server.stderr.read()}")
        env = os.environ.copy()
        env["BASE_URL"] = f"http://127.0.0.1:{line.partition('=')[2]}"
        env["FIXTURES_DIR"] = str(ROOT / "fixtures")
        target = Path(tempfile.gettempdir()) / "openfood-architecture-a-dart-cargo-target"
        env["CARGO_TARGET_DIR"] = str(target)

        with tempfile.TemporaryDirectory(prefix="openfood-architecture-a-dart-") as temporary:
            temporary = Path(temporary)
            name = "openfood_architecture_comparison_a"
            run([
                "flutter_rust_bridge_codegen", "create", name,
                "--platforms", "linux", "--skip-fvm-install",
            ], temporary, env)
            project = temporary / name

            api = project / "rust" / "src" / "api"
            api.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(PROJECT_SOURCE / "api.rs", api / "comparison.rs")
            module_file = api / "mod.rs"
            modules = module_file.read_text()
            if "pub mod comparison;" not in modules:
                module_file.write_text(modules + "\npub mod comparison;\n")
            dependencies = f'''async-trait = "=0.1.89"\nopenfood-architecture-comparison-core = {{ path = "{CORE}" }}\nserde_json = "=1.0.154"\ntokio = {{ version = "=1.54.1", features = ["macros", "rt-multi-thread", "sync", "time"] }}\n'''
            cargo = project / "rust" / "Cargo.toml"
            manifest = cargo.read_text()
            manifest = manifest.replace("[dependencies]\n", "[dependencies]\n" + dependencies, 1)
            cargo.write_text(manifest)

            config = project / "flutter_rust_bridge.yaml"
            value = config.read_text()
            if "stop_on_error:" not in value:
                value += "\nstop_on_error: true\n"
            if "type_64bit_int:" not in value:
                value += "type_64bit_int: true\n"
            config.write_text(value)

            run(["flutter_rust_bridge_codegen", "generate"], project, env)
            shutil.copyfile(PROJECT_SOURCE / "contract.dart", project / "lib" / "comparison_contract.dart")
            run(["dart", "pub", "get", "--offline"], project, env)
            run([
                "cargo", "build", "--release", "--manifest-path", str(cargo),
            ], project, env)

            library = target / "release" / "librust_lib_openfood_architecture_comparison_a.so"
            if not library.is_file():
                candidates = list((target / "release").glob("*.so")) if (target / "release").exists() else []
                raise RuntimeError(f"generated FRB shared library missing: {library}; candidates={candidates}")
            env["OPENFOOD_RUST_LIB"] = str(library)
            run([
                "dart", f"--packages={project / '.dart_tool' / 'package_config.json'}",
                str(project / "lib" / "comparison_contract.dart"),
            ], project, env)
    finally:
        server.terminate()
        try:
            server.wait(timeout=3)
        except subprocess.TimeoutExpired:
            server.kill()
            server.wait()


if __name__ == "__main__":
    main()
