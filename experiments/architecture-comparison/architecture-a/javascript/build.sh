#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
crate="$root/native"
target="$crate/target"
cargo build --locked --release --manifest-path "$crate/Cargo.toml" --target-dir "$target"
python3 - "$target/release/libopenfood_comparison_node.so" "$target/release/core.node" <<'PY'
from pathlib import Path
import shutil
import sys

shutil.copy2(Path(sys.argv[1]), Path(sys.argv[2]))
PY
export OPENFOOD_A_NODE_LIB="$target/release/core.node"
exec python3 "$(cd "$root/../.." && pwd)/scripts/run-a-node-contract.py"
