#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
dotnet=$(command -v -- "${DOTNET:-dotnet}")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export DOTNET_CLI_HOME="$work/dotnet-home" NUGET_PACKAGES="$work/nuget"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false DOTNET_NOLOGO=1
if [[ $# == 1 ]]; then
    feed=$(cd -- "$1" && pwd)
else
    feed="$work/dist"
    bash scripts/package/dotnet.sh "$feed"
fi

version=0.1.0
for package in OpenFood OpenFood.Off OpenFood.Usda; do
    entries=$(unzip -Z1 "$feed/$package.$version.nupkg")
    rg -qx 'licenses/LICENSE-MIT' <<< "$entries"
    rg -qx 'licenses/LICENSE-APACHE' <<< "$entries"
    rg -qx 'licenses/THIRD_PARTY_NOTICES.txt' <<< "$entries"
    rg -qx 'README.md' <<< "$entries"
    rg -qx "lib/net10.0/$package.xml" <<< "$entries"
done

if "$dotnet" pack packages/dotnet/OpenFood/OpenFood.csproj --configuration Release \
    --artifacts-path "$work/guard-artifacts" --output "$work/guard-fail" >/dev/null 2>&1; then
    printf '%s\n' 'Expected dotnet pack without native assets to fail VerifyOpenFoodNativeAssets guard.' >&2
    exit 1
fi
mkdir -p "$work/empty-natives"
if "$dotnet" pack packages/dotnet/OpenFood/OpenFood.csproj --configuration Release \
    --artifacts-path "$work/guard-empty-artifacts" --output "$work/guard-empty-fail" \
    -p:OpenFoodNativeDir="$work/empty-natives" >/dev/null 2>&1; then
    printf '%s\n' 'Expected dotnet pack with empty OpenFoodNativeDir to fail VerifyOpenFoodNativeAssets guard.' >&2
    exit 1
fi

run_consumer() {
    local mode=$1 constants=$2
    shift 2
    local directory="$work/$mode" package
    mkdir -p "$directory"
    if [[ $mode == core ]]; then
        cp "$root/packages/dotnet/tests/client/Program.cs" "$directory/Program.cs"
    else
        cp "$root/packages/dotnet/tests/packages/ProviderConsumer.cs" "$directory/Program.cs"
    fi
    {
        cat <<PROJECT
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net10.0</TargetFramework>
    <ImplicitUsings>enable</ImplicitUsings>
    <Nullable>enable</Nullable>
    <TreatWarningsAsErrors>true</TreatWarningsAsErrors>
    <DefineConstants>$constants</DefineConstants>
  </PropertyGroup>
  <ItemGroup>
PROJECT
        for package in "$@"; do
            printf '    <PackageReference Include="%s" Version="[%s]" />\n' "$package" "$version"
        done
        printf '  </ItemGroup>\n</Project>\n'
    } > "$directory/Consumer.csproj"
    (
        cd "$directory"
        export PATH="$work"
        unset LD_LIBRARY_PATH DYLD_LIBRARY_PATH
        if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
            printf '%s\n' 'Rust tooling must be absent from the NuGet consumer PATH.' >&2
            exit 1
        fi
        "$dotnet" restore Consumer.csproj --source "$feed"
        "$dotnet" build Consumer.csproj --no-restore --configuration Release --output bin/consumer
        "$dotnet" bin/consumer/Consumer.dll "$root/tests/fixtures/common/food.json"
    )
}

run_consumer core '' OpenFood
run_consumer off OFF OpenFood.Off
run_consumer usda USDA OpenFood.Usda
run_consumer both 'OFF;USDA' OpenFood.Off OpenFood.Usda

extract_library() {
    local archive=$1 id=$2 entry
    entry=$(unzip -Z1 "$archive" | rg "/(lib)?openfood_${id}_native\.(so|dylib|dll)$")
    unzip -p "$archive" "$entry" > "$work/${entry##*/}"
    printf '%s\n' "$work/${entry##*/}"
}

OPENFOOD_OFF_LIBRARY=$(extract_library "$feed/OpenFood.Off.$version.nupkg" off) \
OPENFOOD_USDA_LIBRARY=$(extract_library "$feed/OpenFood.Usda.$version.nupkg" usda) \
    cargo test --locked -p openfood-provider-native --test libraries -- --ignored
