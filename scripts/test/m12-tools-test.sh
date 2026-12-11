#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/test/m12-tools.sh
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

tool="$work/working command"
printf '%s\n' '#!/bin/sh' 'exit 0' > "$tool"
chmod +x -- "$tool"
m12_require_commands bash "$tool"

cat > "$work/rustup" <<'SH'
#!/bin/sh
printf '%s\n' 'Rust setup started before checking for missing tools.' >&2
exit 1
SH
chmod +x -- "$work/rustup"
bash_path=$(command -v bash)
if PATH="$work" GITHUB_PATH="$work/paths" GITHUB_ENV="$work/env" RUNNER_TEMP="$work" \
    RUSTUP_TOOLCHAIN=1.96.0 "$bash_path" scripts/test/m12-standard-tools.sh > "$work/bootstrap.log" 2>&1; then
    printf '%s\n' 'Bootstrap accepted a PATH missing required commands.' >&2
    exit 1
fi
for tool in jq openssl tar sha256sum; do
    grep -Fxq "Missing M12 validation command: $tool" "$work/bootstrap.log"
done
if grep -Fq 'Rust setup started' "$work/bootstrap.log"; then
    cat "$work/bootstrap.log" >&2
    exit 1
fi
test ! -e "$work/paths"
test ! -e "$work/env"

# Verify Windows ARM64 clang preflight and fallback LLVM discovery.
win_bin="$work/win-arm-bin"
mkdir -p "$win_bin" "$work/jdk" "$work/runner-temp" "$work/Program Files/LLVM/bin"
for cmd in bash cat chmod cut df dirname env git grep curl jq openssl tar gzip \
    mkdir mktemp realpath readlink rm sed sha256sum tr; do
    resolved=$(type -P -- "$cmd")
    ln -s -- "$resolved" "$win_bin/$cmd"
done
ln -s -- "$(type -P -- python3)" "$win_bin/python"
printf '%s\n' '#!/bin/sh' 'printf "%s\n" "MINGW64_NT-10.0-26200"' > "$win_bin/uname"
chmod +x -- "$win_bin/uname"
cat > "$win_bin/rustc" <<'SH'
#!/bin/sh
if [ "$*" = '--print host-tuple' ]; then
    printf '%s\n' 'aarch64-pc-windows-msvc'
    exit 0
fi
if [ "$*" = '--print sysroot' ]; then
    printf '%s\n' 'C:/rustc-sysroot'
    exit 0
fi
while [ "$#" -gt 0 ]; do
    if [ "$1" = '-o' ]; then
        printf '#!/bin/sh\nexit 0\n' > "$2"
        chmod +x -- "$2"
        exit 0
    fi
    shift
done
exit 2
SH
cat > "$win_bin/rustup" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$win_bin/cygpath" <<'SH'
#!/bin/sh
mode=$1
shift
[ "${1:-}" = '--' ] && shift
case "$mode" in
    -u) printf '%s\n' "${1#C:}" ;;
    *)
        case "$1" in
            C:*) printf '%s\n' "$1" ;;
            *) printf 'C:%s\n' "$1" ;;
        esac
        ;;
esac
SH
cat > "$win_bin/dotnet" <<'SH'
#!/bin/sh
[ "${1:-}" = '--version' ] || exit 1
printf '10.0.405\r\n'
SH
cat > "$win_bin/cargo" <<'SH'
#!/bin/sh
printf '%s\n' 'reached cargo install' > "$OPENFOOD_TEST_CARGO_MARKER"
exit 77
SH
for noop in node npm java javac jar dart powershell.exe; do
    printf '%s\n' '#!/bin/sh' 'exit 0' > "$win_bin/$noop"
    chmod +x -- "$win_bin/$noop"
done
printf '%s\n' '#!/bin/sh' 'printf "clang version 20.1.6\n"' > "$work/Program Files/LLVM/bin/clang"
chmod +x -- "$win_bin/rustc" "$win_bin/rustup" "$win_bin/cygpath" "$win_bin/dotnet" "$win_bin/cargo" \
    "$work/Program Files/LLVM/bin/clang"

if PATH="$win_bin" M12_WINDOWS_LLVM_DIRS='' \
    GITHUB_PATH="$work/win-missing-paths" GITHUB_ENV="$work/win-missing-env" \
    RUNNER_TEMP="$work/runner-temp" JAVA_HOME="$work/jdk" \
    RUSTUP_TOOLCHAIN='1.96.0-aarch64-pc-windows-msvc' \
    OPENFOOD_TEST_CARGO_MARKER="$work/missing-clang-cargo" \
    "$bash_path" scripts/test/m12-standard-tools.sh > "$work/win-missing.log" 2>&1; then
    printf '%s\n' 'Windows ARM64 preflight passed without clang.' >&2
    exit 1
fi
grep -Fxq 'Missing M12 validation command: clang' "$work/win-missing.log"
test ! -e "$work/missing-clang-cargo"

status=0
PATH="$win_bin" M12_WINDOWS_LLVM_DIRS="$work/Program Files/LLVM/bin" \
    GITHUB_PATH="$work/win-found-paths" GITHUB_ENV="$work/win-found-env" \
    RUNNER_TEMP="$work/runner-temp" JAVA_HOME="$work/jdk" \
    RUSTUP_TOOLCHAIN='1.96.0-aarch64-pc-windows-msvc' \
    OPENFOOD_TEST_CARGO_MARKER="$work/found-clang-cargo" \
    "$bash_path" scripts/test/m12-standard-tools.sh > "$work/win-found.log" 2>&1 || status=$?
test "$status" -eq 77
grep -Fq 'clang version 20.1.6' "$work/win-found.log"
grep -Fxq "C:$work/Program Files/LLVM/bin" "$work/win-found-paths"
test -f "$work/found-clang-cargo"

# Verify vswhere discovery against VS 2026 Enterprise (18/Enterprise) ARM64 LLVM layout.
vs_llvm="$work/Program Files/Microsoft Visual Studio/18/Enterprise/VC/Tools/Llvm/ARM64/bin"
mkdir -p "$vs_llvm"
printf '%s\n' '#!/bin/sh' 'printf "clang version 22.1.8\n"' > "$vs_llvm/clang"
cat > "$work/vswhere.exe" <<SH
#!/bin/sh
printf 'C:%s\r\n' "$work/Program Files/Microsoft Visual Studio/18/Enterprise"
SH
chmod +x -- "$vs_llvm/clang" "$work/vswhere.exe"

status=0
PATH="$win_bin" M12_WINDOWS_LLVM_DIRS='' M12_VSWHERE="$work/vswhere.exe" \
    GITHUB_PATH="$work/win-vs-paths" GITHUB_ENV="$work/win-vs-env" \
    RUNNER_TEMP="$work/runner-temp" JAVA_HOME="$work/jdk" \
    RUSTUP_TOOLCHAIN='1.96.0-aarch64-pc-windows-msvc' \
    OPENFOOD_TEST_CARGO_MARKER="$work/vs-clang-cargo" \
    "$bash_path" scripts/test/m12-standard-tools.sh > "$work/win-vs.log" 2>&1 || status=$?
test "$status" -eq 77
grep -Fq 'Discovered Visual Studio:' "$work/win-vs.log"
grep -Fq 'clang version 22.1.8' "$work/win-vs.log"
grep -Fxq "C:$vs_llvm" "$work/win-vs-paths"
test -f "$work/vs-clang-cargo"
printf '%s\n' 'M12 tool preflight checks passed.'
