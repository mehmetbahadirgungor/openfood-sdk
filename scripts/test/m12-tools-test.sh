#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/test/m12-tools.sh
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

tool="$work/working command"
printf '%s\n' '#!/bin/sh' 'exit 0' > "$tool"
chmod +x -- "$tool"
m12_require_commands bash "$tool"

cat > "$work/rustup" <<'SH'
#!/bin/sh
printf '%s\n' 'Rust setup started before checking for missing tools.' >&2
exit 1
SH
chmod +x -- "$work/rustup"
bash_path=$(command -v bash)
if PATH="$work" GITHUB_PATH="$work/paths" GITHUB_ENV="$work/env" RUNNER_TEMP="$work" \
    RUSTUP_TOOLCHAIN=1.96.0 "$bash_path" scripts/test/m12-standard-tools.sh > "$work/bootstrap.log" 2>&1; then
    printf '%s\n' 'Bootstrap accepted a PATH missing required commands.' >&2
    exit 1
fi
for tool in jq openssl unzip sha256sum; do
    grep -Fxq "Missing M12 validation command: $tool" "$work/bootstrap.log"
done
if grep -Fq 'Rust setup started' "$work/bootstrap.log"; then
    cat "$work/bootstrap.log" >&2
    exit 1
fi
test ! -e "$work/paths"
test ! -e "$work/env"
printf '%s\n' 'M12 tool preflight checks passed.'
