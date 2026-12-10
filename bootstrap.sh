#!/usr/bin/env bash
#
# bootstrap.sh — provision the devbox toolchain INSIDE the WSL distro.
#
# Run this after windows/Import-Devbox.ps1 has created and registered the
# distro. Idempotent: every step checks for its own result first, so re-running
# is safe and is the supported way to upgrade a pinned version.
#
#   ./bootstrap.sh                     # full provision
#   ./bootstrap.sh --generate-secrets  # create .env with real random secrets
#   ./bootstrap.sh --skip-docker       # toolchain only
#
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

SKIP_DOCKER=0
GENERATE_SECRETS=0
for arg in "$@"; do
  case "$arg" in
    --skip-docker)      SKIP_DOCKER=1 ;;
    --generate-secrets) GENERATE_SECRETS=1 ;;
    -h|--help)          sed -n '2,14p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *)                  die "unknown argument: $arg" ;;
  esac
done

require_wsl
require_not_root
load_env_file "${SCRIPT_DIR}/versions.env"
load_env_file "${SCRIPT_DIR}/.env" optional

# ---------------------------------------------------------------------------
# Idempotent: creates .env from .env.example if it is missing, then fills only
# the secrets that are still empty or CHANGEME. A secret that already has a
# value is NEVER rotated — rotating the MySQL password after the database was
# initialised, or the n8n key after credentials were stored, breaks both.
generate_secrets() {
  step "Generating secrets in .env"
  local target="${SCRIPT_DIR}/.env"
  have openssl || die "openssl is required to generate secrets: sudo apt-get install -y openssl"
  if [[ ! -f "$target" ]]; then
    ( umask 077 && cp "${SCRIPT_DIR}/.env.example" "$target" )
    ok "created .env from .env.example"
  fi
  chmod 600 "$target"

  local key current value filled=0
  for key in WP_DB_PASSWORD WP_DB_ROOT_PASSWORD N8N_ENCRYPTION_KEY; do
    current="$(grep -E "^${key}=" "$target" | tail -1 | cut -d= -f2- || true)"
    if [[ -n "$current" && "$current" != "CHANGEME" ]]; then
      ok "$key already set — left unchanged"
      continue
    fi
    if [[ "$key" == "N8N_ENCRYPTION_KEY" ]]; then value="$(openssl rand -hex 24)"; else value="$(gen_secret)"; fi
    if grep -qE "^${key}=" "$target"; then
      # values are [A-Za-z0-9] only, so they are safe inside the sed expression
      sed -i "s|^${key}=.*|${key}=${value}|" "$target"
    else
      printf '%s=%s\n' "$key" "$value" >> "$target"
    fi
    ok "$key generated"
    filled=$((filled + 1))
  done
  if [[ "$filled" -gt 0 ]]; then
    warn "Back up N8N_ENCRYPTION_KEY somewhere safe: without it, stored n8n credentials are unrecoverable."
  fi
  ok ".env ready (mode 600, gitignored)"
}

configure_wsl_conf() {
  step "WSL distro settings (/etc/wsl.conf)"
  local want_user="${DEVBOX_USER:-$USER}"
  if [[ -f /etc/wsl.conf ]] && grep -q '^systemd=true' /etc/wsl.conf \
     && grep -q "^default=${want_user}\$" /etc/wsl.conf; then
    ok "/etc/wsl.conf already correct"; return 0
  fi
  require_sudo
  sudo tee /etc/wsl.conf >/dev/null <<WSLCONF
[boot]
systemd=true

[user]
default=${want_user}

[interop]
enabled=true
appendWindowsPath=false

[network]
generateResolvConf=true
WSLCONF
  ok "/etc/wsl.conf written"
  warn "systemd and default-user changes need a restart of the distro:"
  dim "    (from Windows PowerShell)  wsl --terminate ${DISTRO_NAME}"
  dim "    then re-enter the distro and run ./bootstrap.sh again"
}

