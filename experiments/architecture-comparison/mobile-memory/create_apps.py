#!/usr/bin/env python3
"""Generate the three matched Android-only Flutter memory probe applications."""

import re
import shutil
import subprocess
from pathlib import Path
from xml.etree import ElementTree as ET


MOBILE = Path(__file__).resolve().parent
COMPARISON = MOBILE.parent
REPO = COMPARISON.parents[1]
SOURCE = MOBILE / "app_source"
APPS = MOBILE / "build" / "apps"
CORE = COMPARISON / "architecture-a" / "rust-core"
PROJECT_NAME = "openfood_mem"
PACKAGE_NAME = "com.example.openfood_mem"
ANDROID_NS = "{http://schemas.android.com/apk/res/android}"


def run(command, cwd):
    print("$ " + " ".join(map(str, command)), flush=True)
    subprocess.run(command, cwd=cwd, check=True)


def prepare_dir(path):
    if path.exists():
        shutil.rmtree(path)
    path.parent.mkdir(parents=True, exist_ok=True)


def create_flutter_app(variant):
    destination = APPS / variant
    prepare_dir(destination)
    if variant == "a":
        APPS.mkdir(parents=True, exist_ok=True)
        run(
            [
                "flutter_rust_bridge_codegen",
                "create",
                "--org",
                "com.example",
                "--platforms",
                "android",
                "--skip-fvm-install",
                PROJECT_NAME,
            ],
            APPS,
        )
        generated = APPS / PROJECT_NAME
        if generated != destination:
            generated.rename(destination)
    else:
        run(
            [
                "flutter",
                "create",
                "--empty",
                "--platforms=android",
                "--no-pub",
                "--org",
                "com.example",
                "--project-name",
                PROJECT_NAME,
                str(destination),
            ],
            APPS,
        )
    return destination


def install_common_sources(project, adapter_name):
    lib = project / "lib"
    for name in ("main.dart", "sdk_api.dart"):
        shutil.copyfile(SOURCE / name, lib / name)
    shutil.copyfile(SOURCE / adapter_name, lib / "sdk_adapter.dart")

    manifest = project / "android" / "app" / "src" / "main" / "AndroidManifest.xml"
    ET.register_namespace("android", "http://schemas.android.com/apk/res/android")
    tree = ET.parse(manifest)
    root = tree.getroot()
    internet = root.find("uses-permission")
    if internet is None or internet.attrib.get(ANDROID_NS + "name") != "android.permission.INTERNET":
        root.insert(
            0,
            ET.Element(
                "uses-permission",
                {ANDROID_NS + "name": "android.permission.INTERNET"},
            ),
        )
    application = root.find("application")
    if application is None:
        raise RuntimeError("Generated Android manifest has no application node")
    application.set(ANDROID_NS + "usesCleartextTraffic", "true")
    tree.write(manifest, encoding="utf-8", xml_declaration=True)

    for name in ("test", "integration_test", "test_driver"):
        shutil.rmtree(project / name, ignore_errors=True)

    properties = project / "android" / "gradle.properties"
    text = properties.read_text()
    text = re.sub(r"^org\.gradle\.jvmargs=.*$", "org.gradle.jvmargs=-Xmx1536M -XX:MaxMetaspaceSize=512m -XX:ReservedCodeCacheSize=256m", text, flags=re.M)
    if "org.gradle.workers.max=" in text:
        text = re.sub(r"^org\.gradle\.workers\.max=.*$", "org.gradle.workers.max=1", text, flags=re.M)
    else:
        text += "\norg.gradle.workers.max=1\n"
    properties.write_text(text)


def configure_architecture_a(project):
    rust = project / "rust"
    api_directory = rust / "src" / "api"
    api_directory.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(
        COMPARISON / "architecture-a" / "dart" / "api.rs",
        api_directory / "comparison.rs",
    )
    modules = api_directory / "mod.rs"
    module_text = modules.read_text()
    if "pub mod comparison;" not in module_text:
        modules.write_text(module_text + "\npub mod comparison;\n")

    manifest = rust / "Cargo.toml"
    cargo_text = manifest.read_text()
    dependencies = (
        'async-trait = "=0.1.89"\n'
        f'openfood-architecture-comparison-core = {{ path = "{CORE}" }}\n'
        'serde_json = "=1.0.154"\n'
        'tokio = { version = "=1.54.1", features = ["macros", "rt-multi-thread", "sync", "time"] }\n'
    )
    cargo_text = cargo_text.replace("[dependencies]\n", "[dependencies]\n" + dependencies, 1)
    manifest.write_text(cargo_text)

    config = project / "flutter_rust_bridge.yaml"
    config_text = config.read_text()
    if "stop_on_error:" not in config_text:
        config_text += "\nstop_on_error: true\n"
    if "type_64bit_int:" not in config_text:
        config_text += "\ntype_64bit_int: true\n"
    config.write_text(config_text)
    run(["flutter_rust_bridge_codegen", "generate"], project)

    pubspec = project / "pubspec.yaml"
    pubspec_text = pubspec.read_text()
    pubspec_text = re.sub(r"^  cupertino_icons:.*\n", "", pubspec_text, flags=re.M)
    pubspec_text = re.sub(r"^  integration_test:\n    sdk: flutter\n", "", pubspec_text, flags=re.M)
    pubspec.write_text(pubspec_text)
    shutil.copyfile(SOURCE / "sdk_a.dart", project / "lib" / "sdk_adapter.dart")


def configure_architecture_b(project):
    sdk_source = COMPARISON / "architecture-b" / "dart" / "sdk.dart"
    sdk_text = sdk_source.read_text()
    sdk_text = sdk_text.replace(
        "/// Independent Dart implementation used only for the comparison.",
        "// Independent Dart implementation used only for the comparison.",
        1,
    )
    sdk_text = sdk_text.replace("throw error;", "rethrow;")
    (project / "lib" / "sdk_b_impl.dart").write_text(sdk_text)
    shutil.copyfile(SOURCE / "sdk_b.dart", project / "lib" / "sdk_adapter.dart")


def main():
    if APPS.exists():
        shutil.rmtree(APPS)
    APPS.mkdir(parents=True)

    baseline = create_flutter_app("baseline")
    install_common_sources(baseline, "sdk_baseline.dart")

    architecture_b = create_flutter_app("b")
    install_common_sources(architecture_b, "sdk_b.dart")
    configure_architecture_b(architecture_b)

    architecture_a = create_flutter_app("a")
    install_common_sources(architecture_a, "sdk_a.dart")
    configure_architecture_a(architecture_a)

    for variant, project in (
        ("baseline", baseline),
        ("b", architecture_b),
        ("a", architecture_a),
    ):
        print(f"Resolving {variant} dependencies", flush=True)
        run(["flutter", "pub", "get", "--offline"], project)
        gradle = (project / "android" / "app" / "build.gradle.kts").read_text()
        if f'applicationId = "{PACKAGE_NAME}"' not in gradle:
            raise RuntimeError(f"Unexpected application ID in {project}")
        print(f"READY {variant}: {project}", flush=True)


if __name__ == "__main__":
    main()
