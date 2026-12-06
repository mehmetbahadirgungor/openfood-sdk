#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
dotnet=$(command -v -- "${DOTNET:-dotnet}")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export DOTNET_CLI_HOME="$work/dotnet-home"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false DOTNET_NOLOGO=1
cargo build --locked --release -p openfood-csharp
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
case "$(uname -s)" in
    Linux) library=libopenfood_csharp.so ;;
    Darwin) library=libopenfood_csharp.dylib ;;
    MINGW*|MSYS*|CYGWIN*) library=openfood_csharp.dll ;;
    *) printf '%s\n' 'Unsupported C# client check host.' >&2; exit 1 ;;
esac
"$dotnet" build packages/dotnet/tests/client/ClientConsumer.csproj --configuration Release \
    --artifacts-path "$work/artifacts" --output "$work/consumer"
cp -- "$target/release/$library" "$work/consumer/"
(
    export PATH="$work"
    if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
        printf '%s\n' 'Rust tooling must be absent from the .NET consumer PATH.' >&2
        exit 1
    fi
    "$dotnet" "$work/consumer/ClientConsumer.dll" tests/fixtures/common/food.json
)
