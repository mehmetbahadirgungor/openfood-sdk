#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

# Run with an isolated PATH containing no unzip binary.
clean_bin="$work/clean bin"
mkdir -p "$clean_bin"
for cmd in bash cat cmp chmod dirname env grep head ln ls mkdir mktemp printf python3 rm stat test tr uname; do
    resolved=$(type -P -- "$cmd")
    ln -s -- "$resolved" "$clean_bin/$cmd"
done
export PATH="$clean_bin"
if command -v unzip >/dev/null 2>&1; then
    printf '%s\n' 'Test PATH unexpectedly contains unzip.' >&2
    exit 1
fi

source scripts/test/m12-zip.sh

# 1. Valid archive with spaces in paths/members, executable bit, test, list (LF-only), extract, extract-file.
fixture_dir="$work/archive fixtures"
archive="$fixture_dir/sample archive.zip"
mkdir -p "$fixture_dir"
python3 - "$archive" <<'PY'
import stat
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1], "w") as zf:
    dir_info = zipfile.ZipInfo("nested dir/")
    dir_info.external_attr = (stat.S_IFDIR | 0o755) << 16
    zf.writestr(dir_info, b"")

    script_info = zipfile.ZipInfo("nested dir/run tool.sh")
    script_info.external_attr = (stat.S_IFREG | 0o755) << 16
    zf.writestr(script_info, b"#!/bin/sh\necho ok\n")

    data_info = zipfile.ZipInfo("licenses/THIRD_PARTY_NOTICES.txt")
    data_info.external_attr = (stat.S_IFREG | 0o644) << 16
    zf.writestr(data_info, b"notice-bytes\n")
PY

m12_zip test "$archive"
entries=$(m12_zip list "$archive")
grep -Fxq 'nested dir/run tool.sh' <<< "$entries"
grep -Fxq 'licenses/THIRD_PARTY_NOTICES.txt' <<< "$entries"
if grep -q $'\r' <<< "$entries"; then
    printf '%s\n' 'm12_zip list emitted CR characters.' >&2
    exit 1
fi

extract_dir="$work/extracted space dir"
m12_zip extract "$archive" "$extract_dir"
test -x "$extract_dir/nested dir/run tool.sh"
test "$(cat "$extract_dir/licenses/THIRD_PARTY_NOTICES.txt")" = 'notice-bytes'

mkdir -p "$work/real parent"
ln -s "$work/real parent" "$work/link parent"
m12_zip extract "$archive" "$work/link parent/nested out"
test "$(cat "$work/real parent/nested out/licenses/THIRD_PARTY_NOTICES.txt")" = 'notice-bytes'

single_out="$work/single out/extracted file.sh"
m12_zip extract-file "$archive" 'nested dir/run tool.sh' "$single_out"
cmp -s "$single_out" "$extract_dir/nested dir/run tool.sh"

# 2. Missing entry & directory entry errors must fail non-zero and leave no partial output.
missing_out="$work/single out/missing.txt"
if m12_zip extract-file "$archive" 'does/not/exist.txt' "$missing_out" 2>"$work/missing.err"; then
    printf '%s\n' 'extract-file succeeded for a missing entry.' >&2
    exit 1
fi
test ! -e "$missing_out"
grep -Fq 'does/not/exist.txt' "$work/missing.err"

if m12_zip extract-file "$archive" 'nested dir/' "$missing_out" 2>"$work/dir.err"; then
    printf '%s\n' 'extract-file succeeded for a directory entry.' >&2
    exit 1
fi
test ! -e "$missing_out"

# 3. Malformed, truncated, and CRC-corrupted archives must fail non-zero.
garbage="$fixture_dir/not a zip.zip"
printf '%s\n' 'not a valid zip archive' > "$garbage"
for sub in test list; do
    if m12_zip "$sub" "$garbage" 2>/dev/null; then
        printf 'm12_zip %s accepted non-ZIP input.\n' "$sub" >&2
        exit 1
    fi
done
if m12_zip extract "$garbage" "$work/garbage-out" 2>/dev/null; then
    printf '%s\n' 'm12_zip extract accepted non-ZIP input.' >&2
    exit 1
fi

