#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
if [[ -n ${OPENFOOD_BENCH_HTTPS_BASE:-} ]]; then
    export RUSTFLAGS="${RUSTFLAGS:+$RUSTFLAGS }--cfg openfood_internal_test_tls_roots"
fi
binary=$(cargo bench --locked -p openfood-provider-live-checks --bench production_core --no-run --message-format=json \
    | jq -rs '.[] | select(.reason == "compiler-artifact" and .target.name == "production_core") | .executable')
host=$(uname -s)
case "$host" in MINGW*|MSYS*|CYGWIN*) binary=$(cygpath -u -- "$binary") ;; esac
if [[ -x /usr/bin/time && $host == Linux ]]; then
    /usr/bin/time -f 'elapsed_sec=%e user_cpu_sec=%U system_cpu_sec=%S max_rss_kib=%M' "$binary" --measure
elif [[ -x /usr/bin/time && $host == Darwin ]]; then
    /usr/bin/time -lp "$binary" --measure
else
    time "$binary" --measure
fi
