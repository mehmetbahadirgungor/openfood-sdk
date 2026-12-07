#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/remap-rustflags.sh
if [[ $# != 1 ]]; then
    printf 'Usage: %s <new-output-directory>\n' "$0" >&2
    exit 2
fi
dotnet=$(command -v -- "${DOTNET:-dotnet}")
mkdir -- "$1"
output=$(cd -- "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export DOTNET_CLI_HOME="$work/dotnet-home" NUGET_PACKAGES="$work/nuget"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false DOTNET_NOLOGO=1

case "$(uname -s)" in
    Linux) os=linux; prefix=lib; suffix=so ;;
    Darwin) os=osx; prefix=lib; suffix=dylib ;;
    MINGW*|MSYS*|CYGWIN*) os=win; prefix=; suffix=dll ;;
    *) printf '%s\n' 'Unsupported NuGet packaging host.' >&2; exit 1 ;;
esac
case "$(uname -m)" in
    x86_64|amd64) arch=x64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) printf '%s\n' 'Unsupported NuGet packaging architecture.' >&2; exit 1 ;;
esac

cargo build --locked --release -p openfood-csharp -p openfood-off-native -p openfood-usda-native
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
pack() {
    local package=$1 library=$2
    local native_props=()
    if [[ -n ${OPENFOOD_DOTNET_NATIVES_DIR:-} && -d "$OPENFOOD_DOTNET_NATIVES_DIR/$package" ]]; then
        native_props+=(-p:OpenFoodNativeDir="$OPENFOOD_DOTNET_NATIVES_DIR/$package")
    else
        native_props+=(-p:OpenFoodNativeRid="$os-$arch" -p:OpenFoodNativeLibrary="$target/release/$prefix$library.$suffix")
    fi
    "$dotnet" pack "packages/dotnet/$package/$package.csproj" --configuration Release \
        --artifacts-path "$work/artifacts" -p:PackageOutputPath="$output" \
        -p:RestoreSources="$output" "${native_props[@]}"
}

pack OpenFood openfood_csharp
pack OpenFood.Off openfood_off_native
pack OpenFood.Usda openfood_usda_native
