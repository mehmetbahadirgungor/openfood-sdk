#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/native-platform.sh
source scripts/test/m12-zip.sh
openfood_native_platform
dotnet=$(command -v -- "${DOTNET:-dotnet}")
if [[ ${OPENFOOD_M12_DOTNET:-} == 1 ]]; then
    source scripts/test/m12-dotnet.sh
    m12_verify_dotnet "$dotnet"
fi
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
case "$native_arch" in
    x64) other_arch=arm64 ;;
    arm64) other_arch=x64 ;;
esac
rid=$native_rid
for package in OpenFood OpenFood.Off OpenFood.Usda; do
    entries=$(m12_zip list "$feed/$package.$version.nupkg")
    grep -Eqx 'licenses/LICENSE-MIT' <<< "$entries"
    grep -Eqx 'licenses/LICENSE-APACHE' <<< "$entries"
    grep -Eqx 'licenses/THIRD_PARTY_NOTICES.txt' <<< "$entries"
    grep -Eqx 'README.md' <<< "$entries"
    grep -Eqx "lib/net10.0/$package.xml" <<< "$entries"
    m12_zip extract-file "$feed/$package.$version.nupkg" "lib/net10.0/$package.dll" "$work/$package.dll"
    grep -aFq -- '/_/obj' "$work/$package.dll"
    if grep -aFq -- "$root" "$work/$package.dll" || grep -aFq -- "$work" "$work/$package.dll"; then
        printf '%s\n' "Local paths leaked into $package.dll." >&2
        exit 1
    fi
done

pack_core() {
    local case_name=$1
    shift
    "$dotnet" pack packages/dotnet/OpenFood/OpenFood.csproj --configuration Release \
        --artifacts-path "$work/guard-artifacts-$case_name" -p:PackageOutputPath="$(openfood_native_path "$work/guard-$case_name")" "$@"
}

reject_pack() {
    local case_name=$1 message=$2
    shift 2
    if pack_core "$case_name" "$@" > "$work/$case_name.log" 2>&1 || ! grep -Fq -- "$message" "$work/$case_name.log"; then
        cat "$work/$case_name.log" >&2
        printf 'Expected NuGet native guard failure in %s.\n' "$case_name" >&2
        exit 1
    fi
    printf 'PASS NuGet native asset guard (%s)\n' "$case_name"
}

library="${lib_prefix}openfood_csharp.$lib_suffix"
mkdir -p "$work/empty" "$work/misplaced" "$work/fake/$rid/native" "$work/truncated/$rid/native" \
    "$work/wrong-arch/$native_os-$other_arch/native" "$work/correct/$rid/native"
m12_zip extract-file "$feed/OpenFood.$version.nupkg" "runtimes/$rid/native/$library" "$work/correct/$rid/native/$library"
cp -- "$work/correct/$rid/native/$library" "$work/misplaced/$library"
if [[ $native_os == osx && $(lipo -archs "$work/correct/$rid/native/$library") == *' '* ]]; then
    lipo -thin "$(uname -m)" "$work/correct/$rid/native/$library" \
        -output "$work/wrong-arch/$native_os-$other_arch/native/$library"
else
    cp -- "$work/correct/$rid/native/$library" "$work/wrong-arch/$native_os-$other_arch/native/$library"
fi
printf '%s\n' 'not a native library' > "$work/fake/$rid/native/$library"
head -c 512 "$work/correct/$rid/native/$library" > "$work/truncated/$rid/native/$library"
reject_pack missing 'require one of OpenFoodNativeLibrary or OpenFoodNativeDir'
reject_pack empty 'contains no native libraries' "-p:OpenFoodNativeDir=$(openfood_native_path "$work/empty")"
reject_pack misplaced 'must use <rid>/native/<library>' "-p:OpenFoodNativeDir=$(openfood_native_path "$work/misplaced")"
reject_pack fake 'native binary does not match' "-p:OpenFoodNativeDir=$(openfood_native_path "$work/fake")"
reject_pack truncated 'native binary does not match' "-p:OpenFoodNativeDir=$(openfood_native_path "$work/truncated")"
reject_pack wrong-arch 'native binary does not match' "-p:OpenFoodNativeDir=$(openfood_native_path "$work/wrong-arch")"
reject_pack wrong-rid 'Unsupported OpenFood native RID' \
    "-p:OpenFoodNativeLibrary=$(openfood_native_path "$work/correct/$rid/native/$library")" -p:OpenFoodNativeRid=unknown-x64
pack_core valid "-p:OpenFoodNativeDir=$(openfood_native_path "$work/correct")"
entries=$(m12_zip list "$work/guard-valid/OpenFood.$version.nupkg")
grep -Fxq "runtimes/$rid/native/$library" <<< "$entries"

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
        if [[ ${OPENFOOD_M12_DOTNET:-} == 1 ]]; then m12_verify_dotnet "$dotnet"; fi
        RestoreSources=$(openfood_native_path "$feed") "$dotnet" restore Consumer.csproj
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
    entry="runtimes/$rid/native/${lib_prefix}openfood_${id}_native.$lib_suffix"
    m12_zip extract-file "$archive" "$entry" "$work/${entry##*/}"
    openfood_native_path "$work/${entry##*/}"
}

if [[ ${OPENFOOD_SKIP_CARGO_LIBRARY_TEST:-0} != 1 ]]; then
    OPENFOOD_OFF_LIBRARY=$(extract_library "$feed/OpenFood.Off.$version.nupkg" off) \
    OPENFOOD_USDA_LIBRARY=$(extract_library "$feed/OpenFood.Usda.$version.nupkg" usda) \
        cargo test --locked -p openfood-provider-native --test libraries -- --ignored
fi
