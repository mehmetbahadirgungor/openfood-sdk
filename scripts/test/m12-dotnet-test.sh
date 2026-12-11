#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/test/m12-dotnet.sh
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -- "$work/isolated SDK" "$work/newer SDK" "$work/temporary consumer"
correct="$work/isolated SDK/dotnet"
newer="$work/newer SDK/dotnet"
cat > "$correct" <<'SH'
#!/bin/sh
[ "$1" = --version ] || exit 1
printf '10.0.405\r\n'
SH
cat > "$newer" <<'SH'
#!/bin/sh
[ "$1" = --version ] || exit 1
printf '11.0.100\n'
SH
chmod +x -- "$correct" "$newer"

if m12_verify_dotnet "$newer" > "$work/newer.log" 2>&1; then
    printf '%s\n' 'Accepted an incorrect .NET SDK.' >&2
    exit 1
fi
grep -Fq 'Expected .NET SDK 10.0.405, selected 11.0.100' "$work/newer.log"
(
    cd -- "$work/temporary consumer"
    export PATH="$work/newer SDK:$PATH"
    m12_verify_dotnet "$correct"
    if OPENFOOD_M12_DOTNET=1 DOTNET="$newer" bash "$root/scripts/package/dotnet.sh" "$work/package" > "$work/pack.log" 2>&1; then
        printf '%s\n' 'NuGet packaging accepted an incorrect .NET SDK.' >&2
        exit 1
    fi
    grep -Fq 'selected 11.0.100' "$work/pack.log"
    test ! -e "$work/package"
)
printf '%s\n' 'M12 .NET SDK selection checks passed.'
