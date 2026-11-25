#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
python="${PYTHON:-python3}"
"$python" -m venv "$work/venv"
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) venv="$work/venv/Scripts" ;;
  *) venv="$work/venv/bin" ;;
esac
"$venv/pip" install maturin==1.10.2 setuptools==80.9.0
CARGO_TARGET_DIR="$work/target" "$venv/maturin" build --locked --manifest-path "$root/Cargo.toml" \
  --interpreter "$venv/python" --out "$work/wheels"
for provider in off usda; do
  cp -r "$root/providers/$provider" "$work/$provider"
  "$venv/pip" wheel --no-build-isolation --no-deps --wheel-dir "$work/wheels" "$work/$provider"
done
"$venv/pip" install --no-index --find-links "$work/wheels" openfood-poc-off openfood-poc-usda
PATH="$venv" "$venv/python" "$root/consumer.py"
