#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
package_id=$(cargo pkgid --locked -p openfood)
package_id=${package_id%$'\r'}
version=${package_id##*#}
version=${version##*@}

dependency_tree=$(cargo tree --locked -p openfood --edges normal --prefix none)
if [[ "$dependency_tree" == *'openfood-off '* || "$dependency_tree" == *'openfood-usda '* ]]; then
    printf '%s\n' 'The public Rust SDK must install independently of the official providers.' >&2
    exit 1
fi

package_test=$(mktemp -d)
trap 'rm -rf -- "$package_test"' EXIT
# Cargo can reuse an unpacked sibling crate with the same version from a previous run.
export CARGO_TARGET_DIR="$package_test/target"
cargo package --locked --workspace --exclude openfood-provider-live-checks \
    --exclude openfood-client-wire --exclude openfood-csharp --exclude openfood-dart-bridge --exclude openfood-javascript \
    --exclude openfood-python --exclude openfood-uniffi \
    --exclude openfood-provider-native \
    --exclude openfood-off-native --exclude openfood-usda-native \
    --exclude openfood-provider-web --exclude openfood-off-web --exclude openfood-usda-web \
    --exclude openfood-provider-wire --allow-dirty

for crate in openfood openfood-core openfood-provider openfood-types openfood-off openfood-usda; do
    archive="$CARGO_TARGET_DIR/package/$crate-$version.crate"
    entries=$(tar -tzf "$archive")
    for required in LICENSE-MIT LICENSE-APACHE README.md; do
        if ! grep -Fxq "$crate-$version/$required" <<< "$entries"; then
            printf 'Missing %s in %s\n' "$required" "$archive" >&2
            exit 1
        fi
    done
    tar -xzf "$archive" -C "$package_test"
done

mkdir "$package_test/src" "$package_test/tests"
cp examples/rust/src/main.rs "$package_test/src/main.rs"
cat > "$package_test/Cargo.toml" <<EOF
[package]
name = "openfood-package-consumer"
version = "0.1.0"
edition = "2024"

[dependencies]
futures = "0.3.33"
openfood = { path = "openfood-$version" }

[patch.crates-io]
openfood-core = { path = "openfood-core-$version" }
openfood-provider = { path = "openfood-provider-$version" }
openfood-types = { path = "openfood-types-$version" }
EOF

output=$(cargo run --quiet --offline --manifest-path "$package_test/Cargo.toml")
[[ "$output" == 'Oats [pantry]' ]]
printf '%s\n' "$output"

cp tests/integration/providers/live.rs "$package_test/tests/providers.rs"
cat >> "$package_test/Cargo.toml" <<EOF

[dev-dependencies]
http = "1.4.0"
openfood-core = { path = "openfood-core-$version" }
openfood-provider = { path = "openfood-provider-$version" }
openfood-types = { path = "openfood-types-$version" }
openfood-off = { path = "openfood-off-$version" }
openfood-usda = { path = "openfood-usda-$version" }
tokio = { version = "1.54.1", default-features = false, features = ["net", "rt", "time"] }
EOF

cargo test --offline --manifest-path "$package_test/Cargo.toml" --test providers \
    independent_provider_crates_share_a_core_registry -- --exact

archives=${OPENFOOD_VERIFIED_ARCHIVES:-$root/target/package}
mkdir -p -- "$archives"
for crate in openfood openfood-core openfood-provider openfood-types openfood-off openfood-usda; do
    cp -- "$CARGO_TARGET_DIR/package/$crate-$version.crate" "$archives/"
done
