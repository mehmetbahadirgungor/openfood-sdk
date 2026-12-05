#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
tsc=${TSC:-tsc}
if [[ $("$tsc" --version) != 'Version 5.9.3' ]]; then
    printf '%s\n' 'The JavaScript model check uses TypeScript 5.9.3.' >&2
    exit 1
fi

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
"$tsc" --project packages/javascript/openfood/tsconfig.json --outDir "$work"
printf '%s\n' '{"type":"module"}' > "$work/package.json"
OPENFOOD_MODEL_MODULE="$work/models.js" \
    node --test packages/javascript/openfood/tests/models.test.mjs
