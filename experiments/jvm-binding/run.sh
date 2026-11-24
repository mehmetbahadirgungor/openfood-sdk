#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: bash run.sh /path/to/libpoc_native_off.so /path/to/libpoc_native_usda.so" >&2
  exit 2
fi

for command in javac java jar clang++; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "Missing prerequisite: $command" >&2
    exit 1
  fi
done

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
output="$(mktemp -d "${TMPDIR:-/tmp}/openfood-jni-poc.XXXXXXXX")"
mkdir -p "$output/classes" "$output/include"
java_home="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"

javac -h "$output/include" -d "$output/classes" "$script_dir/NativeProvider.java"
clang++ -std=c++17 -O2 -fPIC -shared \
  -I"$java_home/include" -I"$java_home/include/linux" \
  -I"$output/include" \
  "$script_dir/poc_jni.cpp" -ldl -o "$output/libpoc_jni.so"
jar --create --file "$output/openfood-jni-poc.jar" -C "$output/classes" .

java_bin="$(readlink -f "$(command -v java)")"
runtime_path="$(dirname "$java_bin")"
for tool in cargo rustc; do
  if /usr/bin/bash -c 'PATH="$1" command -v "$2" >/dev/null 2>&1' \
      _ "$runtime_path" "$tool"; then
    echo "POC-007 runtime check must not expose $tool on PATH." >&2
    exit 2
  fi
done

env PATH="$runtime_path" \
  POC_JNI_LIBRARY="$output/libpoc_jni.so" \
  POC_NATIVE_OFF="$(realpath "$1")" \
  POC_NATIVE_USDA="$(realpath "$2")" \
  "$java_bin" -cp "$output/openfood-jni-poc.jar" poc.NativeProvider
echo "JAR: $output/openfood-jni-poc.jar"
