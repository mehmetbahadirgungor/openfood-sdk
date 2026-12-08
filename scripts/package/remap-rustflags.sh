# Source this helper in release packaging scripts to strip host-local paths from binaries.
openfood_append_rustflags() {
    local separator=$'\x1f' flag
    local -a plain_flags
    if [[ ! ${CARGO_ENCODED_RUSTFLAGS+x} ]]; then
        # Cargo splits RUSTFLAGS on spaces. Encoded flags keep spaces inside a path.
        IFS=' ' read -r -a plain_flags <<< "${RUSTFLAGS:-}"
        CARGO_ENCODED_RUSTFLAGS=''
        for flag in "${plain_flags[@]+${plain_flags[@]}}"; do
            CARGO_ENCODED_RUSTFLAGS+="${CARGO_ENCODED_RUSTFLAGS:+$separator}$flag"
        done
    fi
    for flag in "$@"; do
        CARGO_ENCODED_RUSTFLAGS+="${CARGO_ENCODED_RUSTFLAGS:+$separator}$flag"
    done
    export CARGO_ENCODED_RUSTFLAGS
}

if [[ -n ${CARGO_LLVM_COV:-} ]]; then
    return 0 2>/dev/null || exit 0
fi
_openfood_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
_openfood_sysroot=$(rustc --print sysroot)
_openfood_cargo_home=${CARGO_HOME:-${HOME:-/build}/.cargo}
if [[ -n ${HOME:-} ]]; then
    openfood_append_rustflags "--remap-path-prefix=${HOME}=/build"
fi
openfood_append_rustflags "--remap-path-prefix=${_openfood_root}=/openfood-sdk" \
    "--remap-path-prefix=${_openfood_cargo_home}=/cargo" \
    "--remap-path-prefix=${_openfood_sysroot}=/rustc-sysroot"
unset _openfood_root _openfood_sysroot _openfood_cargo_home
