#!/usr/bin/env bash
#
# verify.sh — assert that the devbox is actually built, and print a pass/fail
# table. Exits non-zero if any REQUIRED check fails, so CI or another agent can
# gate on it. Read-only: it changes nothing.
#
#   ./verify.sh            # table
#   ./verify.sh --quiet    # exit code only
#
# Note on style: each check body is a single-quoted script handed to `bash -c`.
# Variables inside it are resolved by that child shell from the exported
# environment below — not by this shell. That is deliberate, so SC2016 is
# disabled for the file.
# shellcheck disable=SC2016
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

QUIET=0
[[ "${1:-}" == "--quiet" ]] && QUIET=1

load_env_file "${SCRIPT_DIR}/versions.env"
load_env_file "${SCRIPT_DIR}/.env" optional

# Everything the check bodies need, resolved to a default here and exported once.
export SCRIPT_DIR
export DISTRO_NAME="${DISTRO_NAME:-devbox}"
# No default drive: TARGET_DRIVE must come from .env (see .env.example).
export TARGET_DRIVE="${TARGET_DRIVE:-}"
export NODE_MAJOR="${NODE_MAJOR:-}"
export DDEV_VERSION="${DDEV_VERSION:-}"
export MYSQL_IMAGE="${MYSQL_IMAGE:-}"
export WP_HTTP_PORT="${WP_HTTP_PORT:-8080}"
export N8N_PORT="${N8N_PORT:-5678}"

FAILED=0
WARNED=0
ROWS=()

record() {
  local status="$1" name="$2" detail="${3:-}"
  ROWS+=("${status}|${name}|${detail}")
  case "$status" in
    FAIL) FAILED=$((FAILED + 1)) ;;
    WARN) WARNED=$((WARNED + 1)) ;;
    *) : ;;
  esac
}

# check <name> <required|optional> <command...>
check() {
  local name="$1" mode="$2"; shift 2
  local out rc=0
  out="$("$@" 2>&1)" || rc=$?
  out="$(printf '%s' "$out" | head -1 | cut -c1-56)"
  if [[ $rc -eq 0 ]]; then
    record PASS "$name" "$out"
  elif [[ "$mode" == "optional" ]]; then
    record WARN "$name" "${out:-not available}"
  else
    record FAIL "$name" "${out:-check failed}"
  fi
}

# ---- environment -----------------------------------------------------------
check "running inside WSL" required bash -c '
  grep -qiE "microsoft|wsl" /proc/version || exit 1
  grep -oiE "microsoft.*" /proc/version | head -1'

check "systemd=true in /etc/wsl.conf" required bash -c '
  grep -q "^systemd=true" /etc/wsl.conf 2>/dev/null && echo "systemd=true"'

check "systemd running as PID 1" optional bash -c '
  pidof systemd >/dev/null && echo "systemd active"'

check "install state recorded" optional bash -c '
  f="$HOME/.devbox/install.json"
  [[ -f "$f" ]] || exit 1
  jq -r ".bootstrapped_at" "$f" 2>/dev/null'

check "target drive /mnt/<drive> mounted" required bash -c '
  [[ "$TARGET_DRIVE" =~ ^[A-Za-z]$ ]] || { echo "TARGET_DRIVE not set (or not a single letter) in .env"; exit 1; }
  d="$(printf "%s" "$TARGET_DRIVE" | tr "[:upper:]" "[:lower:]")"
  mountpoint -q "/mnt/$d" || exit 1
  printf "/mnt/%s  avail %s\n" "$d" "$(df -h --output=avail "/mnt/$d" | tail -1 | tr -d " ")"'

# ---- toolchain -------------------------------------------------------------
check "docker CLI installed" required docker --version
check "docker daemon responds" required docker info --format '{{.ServerVersion}}'
check "user in docker group" required bash -c '
  set -o pipefail
  u="$(id -un)"
  id -nG "$u" | tr " " "\n" | grep -qx docker || exit 1
  echo "$u is in the docker group"'
check "docker compose plugin" required docker compose version --short

check "node matches NODE_MAJOR" required bash -c '
  export NVM_DIR="$HOME/.nvm"
  if [[ -s "$NVM_DIR/nvm.sh" ]]; then . "$NVM_DIR/nvm.sh"; fi
  [[ -n "$NODE_MAJOR" ]] || { echo "NODE_MAJOR not set in versions.env"; exit 1; }
  v="$(node --version 2>/dev/null || true)"
  [[ "$v" == "v${NODE_MAJOR}."* ]] || { echo "found ${v:-no node}, want v${NODE_MAJOR}.x"; exit 1; }
  echo "$v"'

check "ddev installed" required bash -c '
  command -v ddev >/dev/null 2>&1 || exit 1
  ddev version 2>/dev/null | head -1'
check "ddev matches pinned version" optional bash -c '
  if [[ -z "$DDEV_VERSION" ]]; then echo "no pin set in versions.env"; exit 0; fi
  command -v ddev >/dev/null 2>&1 || exit 1
  ddev version 2>/dev/null | grep -q "$DDEV_VERSION" || exit 1
  echo "ddev $DDEV_VERSION"'

