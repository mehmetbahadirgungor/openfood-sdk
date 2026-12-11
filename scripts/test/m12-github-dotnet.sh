#!/usr/bin/env bash
set -euo pipefail

source scripts/test/m12-tools.sh
source scripts/test/m12-dotnet.sh
: "${RUNNER_TEMP:?}" "${GITHUB_ENV:?}" "${GITHUB_PATH:?}"
case "${RUNNER_OS:?}" in
    Linux) os=linux ;;
    Windows) os=win ;;
    macOS) os=osx ;;
    *) exit 2 ;;
esac
case "${RUNNER_ARCH:?}" in
    X64) arch=x64 ;;
    ARM64) arch=arm64 ;;
    *) exit 2 ;;
esac
m12_install_dotnet "$RUNNER_TEMP/openfood-dotnet" "$os-$arch"
# Env-file executables use a Git Bash path. GITHUB_PATH uses the runner's OS spelling.
if [[ $os == win ]]; then
    path=$(cygpath -am -- "$DOTNET_ROOT")
else
    path=$DOTNET_ROOT
fi
printf '%s\n' "$path" >> "$GITHUB_PATH"
printf 'DOTNET_ROOT=%s\nDOTNET=%s\nOPENFOOD_M12_DOTNET=1\n' "$path" "$DOTNET" >> "$GITHUB_ENV"
