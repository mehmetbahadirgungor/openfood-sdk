# Select package names using the native Rust host, including on Windows under an emulated shell.
openfood_native_platform() {
    native_host=$(rustc --print host-tuple) || return
    native_host=${native_host%$'\r'}
    case "$native_host" in
        x86_64-*) native_arch=x64; jna_arch=x86-64 ;;
        aarch64-*) native_arch=arm64; jna_arch=aarch64 ;;
        *) printf 'Unsupported native host architecture: %s\n' "$native_host" >&2; return 1 ;;
    esac
    case "$native_host" in
        *-unknown-linux-gnu) native_os=linux; jna_os=linux; lib_prefix=lib; lib_suffix=so; exe_suffix= ;;
        *-apple-darwin) native_os=osx; jna_os=darwin; lib_prefix=lib; lib_suffix=dylib; exe_suffix= ;;
        *-pc-windows-msvc)
            native_os=win; jna_os=win32; lib_prefix=; lib_suffix=dll; exe_suffix=.exe
            host_cygpath=$(command -v cygpath) || return
            ;;
        *) printf 'Unsupported native host: %s\n' "$native_host" >&2; return 1 ;;
    esac
    dart_os=$native_os
    if [[ $native_os == osx ]]; then dart_os=macos; fi
    if [[ $native_os == win ]]; then dart_os=windows; fi
    dart_abi="${dart_os}_${native_arch}"
    jna_resource="$jna_os-$jna_arch"
    native_rid="$native_os-$native_arch"
}

openfood_native_path() {
    if [[ $native_os == win ]]; then
        "$host_cygpath" -am -- "$1"
    else
        printf '%s\n' "$1"
    fi
}
