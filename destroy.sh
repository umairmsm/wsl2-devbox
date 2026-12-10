#!/usr/bin/env bash
#
# destroy.sh — tear down everything bootstrap.sh built, INSIDE the distro.
#
# SAFE BY DEFAULT: with no arguments it only prints what it would do.
# Nothing is removed until you pass --apply, and --apply still requires you to
# type the distro name (and, with --volumes, the word "delete-volumes").
# DEVBOX_ASSUME_YES=1 skips the typed confirmation for unattended use.
#
#   ./destroy.sh                      # dry run (default)
#   ./destroy.sh --apply              # remove stacks + mkcert CA, keep volumes
#   ./destroy.sh --apply --volumes    # also delete container volumes (DATA LOSS)
#   ./destroy.sh --apply --all        # everything, including docker-ce + nvm
#
# This script cannot unregister the distro itself — a process inside the
# distro cannot remove the distro. Use windows/Remove-Devbox.ps1 for that.
#
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

APPLY=0
REMOVE_VOLUMES=0
REMOVE_TOOLCHAIN=0
for arg in "$@"; do
  case "$arg" in
    --apply)   APPLY=1 ;;
    --volumes) REMOVE_VOLUMES=1 ;;
    --all)     REMOVE_VOLUMES=1; REMOVE_TOOLCHAIN=1 ;;
    --dry-run) APPLY=0 ;;
    -h|--help) sed -n '2,17p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *)         die "unknown argument: $arg" ;;
  esac
done

require_wsl
require_not_root
load_env_file "${SCRIPT_DIR}/versions.env"
load_env_file "${SCRIPT_DIR}/.env" optional

PLAN=()
plan() { PLAN+=("$1"); }

# run <description> <command...>
run() {
  local desc="$1"; shift
  if [[ "$APPLY" -eq 0 ]]; then
    printf '  %s[dry-run]%s %s\n' "$C_DIM" "$C_RESET" "$desc"
    return 0
  fi
  log "$desc"
  "$@" || warn "step failed (continuing): $desc"
}

# ---------------------------------------------------------------------------
step "Plan"
plan "stop and remove the wordpress and n8n compose stacks"
if [[ "$REMOVE_VOLUMES" -eq 1 ]]; then plan "DELETE their named volumes — WordPress content, database and n8n workflows are lost"; fi
plan "stop all ddev projects"
plan "uninstall the mkcert local CA from the Linux trust store"
if [[ "$REMOVE_TOOLCHAIN" -eq 1 ]]; then
  plan "apt-get purge ddev, docker-ce, docker-ce-cli, containerd.io and the compose/buildx plugins"
  plan "remove the docker and ddev apt sources and keyrings"
  plan "remove ~/.nvm (node toolchain)"
  plan "remove /usr/local/bin/mkcert"
  plan "remove ~/.devbox state"
fi
plan "leave /etc/wsl.conf, your home directory and this repo untouched"
plan "NOT unregister the distro (run windows/Remove-Devbox.ps1 from Windows for that)"

for i in "${!PLAN[@]}"; do printf '  %2d. %s\n' "$((i + 1))" "${PLAN[$i]}"; done

if [[ "$APPLY" -eq 0 ]]; then
  printf '\n%sDry run — nothing was changed.%s Re-run with --apply to execute.\n' "$C_YELLOW" "$C_RESET"
  exit 0
fi

printf '\n'
if [[ "$REMOVE_VOLUMES" -eq 1 ]]; then
  warn "--volumes will permanently delete the WordPress database, uploads and all n8n workflows."
  confirm_typed "PERMANENT DATA LOSS." "delete-volumes" || die "aborted: confirmation did not match"
fi
confirm_typed "Tear down the devbox toolchain inside '${DISTRO_NAME}'." "${DISTRO_NAME}" \
  || die "aborted: confirmation did not match"

# ---------------------------------------------------------------------------
step "Compose stacks"
compose_down() {
  local dir="$1"; shift
  [[ -d "$dir" ]] || return 0
  local args=(compose --project-directory "$dir" -f "${dir}/compose.yaml")
  # .env supplies the ${VAR:?} values compose needs just to parse the file.
  if [[ -f "${SCRIPT_DIR}/.env" ]]; then args+=(--env-file "${SCRIPT_DIR}/.env"); fi
  args+=(down --remove-orphans)
  if [[ "$REMOVE_VOLUMES" -eq 1 ]]; then args+=(--volumes); fi
  if have docker; then
    ( cd "$dir" && run "docker ${args[*]}" docker "${args[@]}" )
  fi
}
compose_down "${SCRIPT_DIR}/docker/wordpress"
compose_down "${SCRIPT_DIR}/docker/n8n"

step "DDEV projects"
if have ddev; then
  run "ddev poweroff" ddev poweroff
fi

step "mkcert local CA"
if have mkcert; then
  run "mkcert -uninstall" mkcert -uninstall
fi

if [[ "$REMOVE_TOOLCHAIN" -eq 1 ]]; then
  step "Toolchain"
  require_sudo
  run "purge ddev" sudo DEBIAN_FRONTEND=noninteractive apt-get purge -y ddev
  run "purge docker-ce" sudo DEBIAN_FRONTEND=noninteractive apt-get purge -y \
    docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  run "autoremove" sudo DEBIAN_FRONTEND=noninteractive apt-get autoremove -y
  run "remove apt sources" sudo rm -f /etc/apt/sources.list.d/docker.list /etc/apt/sources.list.d/ddev.list
  run "remove keyrings" sudo rm -f /etc/apt/keyrings/docker.asc /etc/apt/keyrings/ddev.gpg
  run "remove mkcert binary" sudo rm -f /usr/local/bin/mkcert
  run "remove ~/.nvm" rm -rf "${HOME}/.nvm"
  run "remove ~/.devbox" rm -rf "${HOME}/.devbox"
fi

step "Done"
dim "To remove the distro itself, from Windows PowerShell:"
dim "    .\\windows\\Remove-Devbox.ps1 -DistroName ${DISTRO_NAME:-devbox}"
