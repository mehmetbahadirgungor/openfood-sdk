#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/remap-rustflags.sh
source scripts/package/native-platform.sh
source scripts/package/new-output-directory.sh
if [[ $# != 1 ]]; then
    printf 'Usage: %s <new-output-directory>\n' "$0" >&2
    exit 2
fi
dotnet=$(command -v -- "${DOTNET:-dotnet}")
if [[ ${OPENFOOD_M12_DOTNET:-} == 1 ]]; then
    source scripts/test/m12-dotnet.sh
    m12_verify_dotnet "$dotnet"
fi
openfood_new_output_directory "$1"
output=$(cd -- "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export DOTNET_CLI_HOME="$work/dotnet-home" NUGET_PACKAGES="$work/nuget"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false DOTNET_NOLOGO=1

openfood_native_platform

cargo build --locked --release -p openfood-csharp -p openfood-off-native -p openfood-usda-native
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
pack() {
    local package=$1 library=$2
    local native_props=()
    if [[ -n ${OPENFOOD_DOTNET_NATIVES_DIR:-} && -d "$OPENFOOD_DOTNET_NATIVES_DIR/$package" ]]; then
        native_props+=(-p:OpenFoodNativeDir="$OPENFOOD_DOTNET_NATIVES_DIR/$package")
    else
        native_props+=(-p:OpenFoodNativeRid="$native_rid" -p:OpenFoodNativeLibrary="$(openfood_native_path "$target/release/$lib_prefix$library.$lib_suffix")")
    fi
    "$dotnet" pack "packages/dotnet/$package/$package.csproj" --configuration Release \
        --artifacts-path "$work/artifacts" -p:PackageOutputPath="$(openfood_native_path "$output")" \
        -p:RestoreSources="$(openfood_native_path "$output")" "${native_props[@]}"
}

pack OpenFood openfood_csharp
pack OpenFood.Off openfood_off_native
pack OpenFood.Usda openfood_usda_native
