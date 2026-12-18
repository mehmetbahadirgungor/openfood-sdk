#!/usr/bin/env bash
# Dry-run-by-default helper to publish Decision B2 SwiftPM remote repositories
# (openfood-swift, openfood-off-swift, openfood-usda-swift) at tag 0.1.0 once
# GitHub Release v0.1.0 hosts the verified .xcframework.zip assets.
set -euo pipefail

usage() {
    cat >&2 <<'EOF'
Usage: publish-swiftpm-repos.sh --stage <swiftpm-stage-dir> [--version 0.1.0] [--owner mehmetbahadirgungor] [--execute]

By default this script runs in DRY-RUN mode: it verifies the stage, validates
that the target GitHub Release v<version> XCFramework URLs return HTTP 200 (if
--check-urls is passed), and prints the exact git/gh operations without making
any remote mutations. Pass --execute ONLY after explicit final publication
authorization and after GitHub Release v0.1.0 assets are live.
EOF
    exit 2
}

stage=''
version='0.1.0'
owner='mehmetbahadirgungor'
execute=false
check_urls=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --stage) stage=$2; shift 2 ;;
        --version) version=$2; shift 2 ;;
        --owner) owner=$2; shift 2 ;;
        --check-urls) check_urls=true; shift ;;
        --execute) execute=true; shift ;;
        *) usage ;;
    esac
done
[[ -n $stage ]] || usage

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
python3 scripts/release/prepare-swiftpm-release.py verify --stage "$stage" --version "$version"

if [[ $check_urls == true || $execute == true ]]; then
    for name in OpenFoodBridgeFFI OpenFoodOffNative OpenFoodUsdaNative; do
        url="https://github.com/$owner/openfood-sdk/releases/download/v$version/${name}-${version}.xcframework.zip"
        code=$(curl -sSL -o /dev/null -w '%{http_code}' --head "$url" || true)
        if [[ $code != 200 ]]; then
            printf 'Expected HTTP 200 for live release asset %s, got %s\n' "$url" "$code" >&2
            exit 1
        fi
        printf 'Verified live release asset (%s): %s\n' "$code" "$url"
    done
fi

# Strict dependency order: core first, then providers.
for repo in openfood-swift openfood-off-swift openfood-usda-swift; do
    src="$stage/repos/$repo"
    remote="https://github.com/$owner/$repo.git"
    if [[ $execute == false ]]; then
        printf '[DRY-RUN] Would create/push %s tag %s from %s\n' "$remote" "$version" "$src"
        continue
    fi
    if ! gh repo view "$owner/$repo" >/dev/null 2>&1; then
        gh repo create "$owner/$repo" --public \
            --description "SwiftPM distribution repository for $repo (OpenFood SDK)"
    fi
    work=$(mktemp -d)
    cp -R "$src/." "$work/"
    git -C "$work" init -b main
    git -C "$work" add .
    git -C "$work" commit -m "Release $version"
    git -C "$work" tag -a "$version" -m "OpenFood SwiftPM $repo $version"
    git -C "$work" remote add origin "$remote"
    git -C "$work" push -u origin main
    git -C "$work" push origin "$version"
    rm -rf -- "$work"
    printf 'Published %s at tag %s\n' "$remote" "$version"
done