check "mkcert installed" required mkcert -version
check "mkcert local CA present" required bash -c '
  root="$(mkcert -CAROOT 2>/dev/null)"
  [[ -n "$root" && -f "$root/rootCA.pem" ]] || exit 1
  echo "$root/rootCA.pem"'

# ---- repo hygiene (the checks that keep this repo publishable) -------------
check "no .env tracked by git" required bash -c '
  cd "$SCRIPT_DIR"
  git rev-parse --git-dir >/dev/null 2>&1 || { echo "not a git repo"; exit 0; }
  if git ls-files --error-unmatch .env >/dev/null 2>&1; then
    echo ".env IS TRACKED — remove it from the index"; exit 1
  fi
  echo ".env is untracked"'

check "no token-shaped strings tracked" required bash -c '
  cd "$SCRIPT_DIR"
  git rev-parse --git-dir >/dev/null 2>&1 || { echo "not a git repo"; exit 0; }
  if git grep -nIE "(ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{22,}|sk-[A-Za-z0-9]{32,}|AIza[0-9A-Za-z_-]{35}|-----BEGIN [A-Z ]*PRIVATE KEY-----)" -- . >/dev/null 2>&1; then
    echo "TOKEN-SHAPED STRING FOUND in a tracked file"; exit 1
  fi
  echo "clean"'

check "no CHANGEME left in .env" optional bash -c '
  f="$SCRIPT_DIR/.env"
  [[ -f "$f" ]] || { echo "no .env yet"; exit 0; }
  grep -qE "^[A-Z0-9_]+=CHANGEME$" "$f" && { echo "CHANGEME still present — run ./bootstrap.sh --generate-secrets"; exit 1; }
  echo "all placeholders replaced"'

check "mysql image is MySQL 8.x" required bash -c '
  [[ "$MYSQL_IMAGE" == mysql:8* ]] || exit 1
  echo "$MYSQL_IMAGE"'

check "published ports on 127.0.0.1 only" required bash -c '
  set -o pipefail
  cd "$SCRIPT_DIR"
  # Preferred: let compose resolve the files and inspect every published port.
  if command -v docker >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 \
     && docker compose version >/dev/null 2>&1 && [[ -f .env ]]; then
    for f in docker/*/compose.yaml; do
      bad="$(docker compose --env-file .env -f "$f" config --format json 2>/dev/null \
        | jq -r "[.services[] | (.ports // [])[] | select(.host_ip != \"127.0.0.1\") | .published] | join(\",\")")" \
        || { echo "cannot resolve $f"; exit 1; }
      [[ -z "$bad" ]] || { echo "$f publishes $bad on a non-loopback address"; exit 1; }
    done
    echo "all published ports resolve to 127.0.0.1"; exit 0
  fi
  # Fallback (no docker yet): every list item that ends in :<port> must start
  # with 127.0.0.1: — catches "8080:80" and "${PORT}:80" alike.
  bad="$(grep -hE "^[[:space:]]*-[[:space:]]*\"?[^\"#[:space:]]+:[0-9]+(/(tcp|udp))?\"?[[:space:]]*(#.*)?$" docker/*/compose.yaml \
    | grep -vE "^[[:space:]]*-[[:space:]]*\"?127\.0\.0\.1:" || true)"
  if [[ -n "$bad" ]]; then
    echo "UNBOUND PORT MAPPING: $(echo "$bad" | head -1 | tr -s " ")"; exit 1
  fi
  echo "all mappings start with 127.0.0.1: (static check)"'

# ---- optional running stacks ----------------------------------------------
check "wordpress stack responds" optional bash -c '
  curl -fsS -o /dev/null -w "HTTP %{http_code}" --max-time 5 "http://127.0.0.1:${WP_HTTP_PORT}/"'
check "n8n stack responds" optional bash -c '
  curl -fsS -o /dev/null -w "HTTP %{http_code}" --max-time 5 "http://127.0.0.1:${N8N_PORT}/healthz"'

# ---- output ----------------------------------------------------------------
if [[ "$QUIET" -eq 0 ]]; then
  printf '\n%-6s  %-36s  %s\n' "RESULT" "CHECK" "DETAIL"
  printf '%s\n' "------  ------------------------------------  --------------------------------"
  for row in "${ROWS[@]}"; do
    IFS='|' read -r st nm dt <<< "$row"
    case "$st" in
      PASS) col="$C_GREEN" ;;
      WARN) col="$C_YELLOW" ;;
      *)    col="$C_RED" ;;
    esac
    printf '%s%-6s%s  %-36s  %s\n' "$col" "$st" "$C_RESET" "$nm" "$dt"
  done
  printf '\nrequired failures: %d   warnings: %d   total checks: %d\n' \
    "$FAILED" "$WARNED" "${#ROWS[@]}"
fi

if [[ "$FAILED" -gt 0 ]]; then
  if [[ "$QUIET" -eq 0 ]]; then printf '%sdevbox is NOT healthy%s\n' "$C_RED" "$C_RESET"; fi
  exit 1
fi
if [[ "$QUIET" -eq 0 ]]; then printf '%sdevbox is healthy%s\n' "$C_GREEN" "$C_RESET"; fi
exit 0
