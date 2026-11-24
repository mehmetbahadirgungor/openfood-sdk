#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: bash run.sh /path/to/libpoc_native_off.so /path/to/libpoc_native_usda.so" >&2
  exit 2
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
python3 "$script_dir/ctypes-smoke.py" "$1" "$2"
