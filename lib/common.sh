#!/usr/bin/env bash
# lib/common.sh — shared helpers. Source this file; do not execute it.
# shellcheck shell=bash

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  echo "lib/common.sh is meant to be sourced, not executed." >&2
  exit 1
fi

[[ -n "${DEVBOX_COMMON_LOADED:-}" ]] && return 0
DEVBOX_COMMON_LOADED=1

if [[ -t 1 ]]; then
  C_RESET=$'\033[0m'; C_RED=$'\033[31m'; C_GREEN=$'\033[32m'
  C_YELLOW=$'\033[33m'; C_BLUE=$'\033[34m'; C_DIM=$'\033[2m'
else
  C_RESET=''; C_RED=''; C_GREEN=''; C_YELLOW=''; C_BLUE=''; C_DIM=''
fi

log()  { printf '%s[ info ]%s %s\n'  "$C_BLUE"   "$C_RESET" "$*"; }
ok()   { printf '%s[  ok  ]%s %s\n'  "$C_GREEN"  "$C_RESET" "$*"; }
warn() { printf '%s[ warn ]%s %s\n'  "$C_YELLOW" "$C_RESET" "$*" >&2; }
die()  { printf '%s[ fail ]%s %s\n'  "$C_RED"    "$C_RESET" "$*" >&2; exit 1; }
step() { printf '\n%s==>%s %s\n'     "$C_BLUE"   "$C_RESET" "$*"; }
dim()  { printf '%s%s%s\n'           "$C_DIM"    "$*"       "$C_RESET"; }

have() { command -v "$1" >/dev/null 2>&1; }

# Absolute path of the repo root, however the script was invoked.
repo_root() {
  cd -- "$(dirname -- "${BASH_SOURCE[1]}")" >/dev/null 2>&1 || return 1
  local d; d="$(pwd -P)"
  [[ "$(basename "$d")" == "lib" || "$(basename "$d")" == "bin" ]] && d="$(dirname "$d")"
  printf '%s\n' "$d"
}

require_wsl() {
  [[ -r /proc/version ]] || die "cannot read /proc/version — this is not Linux."
  grep -qiE 'microsoft|wsl' /proc/version \
    || die "not running inside WSL. Run this from inside the devbox distro."
}

require_not_root() {
  [[ "${EUID:-$(id -u)}" -ne 0 ]] \
    || die "run as your normal user, not root. The script calls sudo where it needs to."
}

require_sudo() {
  have sudo || die "sudo is not installed in this distro."
  sudo -n true 2>/dev/null || { log "sudo password needed once:"; sudo -v; }
}

# Load versions.env / .env with every key exported.
load_env_file() {
  local f="${1:?env file required}" required="${2:-required}"
  if [[ ! -f "$f" ]]; then
    [[ "$required" == "optional" ]] && return 0
    die "file not found: $f"
  fi
  set -a
  # shellcheck source=/dev/null
  source "$f"
  set +a
}

# Typed confirmation for destructive steps: the user must type the exact
# expected word (normally the distro name). DEVBOX_ASSUME_YES=1 is the only
# non-interactive bypass, and it is meant for automation that already decided.
confirm_typed() {
  local prompt="${1:?}" expected="${2:?}" reply
  [[ -n "${DEVBOX_ASSUME_YES:-}" ]] && return 0
  if [[ ! -t 0 ]]; then
    die "refusing to continue without confirmation (stdin is not a terminal). Set DEVBOX_ASSUME_YES=1 to override."
  fi
  read -r -p "$prompt Type '${expected}' to confirm: " reply
  [[ "$reply" == "$expected" ]]
}

# Reject obviously-unset secrets so a CHANGEME never reaches a container.
assert_secret() {
  local name="${1:?}" value="${!1:-}"
  [[ -n "$value" ]]           || die "$name is empty. Fill it in .env (see .env.example)."
  [[ "$value" != "CHANGEME" ]] || die "$name is still CHANGEME. Run ./bootstrap.sh --generate-secrets."
}

gen_secret() { openssl rand -base64 36 | tr -d '\n/+=' | cut -c1-32; }