apt_prereqs() {
  step "Base packages"
  local pkgs=(ca-certificates curl wget gnupg lsb-release git unzip zip jq
              build-essential pkg-config openssl libnss3-tools shellcheck)
  local missing=()
  local p
  for p in "${pkgs[@]}"; do
    dpkg -s "$p" >/dev/null 2>&1 || missing+=("$p")
  done
  if [[ ${#missing[@]} -eq 0 ]]; then ok "base packages present"; return 0; fi
  require_sudo
  sudo apt-get update -qq
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${missing[@]}"
  ok "installed: ${missing[*]}"
}

install_docker() {
  step "Docker Engine (docker-ce, not Docker Desktop)"
  if have docker && docker --version >/dev/null 2>&1; then
    ok "docker present: $(docker --version)"
  else
    require_sudo
    sudo install -m 0755 -d /etc/apt/keyrings
    if [[ ! -f /etc/apt/keyrings/docker.asc ]]; then
      curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
        | sudo tee /etc/apt/keyrings/docker.asc >/dev/null
      sudo chmod a+r /etc/apt/keyrings/docker.asc
    fi
    local codename
    codename="$(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")"
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${codename} stable" \
      | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
    sudo apt-get update -qq
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
      docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    ok "docker-ce installed"
  fi

  if ! id -nG "$USER" | tr ' ' '\n' | grep -qx docker; then
    require_sudo
    sudo usermod -aG docker "$USER"
    warn "added $USER to the docker group — log out of the distro and back in (or 'wsl --terminate ${DISTRO_NAME}') before docker works without sudo."
  else
    ok "$USER is in the docker group"
  fi

  if pidof systemd >/dev/null 2>&1; then
    require_sudo
    sudo systemctl enable --now docker >/dev/null 2>&1 || warn "could not enable docker via systemd"
    ok "docker service enabled under systemd"
  else
    warn "systemd is not running in this distro. Set systemd=true in /etc/wsl.conf and terminate the distro, or start docker manually: sudo service docker start"
  fi
}

install_node() {
  step "Node ${NODE_MAJOR} via nvm ${NVM_VERSION}"
  export NVM_DIR="${HOME}/.nvm"
  if [[ ! -s "${NVM_DIR}/nvm.sh" ]]; then
    curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh" | bash
    ok "nvm installed"
  else
    ok "nvm present"
  fi
  # nvm.sh is not safe under `set -u`; relax it only for the nvm calls.
  set +u
  # shellcheck source=/dev/null
  source "${NVM_DIR}/nvm.sh"
  if nvm ls "${NODE_MAJOR}" >/dev/null 2>&1; then
    ok "node ${NODE_MAJOR} present: $(nvm exec --silent "${NODE_MAJOR}" node --version 2>/dev/null || true)"
  else
    nvm install "${NODE_MAJOR}"
    ok "node ${NODE_MAJOR} installed"
  fi
  nvm alias default "${NODE_MAJOR}" >/dev/null
  set -u
}

install_ddev() {
  step "DDEV ${DDEV_VERSION:-(latest from apt)}"
  if have ddev && [[ -n "${DDEV_VERSION:-}" ]] \
     && ddev version 2>/dev/null | grep -q "${DDEV_VERSION}"; then
    ok "ddev ${DDEV_VERSION} present"; return 0
  fi
  require_sudo
  sudo install -m 0755 -d /etc/apt/keyrings
  if [[ ! -f /etc/apt/keyrings/ddev.gpg ]]; then
    curl -fsSL https://pkg.ddev.com/apt/gpg.key \
      | sudo gpg --dearmor -o /etc/apt/keyrings/ddev.gpg
    sudo chmod a+r /etc/apt/keyrings/ddev.gpg
  fi
  echo 'deb [signed-by=/etc/apt/keyrings/ddev.gpg] https://pkg.ddev.com/apt/ * *' \
    | sudo tee /etc/apt/sources.list.d/ddev.list >/dev/null
  sudo apt-get update -qq
  if [[ -n "${DDEV_VERSION:-}" ]]; then
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "ddev=${DDEV_VERSION}" \
      || die "ddev ${DDEV_VERSION} is not in the apt repo. Run 'apt-cache madison ddev' and update DDEV_VERSION in versions.env."
  else
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y ddev
  fi
  ok "ddev installed: $(ddev version | head -1)"
}

install_mkcert() {
  step "mkcert ${MKCERT_VERSION}"
  if have mkcert; then
    ok "mkcert present: $(mkcert -version 2>/dev/null || echo unknown)"
  else
    local arch url tmp
    case "$(dpkg --print-architecture)" in
      amd64) arch=amd64 ;;
      arm64) arch=arm64 ;;
      *)     die "unsupported architecture for mkcert: $(dpkg --print-architecture)" ;;
    esac
    url="https://github.com/FiloSottile/mkcert/releases/download/${MKCERT_VERSION}/mkcert-${MKCERT_VERSION}-linux-${arch}"
    tmp="$(mktemp)"
    curl -fsSL -o "$tmp" "$url" || die "mkcert download failed: $url (check MKCERT_VERSION in versions.env)"
    require_sudo
    sudo install -m 0755 "$tmp" /usr/local/bin/mkcert
    rm -f "$tmp"
    ok "mkcert installed"
  fi
  if [[ -z "$(mkcert -CAROOT 2>/dev/null)" ]] || [[ ! -f "$(mkcert -CAROOT)/rootCA.pem" ]]; then
    mkcert -install
    ok "local CA created and installed in the Linux trust store"
  else
    ok "local CA already present at $(mkcert -CAROOT)"
  fi
  warn "Browser trust is a Windows-side step. See README 'mkcert and the Windows trust store'."
}

record_state() {
  mkdir -p "${HOME}/.devbox"
  cat > "${HOME}/.devbox/install.json" <<JSON
{
  "distro_name": "${DISTRO_NAME:-unknown}",
  "target_drive": "${TARGET_DRIVE:-unknown}",
  "ubuntu_release": "${UBUNTU_RELEASE:-unknown}",
  "node_major": "${NODE_MAJOR:-unknown}",
  "ddev_version": "${DDEV_VERSION:-latest}",
  "mkcert_version": "${MKCERT_VERSION:-unknown}",
  "bootstrapped_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
JSON
  ok "state recorded at ~/.devbox/install.json"
}

# ---------------------------------------------------------------------------
main() {
  log "wsl2-devbox bootstrap starting"
  if [[ "$GENERATE_SECRETS" -eq 1 ]]; then generate_secrets; fi
  configure_wsl_conf
  apt_prereqs
  if [[ "$SKIP_DOCKER" -eq 0 ]]; then install_docker; fi
  install_node
  install_ddev
  install_mkcert
  record_state
  step "Done"
  dim "Next:  ./verify.sh"
}

main "$@"
