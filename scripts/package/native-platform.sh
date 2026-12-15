# Select package names using the native Rust host, including on Windows under an emulated shell.
openfood_native_platform() {
    if command -v rustc >/dev/null 2>&1; then
        native_host=$(rustc --print host-tuple) || return
        native_host=${native_host%$'\r'}
    else
        local sys arch
        sys=$(uname -s)
        arch=$(uname -m)
        case "$sys" in
            Linux)
                case "$arch" in
                    x86_64) native_host=x86_64-unknown-linux-gnu ;;
                    aarch64|arm64) native_host=aarch64-unknown-linux-gnu ;;
                    *) printf 'Unsupported Linux arch: %s\n' "$arch" >&2; return 1 ;;
                esac
                ;;
            Darwin)
                case "$arch" in
                    x86_64) native_host=x86_64-apple-darwin ;;
                    arm64|aarch64) native_host=aarch64-apple-darwin ;;
                    *) printf 'Unsupported Darwin arch: %s\n' "$arch" >&2; return 1 ;;
                esac
                ;;
            MINGW*|MSYS*|CYGWIN*)
                local win_arch="${RUNNER_ARCH:-${PROCESSOR_ARCHITEW6432:-${PROCESSOR_ARCHITECTURE:-$arch}}}"
                local win_arch_up
                win_arch_up=$(printf '%s' "$win_arch" | tr '[:lower:]' '[:upper:]')
                if [[ $win_arch_up != ARM64 && $win_arch_up != AARCH64 ]] && command -v powershell.exe >/dev/null 2>&1; then
                    win_arch=$(powershell.exe -NoProfile -Command '[System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture' 2>/dev/null | tr -d '\r\n' || printf '%s' "$win_arch")
                    win_arch_up=$(printf '%s' "$win_arch" | tr '[:lower:]' '[:upper:]')
                fi
                case "$win_arch_up" in
                    AMD64|X64|X86_64) native_host=x86_64-pc-windows-msvc ;;
                    ARM64|AARCH64) native_host=aarch64-pc-windows-msvc ;;
                    *) printf 'Unsupported Windows arch: %s\n' "$win_arch" >&2; return 1 ;;
                esac
                ;;
            *) printf 'Unsupported host OS: %s\n' "$sys" >&2; return 1 ;;
        esac
    fi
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
