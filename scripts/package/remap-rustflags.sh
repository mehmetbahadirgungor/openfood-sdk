# Source this helper in release packaging scripts to strip host-local paths from binaries.
if [[ -n ${CARGO_LLVM_COV:-} ]]; then
    return 0 2>/dev/null || exit 0
fi
_openfood_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
_openfood_sysroot=$(rustc --print sysroot)
_openfood_cargo_home=${CARGO_HOME:-${HOME:-/build}/.cargo}
_openfood_remap="--remap-path-prefix=${_openfood_root}=/openfood-sdk --remap-path-prefix=${_openfood_cargo_home}=/cargo --remap-path-prefix=${_openfood_sysroot}=/rustc-sysroot"
if [[ -n ${HOME:-} ]]; then
    _openfood_remap+=" --remap-path-prefix=${HOME}=/build"
fi
export RUSTFLAGS="${RUSTFLAGS:+$RUSTFLAGS }${_openfood_remap}"
unset _openfood_root _openfood_sysroot _openfood_cargo_home _openfood_remap
