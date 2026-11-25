#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: bash run.sh /path/to/openfood_binding_poc" >&2
  exit 2
fi

for command in flutter flutter_rust_bridge_codegen wasm-pack; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "Missing prerequisite: $command" >&2
    exit 1
  fi
done

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
app="$(cd "$1" && pwd)"
if [[ ! -f "$app/rust/src/api/poc_registry.rs" ]] ||
   ! grep -q '^name: openfood_binding_poc$' "$app/pubspec.yaml"; then
  echo "Run the Dart package experiment first on the disposable app." >&2
  exit 2
fi

cp "$script_dir/web-runtime.dart" "$app/lib/poc_web.dart"
cd "$app"
work="$(mktemp -d)"
registry_pid=
cleanup() {
  if [[ -n "$registry_pid" ]]; then
    kill "$registry_pid" 2>/dev/null || true
    wait "$registry_pid" 2>/dev/null || true
  fi
  cp "$work/frb_generated.rs" "$app/rust/src/frb_generated.rs"
  cp "$work/pubspec.yaml" "$app/pubspec.yaml"
  cp "$work/pubspec.lock" "$app/pubspec.lock"
  cp "$work/package_config.json" "$app/.dart_tool/package_config.json"
  rm -rf "$work"
}
cp pubspec.yaml pubspec.lock .dart_tool/package_config.json rust/src/frb_generated.rs "$work/"
trap cleanup EXIT
python3 - "$script_dir/explicit-web-handler.rs" <<'PYTHON'
from pathlib import Path
import sys

generated = Path("rust/src/frb_generated.rs")
default_handler = "flutter_rust_bridge::frb_generated_default_handler!();"
source = generated.read_text()
if source.count(default_handler) != 1:
    raise SystemExit("Expected one generated FRB default handler")
handler = Path(sys.argv[1]).read_text()
generated.write_text(source.replace(default_handler, handler, 1))
PYTHON
flutter_rust_bridge_codegen build-web
core="$work/core"
mkdir -p "$core/lib/src"
cp "$script_dir/openfood_poc_web.dart" "$script_dir/flutter_bootstrap.js" "$core/lib/"
cp -r "$app/lib/src/rust" "$core/lib/src/"
cp -r "$app/web/pkg" "$core/lib/"
cat > "$core/pubspec.yaml" <<'YAML'
name: openfood_poc_web
version: 0.1.0
publish_to: none
environment:
  sdk: ^3.3.0
dependencies:
  flutter_rust_bridge: 2.13.0
YAML
tar -czf "$work/openfood_poc_web.tar.gz" -C "$core" .
for package in poc_off poc_usda; do
  tar -czf "$work/$package.tar.gz" -C "$app/poc_packages/$package" .
done
python3 "$script_dir/../dart-binding/prebuilt/pub-server.py" "$work" "$work/port" >"$work/registry.log" 2>&1 &
registry_pid=$!
for attempt in {1..50}; do
  [[ -s "$work/port" ]] && break
  sleep 0.1
done
registry="http://127.0.0.1:$(cat "$work/port")"
python3 - "$registry" <<'PYTHON'
from pathlib import Path
import sys

pubspec = Path("pubspec.yaml")
manifest = pubspec.read_text()
for package in ("poc_off", "poc_usda"):
    path = f"  {package}:\n    path: poc_packages/{package}\n"
    if path not in manifest:
        raise SystemExit(f"Expected the disposable path dependency {package}")
    manifest = manifest.replace(
        path, f"  {package}:\n    hosted: {sys.argv[1]}\n    version: 0.0.1\n"
    )
manifest = manifest.replace(
    "\ndependencies:\n",
    f"\ndependencies:\n  openfood_poc_web:\n    hosted: {sys.argv[1]}\n    version: 0.1.0\n",
    1,
)
pubspec.write_text(manifest)
PYTHON
flutter_bin="$(command -v flutter)"
consumer_path="$work/consumer-bin"
mkdir "$consumer_path"
for utility in bash sh git dirname basename readlink realpath uname which flock \
    awk cat chmod cmp cp cut date env file find grep head install ln mkdir mktemp \
    mv rm sed sleep sort stat tail tar touch tr unzip wc xargs; do
  executable="$(type -P "$utility" || true)"
  if [[ -n "$executable" ]]; then ln -s "$executable" "$consumer_path/$utility"; fi
done
if PATH="$consumer_path" command -v cargo >/dev/null ||
   PATH="$consumer_path" command -v rustc >/dev/null; then
  echo "Rust tooling was visible in the Web consumer stage" >&2
  exit 1
fi
PATH="$consumer_path" "$flutter_bin" pub get
for package in openfood_poc_web poc_off poc_usda; do
  grep -A7 "^  $package:" pubspec.lock | grep -F "$registry" >/dev/null
  grep -F "GET /archive/$package" "$work/registry.log" >/dev/null
done
installed_core="$(python3 - <<'PYTHON'
import json
from pathlib import Path
from urllib.parse import unquote, urljoin, urlparse

config = Path(".dart_tool/package_config.json").resolve()
entries = json.loads(config.read_text())["packages"]
entry = next(entry for entry in entries if entry["name"] == "openfood_poc_web")
uri = urljoin(config.as_uri(), entry["rootUri"])
print(unquote(urlparse(uri).path))
PYTHON
)"
mv web/pkg "$work/build-pkg"
cp -r "$installed_core/lib/pkg" web/pkg
cp "$installed_core/lib/flutter_bootstrap.js" web/flutter_bootstrap.js
echo 'PASS FRB Web resolved prebuilt core and both provider archives through hosted Pub'
PATH="$consumer_path" "$flutter_bin" build web --release --no-web-resources-cdn --no-pub \
  --base-href "${POC_BASE_HREF:-/}" -t lib/poc_web.dart
echo "PASS Flutter Web consumer installed and built without Rust tools on PATH"
echo "Browser bundle: $app/build/web"
echo "Verify it with: node experiments/wasm-binding/chromium-test.cjs "$app/build/web""
