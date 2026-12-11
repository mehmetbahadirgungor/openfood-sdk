#!/usr/bin/env bash

_m12_dotnet_dir=${BASH_SOURCE[0]%/*}
[[ $_m12_dotnet_dir != "${BASH_SOURCE[0]}" ]] || _m12_dotnet_dir=.
source "$_m12_dotnet_dir/m12-zip.sh"
unset _m12_dotnet_dir

m12_dotnet_sdk=10.0.405

m12_verify_dotnet() {
    local selected
    selected=$("$1" --version) || return
    selected=${selected%$'\r'}
    if [[ $selected != "$m12_dotnet_sdk" ]]; then
        printf 'Expected .NET SDK %s, selected %s in %s.\n' "$m12_dotnet_sdk" "$selected" "$PWD" >&2
        return 1
    fi
    printf 'Selected .NET SDK %s\n' "$selected"
}

m12_install_dotnet() {
    local destination=$1 rid=$2 hash suffix=tar.gz executable=dotnet archive
    case "$rid" in
        linux-x64) hash=04194d97c08e371b9a91fa0617ad23dc6b228d3f7c776201c01af1433d569f95f3f30c88c6617c3bbc70f54eb8b4c4333a8b02bdb3ec80fb684dce54e2a37da5 ;;
        linux-arm64) hash=edd11c67120c01ca567547f5eaf018fbff6dad7f3bf09b2528b81f4e52c99aec931be3a486552578b988937ef3fabf7a097e9d9fdc91473c79503ae3cee8d7bb ;;
        osx-x64) hash=7bfabbb3225bf94932bbc22e2bd736b4198c4411845de25e0f20c890acc018d3748932e243110a378d328e4fef46869e484d74078b180fbf596f5ded22db77e5 ;;
        osx-arm64) hash=4930fde3d05c805ea811953d18fdad639dc5b06d865a24a5cbfa19552ec136b5cd30795d73c9cac5df4ec7e3f8c9236df154d2edb3ee3adbee0156f674cf4543 ;;
        win-x64) hash=0f6f74b00a3a610520f722ae54ef00fdd5039df797eae23f42ed705a0d7d156759ca4aedbf888f5039d60d75e9a547e330e03e3f73a567a06c519fb09237c282 ;;
        win-arm64) hash=a96be4113967276934d3824b673339ed64eb1ec5420b101540453b7d47a235597885541de1cd0aba92d6b7ddb287d98681dbc9fa017cf431a66ec7dd20e6b8be ;;
        *) printf 'Unsupported .NET platform: %s\n' "$rid" >&2; return 2 ;;
    esac
    if [[ $rid == win-* ]]; then
        m12_require_commands cygpath sha512sum curl || return
        m12_zip_python >/dev/null || return
        destination=$(cygpath -u -- "$destination") || return
        suffix=zip
        executable=dotnet.exe
    elif [[ $rid == osx-* ]]; then
        m12_require_commands tar shasum curl || return
    else
        m12_require_commands tar sha512sum curl || return
    fi
    # Use an empty install root so the muxer cannot select a newer runner SDK.
    mkdir -- "$destination" || return
    archive="$destination/dotnet-sdk-$m12_dotnet_sdk-$rid.$suffix"
    curl --proto '=https' --tlsv1.2 --fail --silent --show-error --location \
        "https://builds.dotnet.microsoft.com/dotnet/Sdk/$m12_dotnet_sdk/${archive##*/}" -o "$archive" || return
    if [[ $rid == osx-* ]]; then
        printf '%s  %s\n' "$hash" "$archive" | shasum -a 512 -c || return
    else
        printf '%s  %s\n' "$hash" "$archive" | sha512sum -c || return
    fi
    if [[ $suffix == zip ]]; then
        m12_zip extract "$archive" "$destination" || return
    else
        tar -xzf "$archive" -C "$destination" || return
    fi
    rm -- "$archive" || return
    export DOTNET_ROOT="$destination" DOTNET="$destination/$executable" OPENFOOD_M12_DOTNET=1
    m12_verify_dotnet "$DOTNET"
}
