#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/new-output-directory.sh
source scripts/test/m12-tools.sh
: "${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK directory}"
: "${ANDROID_NDK_HOME:=$ANDROID_HOME/ndk/28.2.13676358}"
export ANDROID_NDK_HOME
verify_only=false
if [[ ${1:-} == --verify ]]; then
    verify_only=true
    shift
fi
if [[ $# != 1 ]]; then
    printf 'Usage: %s <new staging directory> | --verify <existing staging directory>\n' "$0" >&2
    exit 2
fi
ndk_tools="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"
build_tools="$ANDROID_HOME/build-tools/36.0.0"
m12_require_commands python3 "$ndk_tools/llvm-readelf" "$build_tools/zipalign" "$build_tools/apksigner"
if [[ $verify_only == false ]]; then
    m12_require_commands cargo rustc flutter unzip "${GRADLE:-gradle}" "${JAVA:-java}" "${JAR:-jar}" "${KOTLINC:-kotlinc}" \
        "$ndk_tools/aarch64-linux-android24-clang" "$ndk_tools/x86_64-linux-android24-clang" \
        "$ndk_tools/llvm-ar" "$ndk_tools/llvm-strip"
fi
if [[ $verify_only == false ]]; then openfood_new_output_directory "$1"; fi
stage=$(cd -- "$1" && pwd)
if [[ $verify_only == false ]]; then
    mkdir -- "$stage/consumers"
    bash scripts/package/jvm.sh --android "$stage/aar"
    for provider in core off usda both; do
        OPENFOOD_ANDROID_PROVIDERS=$provider bash scripts/test/jvm-android.sh \
            --build-only "$stage/aar" "$stage/consumers/jvm-$provider.apk"
    done
    bash scripts/test/flutter-android-release.sh "$ndk_tools" "$stage/consumers"
fi

for consumer in jvm-core jvm-off jvm-usda jvm-both openfood-pantry-android-arm64; do
    apk="$stage/consumers/$consumer.apk"
    "$build_tools/zipalign" -c -P 16 4 "$apk"
    "$build_tools/apksigner" verify "$apk"
done
python3 - "$ndk_tools/llvm-readelf" "$stage" <<'PY'
import io
from pathlib import Path
import subprocess
import sys
import tempfile
from xml.etree import ElementTree
from zipfile import ZipFile

readelf, stage = sys.argv[1], Path(sys.argv[2])
notice = Path('THIRD_PARTY_NOTICES.txt').read_bytes()
for package, library in [('openfood', 'uniffi'), ('openfood-off', 'off_native'), ('openfood-usda', 'usda_native')]:
    artifacts = stage / 'aar'
    stem = f'{package}-android-0.1.0'
    pom = ElementTree.parse(artifacts / f'{stem}.pom')
    if (pom.findtext('{*}groupId'), pom.findtext('{*}artifactId'), pom.findtext('{*}version')) != (
        'io.github.mehmetbahadirgungor',
        f'{package}-android',
        '0.1.0',
    ):
        raise SystemExit(f'Incorrect Android package coordinates: {stem}')
    if not pom.findtext('{*}scm/{*}developerConnection'):
        raise SystemExit(f'Missing SCM developerConnection in Android POM: {stem}')
    with ZipFile(artifacts / f'{stem}.aar') as aar:
        for abi in ('arm64-v8a', 'x86_64'):
            if f'jni/{abi}/libopenfood_{library}.so' not in aar.namelist():
                raise SystemExit(f'Missing {abi} payload: {stem}')
        with ZipFile(io.BytesIO(aar.read('classes.jar'))) as classes:
            if classes.read(f'META-INF/{package}/THIRD_PARTY_NOTICES.txt') != notice:
                raise SystemExit(f'Incorrect notices: {stem}')

checked = 0
with tempfile.TemporaryDirectory() as work:
    library_path = Path(work) / 'library.so'
    bundles = sorted((stage / 'aar').glob('*.aar')) + sorted((stage / 'consumers').glob('*.apk'))
    for bundle in bundles:
        with ZipFile(bundle) as archive:
            for member in archive.namelist():
                if not member.endswith('.so'):
                    continue
                library_path.write_bytes(archive.read(member))
                headers = subprocess.check_output([readelf, '--wide', '--program-headers', library_path], text=True)
                segments = [int(line.split()[-1], 16) for line in headers.splitlines() if line.lstrip().startswith('LOAD ')]
                if not segments or min(segments) < 16384:
                    raise SystemExit(f'Invalid 16 KiB load alignment: {bundle.name}/{member}')
                if Path(member).name.startswith('libopenfood_'):
                    dynamic = subprocess.check_output([readelf, '-d', library_path], text=True)
                    if not any('(FLAGS_1)' in line and 'NODELETE' in line for line in dynamic.splitlines()):
                        raise SystemExit(f'Missing DF_1_NODELETE: {bundle.name}/{member}')
                checked += 1
print(f'Verified Android artifact versions, notice contents, DF_1_NODELETE and alignment of {checked} packaged ELF libraries.')
PY
