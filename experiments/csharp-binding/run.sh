#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
dotnet="$(command -v dotnet)"
case "$(uname -s)" in
  Linux) os=linux; library=libpoc_callback.so ;;
  Darwin) os=osx; library=libpoc_callback.dylib ;;
  MINGW*|MSYS*|CYGWIN*) os=win; library=poc_callback.dll ;;
  *) echo "Unsupported platform" >&2; exit 2 ;;
esac
case "$(rustc -vV | sed -n 's/^host: \([^-]*\)-.*/\1/p')" in
  x86_64) arch=x64 ;;
  aarch64|arm64) arch=arm64 ;;
  *) echo "Unsupported Rust host architecture" >&2; exit 2 ;;
esac

rid="$os-$arch"
mkdir -p "$work/binding/runtimes/$rid/native" "$work/consumer"
cp "$root"/{Binding.csproj,Client.cs,AsyncOperation.cs} "$work/binding"
cp "$root"/{Callback.csproj,Program.cs} "$work/consumer"
rustc --edition 2024 --crate-type cdylib "$root/callback.rs" \
  -o "$work/binding/runtimes/$rid/native/$library"
export NUGET_PACKAGES="$work/nuget-cache"
"$dotnet" pack "$work/binding/Binding.csproj" --output "$work/feed" -p:NuGetAudit=false
for provider in Off Usda; do
  mkdir "$work/$provider"
  cp "$root/providers/Provider.csproj" "$work/$provider/$provider.csproj"
  cp "$root/providers/$provider.cs" "$work/$provider/"
  "$dotnet" pack "$work/$provider/$provider.csproj" --output "$work/feed" \
    -p:NuGetAudit=false "-p:RestoreSources=$work/feed" "-p:PackageId=OpenFood.Poc.$provider"
done
PATH="$work/consumer" "$dotnet" restore "$work/consumer/Callback.csproj" \
  --source "$work/feed" -p:NuGetAudit=false
PATH="$work/consumer" "$dotnet" build "$work/consumer/Callback.csproj" \
  --no-restore --output "$work/artifacts"
PATH="$work/consumer" "$dotnet" "$work/artifacts/Callback.dll"
