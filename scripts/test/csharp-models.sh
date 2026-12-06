#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
dotnet=$(command -v -- "${DOTNET:-dotnet}")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export DOTNET_CLI_HOME="$work/dotnet-home"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false DOTNET_NOLOGO=1
"$dotnet" build packages/dotnet/tests/models/ModelConsumer.csproj --configuration Release \
    -p:BaseOutputPath="$work/bin/" -p:BaseIntermediateOutputPath="$work/obj/"
"$dotnet" "$work/bin/Release/net10.0/ModelConsumer.dll" tests/fixtures/common/food.json
