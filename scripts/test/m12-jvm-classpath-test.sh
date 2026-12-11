#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/bin" "$work/target/debug" "$work/target/release"

cat > "$work/bin/rustc" <<'SH'
#!/bin/bash
case "$*" in
    '--print host-tuple') printf '%s\n' x86_64-pc-windows-msvc ;;
    '--print sysroot') printf '%s\n' 'C:/test toolchain' ;;
    *) exit 2 ;;
esac
SH
cat > "$work/bin/cygpath" <<'SH'
#!/bin/bash
case "$3" in
    /*) printf 'C:%s\n' "$3" ;;
    *) printf '%s\n' "$3" ;;
esac
SH
cat > "$work/bin/kotlinc" <<'SH'
#!/bin/bash
set -euo pipefail
for arg in "$@"; do
    if [[ $arg == -Xplugin=* ]]; then [[ $arg == -Xplugin=C:/* ]]; fi
done
while [[ $1 != -classpath ]]; do shift; done
[[ $2 == C:/* && $2 != *';/'* ]]
printf '%s\n' "$2" >> "$OPENFOOD_TEST_CLASSPATHS"
SH
cat > "$work/target/debug/openfood-bindgen.exe" <<'SH'
#!/bin/bash
while [[ $1 != --out-dir ]]; do shift; done
mkdir -- "$2"
SH
chmod +x -- "$work/bin/"* "$work/target/debug/openfood-bindgen.exe"
ln -s -- "$(type -P true)" "$work/bin/cargo"
touch "$work/target/release/"{openfood_uniffi,openfood_off_native,openfood_usda_native}.dll

PATH="$work/bin:$PATH" CARGO_TARGET_DIR="$work/target" KOTLINC="$work/bin/kotlinc" JAR=true \
    JNA_JAR="$work/jna.jar" COROUTINES_JAR="$work/coroutines.jar" \
    SERIALIZATION_JSON_JAR="$work/json.jar" SERIALIZATION_CORE_JAR="$work/core.jar" \
    SERIALIZATION_PLUGIN="$work/compiler plugin.jar" OPENFOOD_TEST_CLASSPATHS="$work/classpaths.txt" \
    bash scripts/package/jvm.sh "$work/packages"
test "$(grep -Ec ';C:/[^;]*/openfood/classes$' "$work/classpaths.txt")" -eq 2
printf '%s\n' 'Windows JVM provider classpaths use native paths.'
