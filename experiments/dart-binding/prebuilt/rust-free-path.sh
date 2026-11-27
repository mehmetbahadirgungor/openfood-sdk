#!/usr/bin/env bash

# Remove every PATH entry that exposes Cargo/Rust executables. If a required
# developer tool shares such an entry, retain access through a private wrapper
# that execs its original absolute path.
poc_is_rust_executable() {
  case "$1" in
    cargo|cargo-*|rustc|rustc-*|rustup|rustup-init|rust-*|rustfmt|rustdoc|clippy-driver|rls)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

poc_apply_rust_free_path() {
  if [[ $# -ne 1 ]]; then
    echo 'Usage: poc_apply_rust_free_path /path/to/private-wrapper-directory' >&2
    return 2
  fi

  local shim_root="$1"
  local original_path="${PATH:-}"
  local remaining_path="${original_path}:"
  local entry candidate tool real_path has_rust shim_dir wrapper_count command_name
  local sanitized_path=''
  local cached_path
  local index=0

  mkdir -p "$shim_root"

  # Appending a delimiter lets read preserve leading, repeated and trailing
  # empty PATH components. An empty component means the current directory.
  while IFS= read -r -d ':' entry; do
    [[ -n "$entry" ]] || entry="$PWD"
    case "$entry" in
      /*) ;;
      *) entry="$PWD/$entry" ;;
    esac

    has_rust=false
    for candidate in "$entry"/*; do
      [[ -e "$candidate" || -L "$candidate" ]] || continue
      [[ -x "$candidate" && ! -d "$candidate" ]] || continue
      command_name="${candidate##*/}"
      if poc_is_rust_executable "$command_name"; then
        real_path="$(python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$candidate")"
        printf 'Excluding Rust executable from consumer PATH: %s -> %s\n' \
          "$candidate" "$real_path"
        has_rust=true
      fi
    done

    if [[ "$has_rust" == true ]]; then
      shim_dir="$shim_root/$index"
      wrapper_count=0
      for candidate in "$entry"/*; do
        [[ -e "$candidate" || -L "$candidate" ]] || continue
        [[ -x "$candidate" && ! -d "$candidate" ]] || continue
        command_name="${candidate##*/}"
        if poc_is_rust_executable "$command_name"; then
          continue
        fi

        mkdir -p "$shim_dir/.targets"
        printf '%s\n' "$candidate" >"$shim_dir/.targets/$command_name"
        wrapper_count=$((wrapper_count + 1))
      done
      if [[ "$wrapper_count" -gt 0 ]]; then
        cat >"$shim_dir/.poc-exec" <<'SH'
#!/bin/bash
shim_dir="${0%/*}"
command_name="${0##*/}"
IFS= read -r target <"$shim_dir/.targets/$command_name"
exec "$target" "$@"
SH
        chmod 700 "$shim_dir/.poc-exec"
        for candidate in "$shim_dir/.targets"/*; do
          command_name="${candidate##*/}"
          ln -s .poc-exec "$shim_dir/$command_name"
        done
        if [[ -n "$sanitized_path" ]]; then
          sanitized_path="$sanitized_path:$shim_dir"
        else
          sanitized_path="$shim_dir"
        fi
      fi
    else
      if [[ -n "$sanitized_path" ]]; then
        sanitized_path="$sanitized_path:$entry"
      else
        sanitized_path="$entry"
      fi
    fi
    index=$((index + 1))
  done < <(printf '%s' "$remaining_path")

  if [[ -z "$sanitized_path" ]]; then
    echo 'Could not construct a non-empty Rust-free consumer PATH.' >&2
    return 1
  fi

  for tool in cargo rustc rustup; do
    cached_path="$(hash -t "$tool" 2>/dev/null || true)"
    if [[ -n "$cached_path" ]]; then
      printf 'Clearing cached Rust command: %s -> %s\n' "$tool" "$cached_path"
    fi
  done

  export PATH="$sanitized_path"
  unalias cargo rustc rustup 2>/dev/null || true
  unset -f cargo rustc rustup 2>/dev/null || true
  hash -r

  remaining_path="${PATH}:"
  while IFS= read -r -d ':' entry; do
    [[ -n "$entry" ]] || entry="$PWD"
    for candidate in "$entry"/*; do
      [[ -e "$candidate" || -L "$candidate" ]] || continue
      [[ -x "$candidate" && ! -d "$candidate" ]] || continue
      command_name="${candidate##*/}"
      if poc_is_rust_executable "$command_name"; then
        echo "Rust executable remains in sanitized PATH entry: $candidate" >&2
        return 1
      fi
    done
  done < <(printf '%s' "$remaining_path")

  for tool in cargo rustc rustup; do
    if command -v "$tool" >/dev/null 2>&1 || type -P "$tool" >/dev/null 2>&1; then
      echo "Rust tooling remains on the consumer PATH: $tool" >&2
      return 1
    fi
    if hash -t "$tool" >/dev/null 2>&1; then
      echo "A cached Rust command remains after PATH sanitization: $tool" >&2
      return 1
    fi
  done

  for tool in flutter xcodebuild xcrun pod python3 grep cat rm sleep; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      echo "Required consumer command is unavailable after PATH sanitization: $tool" >&2
      return 1
    fi
  done

  printf 'Verified Rust-free consumer PATH; retained Flutter, Xcode and CocoaPods commands.\n'
}