truncated="$fixture_dir/truncated.zip"
head -c 32 "$archive" > "$truncated"
if m12_zip test "$truncated" 2>/dev/null; then
    printf '%s\n' 'm12_zip test accepted truncated ZIP.' >&2
    exit 1
fi

corrupt_crc="$fixture_dir/corrupt crc.zip"
python3 - "$archive" "$corrupt_crc" <<'PY'
import sys
from pathlib import Path

raw = bytearray(Path(sys.argv[1]).read_bytes())
idx = raw.index(b"notice-bytes")
raw[idx] ^= 0xFF
Path(sys.argv[2]).write_bytes(raw)
PY
if m12_zip test "$corrupt_crc" 2>/dev/null; then
    printf '%s\n' 'm12_zip test accepted corrupt CRC32 ZIP.' >&2
    exit 1
fi
if m12_zip extract "$corrupt_crc" "$work/corrupt-out" 2>/dev/null; then
    printf '%s\n' 'm12_zip extract accepted corrupt CRC32 ZIP.' >&2
    exit 1
fi
test ! -e "$work/corrupt-out"
if m12_zip extract-file "$corrupt_crc" 'licenses/THIRD_PARTY_NOTICES.txt' "$work/corrupt-single.txt" 2>/dev/null; then
    printf '%s\n' 'm12_zip extract-file accepted corrupt CRC32 entry.' >&2
    exit 1
fi
test ! -e "$work/corrupt-single.txt"

# 4. Unsafe path traversal, absolute path, drive prefix, backslash, and symlink entries must be rejected.
python3 - "$fixture_dir" <<'PY'
import stat
import sys
import zipfile
from pathlib import Path

out = Path(sys.argv[1])
cases = {
    "traversal.zip": ("../escape.txt", (stat.S_IFREG | 0o644) << 16, b"bad"),
    "absolute.zip": ("/abs.txt", (stat.S_IFREG | 0o644) << 16, b"bad"),
    "drive.zip": ("C:/drive.txt", (stat.S_IFREG | 0o644) << 16, b"bad"),
    "backslash.zip": ("..\\back.txt", (stat.S_IFREG | 0o644) << 16, b"bad"),
    "symlink.zip": ("link.txt", (stat.S_IFLNK | 0o777) << 16, b"/etc/passwd"),
}
for filename, (entry_name, attr, body) in cases.items():
    with zipfile.ZipFile(out / filename, "w") as zf:
        info = zipfile.ZipInfo(entry_name)
        info.external_attr = attr
        zf.writestr(info, body)
PY
for unsafe in traversal.zip absolute.zip drive.zip backslash.zip symlink.zip; do
    if m12_zip test "$fixture_dir/$unsafe" 2>/dev/null; then
        printf 'm12_zip test accepted unsafe archive %s.\n' "$unsafe" >&2
        exit 1
    fi
    if m12_zip extract "$fixture_dir/$unsafe" "$work/unsafe-out" 2>/dev/null; then
        printf 'm12_zip extract accepted unsafe archive %s.\n' "$unsafe" >&2
        exit 1
    fi
done
test ! -e "$work/unsafe-out"
test ! -e "$work/escape.txt"

# 5. Verify against real staged NuGet/Kotlin ZIPs when present in the workspace.
kotlin_zip="$root/target/openfood-tools/jvm/kotlin-compiler-2.2.21.zip"
if [[ -f $kotlin_zip ]]; then
    m12_zip test "$kotlin_zip"
    m12_zip list "$kotlin_zip" | grep -Fxq 'kotlinc/bin/kotlinc'
fi
nupkg="$root/target/m12-windows-x64-retry/hosted-evidence/stage/packages/dotnet/OpenFood.0.1.0.nupkg"
if [[ -f $nupkg ]]; then
    m12_zip test "$nupkg"
    m12_zip list "$nupkg" | grep -Fxq 'licenses/THIRD_PARTY_NOTICES.txt'
    m12_zip extract-file "$nupkg" 'lib/net10.0/OpenFood.dll' "$work/OpenFood.dll"
    test -s "$work/OpenFood.dll"
fi

printf '%s\n' 'M12 portable ZIP helper checks passed without unzip.'
