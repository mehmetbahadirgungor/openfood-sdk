#!/usr/bin/env bash

_m12_zip_dir=${BASH_SOURCE[0]%/*}
[[ $_m12_zip_dir != "${BASH_SOURCE[0]}" ]] || _m12_zip_dir=.
_m12_zip_py="$(cd -- "$_m12_zip_dir" && pwd)/m12-zip.py"
unset _m12_zip_dir

m12_zip_python() {
    local candidate
    for candidate in "${PYTHON:-}" "${HOST_PYTHON:-}" python3 python; do
        if [[ -n $candidate ]] && command -v -- "$candidate" >/dev/null 2>&1; then
            if "$candidate" -c 'import zipfile' >/dev/null 2>&1; then
                printf '%s\n' "$candidate"
                return 0
            fi
        fi
    done
    printf '%s\n' 'Missing M12 validation command: python (with zipfile)' >&2
    return 1
}

m12_zip_native_path() {
    case "$(uname -s)" in
        MINGW*|MSYS*|CYGWIN*) cygpath -am -- "$1" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

m12_zip() {
    local command=$1 archive=$2 py py_script native_archive native_dest
    shift 2
    py=$(m12_zip_python) || return
    py_script=$(m12_zip_native_path "$_m12_zip_py") || return
    native_archive=$(m12_zip_native_path "$archive") || return
    case "$command" in
        test|list)
            MSYS2_ARG_CONV_EXCL='*' "$py" "$py_script" "$command" "$native_archive"
            ;;
        extract)
            native_dest=$(m12_zip_native_path "$1") || return
            MSYS2_ARG_CONV_EXCL='*' "$py" "$py_script" extract "$native_archive" "$native_dest"
            ;;
        extract-file)
            native_dest=$(m12_zip_native_path "$2") || return
            MSYS2_ARG_CONV_EXCL='*' "$py" "$py_script" extract-file "$native_archive" "$1" "$native_dest"
            ;;
        *)
            printf 'Unsupported m12_zip command: %s\n' "$command" >&2
            return 2
            ;;
    esac
}
