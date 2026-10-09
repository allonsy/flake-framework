#!/usr/bin/env bash

set -euo pipefail

BUILD_DIR=@buildDir@
SYSTEM_DIR=@profileDir@
VERSIONS_DIR="$SYSTEM_DIR/versions"
GC_ROOT_DIR=/nix/var/nix/gcroots/auto/system

export SSL_CERT_FILE=@sslCertFile@
export NIX_REMOTE=daemon

usage() {
  cat <<USAGE
Usage: nprofile <command> [args]

Commands:
  provision           Create $GC_ROOT_DIR (needs root), where
                      update registers a GC root for each previous profile
  update              Build the flake and point $SYSTEM_DIR/current at the result
  clean               Remove every link in $SYSTEM_DIR/versions/* except current
  rollback [name]     Replace current with the newest other link, or with the
                      link called <name> (e.g. 2026_09_09_12_12_12)
USAGE
}

# Only elevate when the given dir (or the nearest existing parent, since we
# create it if missing) can't be written by the current user.
require_writable() {
  local dir="$1"
  local target="$dir"
  while [ ! -e "$target" ]; do
    target=$(dirname "$target")
  done

  if [ ! -w "$target" ] && [ "$(id -u)" -ne 0 ]; then
    echo "$dir is not writable by $(id -un), please run with sudo" >&2
    exit 1
  fi
}

require_provisioned() {
  if [ ! -d "$GC_ROOT_DIR" ]; then
    echo "$GC_ROOT_DIR does not exist, please run: sudo nprofile provision" >&2
    exit 1
  fi
}

cmd_provision() {
  mkdir -p "$GC_ROOT_DIR"
  mkdir -p "$VERSIONS_DIR"
  echo "provisioned $GC_ROOT_DIR"
  echo "provisioned profile directory"
}

cmd_update() {
  require_provisioned

  mkdir -p "$VERSIONS_DIR"
  cd "$BUILD_DIR"

  nix build '.'
  local new_root
  new_root=$(readlink result)
  echo "new root is: $new_root"

  local timestamp
  timestamp=$(date '+%Y_%m_%d_%H_%M_%S')

  ln -sfn "$new_root" "$VERSIONS_DIR/$timestamp"
  ln -sfn "$VERSIONS_DIR/$timestamp" "$GC_ROOT_DIR/$timestamp"
  ln -sfn "$new_root" "$SYSTEM_DIR/current.tmp"
  mv -T "$SYSTEM_DIR/current.tmp" "$SYSTEM_DIR/current"
  ln -sfn "$SYSTEM_DIR/current" "$GC_ROOT_DIR/current"
}

cmd_clean() {
  local entry
  local current_root
  current_root=$(readlink "$SYSTEM_DIR/current")
  for entry in "$VERSIONS_DIR"/*; do
    if [ "$(readlink "$entry")" != "$current_root" ]; then
      rm -f "$entry"
      echo "removed $entry"
    fi
  done
}

# Newest link (by modification time of the link itself) that isn't current.
latest_link() {
  local name
  local current_root
  current_root=$(readlink "$SYSTEM_DIR/current")
  for name in $(ls -1t "$VERSIONS_DIR"); do
    if [ "$(readlink "$VERSIONS_DIR/$name")" != "$current_root" ]; then
      echo "$name"
      return 0
    fi
  done
  return 1
}

cmd_rollback() {
  local name
  if [ $# -ge 1 ]; then
    name="$1"
    case "$name" in
      current | */*)
        echo "invalid link name: $name" >&2
        exit 1
        ;;
    esac
    if [ ! -L "$VERSIONS_DIR/$name" ]; then
      echo "no such link: $VERSIONS_DIR/$name" >&2
      exit 1
    fi
  else
    name=$(latest_link) || {
      echo "nothing to roll back to in $VERSIONS_DIR" >&2
      exit 1
    }
  fi

  require_provisioned

  local new_root
  new_root=$(readlink "$VERSIONS_DIR/$name")
  ln -sfn "$new_root" "$SYSTEM_DIR/current.tmp"
  mv -T "$SYSTEM_DIR/current.tmp" "$SYSTEM_DIR/current"
  echo "rolled back to $name"
}

if [ $# -lt 1 ]; then
  usage >&2
  exit 1
fi

command="$1"
shift

case "$command" in
  provision)
    require_writable "$GC_ROOT_DIR"
    cmd_provision
    ;;
  update)
    require_writable "$SYSTEM_DIR"
    cmd_update
    ;;
  clean)
    require_writable "$SYSTEM_DIR"
    cmd_clean
    ;;
  rollback)
    require_writable "$SYSTEM_DIR"
    cmd_rollback "$@"
    ;;
  -h | --help | help)
    usage
    ;;
  *)
    echo "unknown command: $command" >&2
    usage >&2
    exit 1
    ;;
esac
