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
_openfood_sysroot=${_openfood_sysroot%$'\r'}
_openfood_cargo_home=${CARGO_HOME:-${HOME:-/build}/.cargo}
_openfood_home=${HOME:-}
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        # MSYS treats path-like environment values as lists. Preserve Cargo's encoded flags verbatim.
        export MSYS2_ENV_CONV_EXCL="${MSYS2_ENV_CONV_EXCL:+$MSYS2_ENV_CONV_EXCL;}CARGO_ENCODED_RUSTFLAGS"
        for _openfood_path_format in -am -aw; do
            if [[ -n $_openfood_home ]]; then
                openfood_append_rustflags "--remap-path-prefix=$(cygpath "$_openfood_path_format" -- "$_openfood_home")=/build"
            fi
            openfood_append_rustflags \
                "--remap-path-prefix=$(cygpath "$_openfood_path_format" -- "$_openfood_root")=/openfood-sdk" \
                "--remap-path-prefix=$(cygpath "$_openfood_path_format" -- "$_openfood_cargo_home")=/cargo" \
                "--remap-path-prefix=$(cygpath "$_openfood_path_format" -- "$_openfood_sysroot")=/rustc-sysroot"
        done
        unset _openfood_path_format
        ;;
esac
if [[ -n $_openfood_home ]]; then
    openfood_append_rustflags "--remap-path-prefix=${_openfood_home}=/build"
fi
openfood_append_rustflags "--remap-path-prefix=${_openfood_root}=/openfood-sdk" \
    "--remap-path-prefix=${_openfood_cargo_home}=/cargo" \
    "--remap-path-prefix=${_openfood_sysroot}=/rustc-sysroot"
unset _openfood_root _openfood_sysroot _openfood_cargo_home _openfood_home
