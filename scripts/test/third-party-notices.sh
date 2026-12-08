#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
python3 scripts/package/third-party-notices.py --check

for notice in 'libloading 0.9.1 / LICENSE' 'rustls-webpki 0.103.17 / LICENSE' \
    'untrusted 0.9.0 / LICENSE.txt' 'ring 0.17.14 / third_party/fiat/LICENSE' \
    'regex-syntax 0.8.12 / src/unicode_tables/LICENSE-UNICODE' 'uniffi 0.33.0 / LICENSE (' \
    'security-framework 3.7.0 / THIRD_PARTY' 'jiff 0.2.46 / UNLICENSE'; do
    grep -Fq -- "[$notice" THIRD_PARTY_NOTICES.txt
done

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
sed '/^3\. Required Binary License/,$d' THIRD_PARTY_NOTICES.txt > "$work/inventory-only.txt"
if python3 scripts/package/third-party-notices.py --check --output "$work/inventory-only.txt"; then
    printf '%s\n' 'Expected the notice check to reject missing legal texts.' >&2
    exit 1
fi

printf '%s\n' 'Third-party notice text regressions passed.'
