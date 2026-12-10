#!/usr/bin/env bash
#
# bin/github-mcp.sh — run the GitHub MCP server against a token supplied by the
# ENVIRONMENT ONLY.
#
# This wrapper exists because an earlier version of this setup had a classic PAT
# hardcoded in a script. It never reads a token from a file, never accepts one as
# an argument (arguments are visible in `ps`), and refuses classic tokens
# outright. Supply the token for the session like this:
#
#   read -rs GITHUB_PERSONAL_ACCESS_TOKEN && export GITHUB_PERSONAL_ACCESS_TOKEN
#   ./bin/github-mcp.sh
#
# Use a fine-grained token, read-only, scoped to the repositories you need, with
# the shortest expiry you can tolerate.
#
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(dirname -- "$SCRIPT_DIR")"
# shellcheck source=lib/common.sh
source "${REPO_ROOT}/lib/common.sh"

load_env_file "${REPO_ROOT}/versions.env"

if [[ $# -gt 0 ]]; then
  die "this wrapper takes no arguments — a token passed as an argument would be visible in the process list."
fi

: "${GITHUB_PERSONAL_ACCESS_TOKEN:?export GITHUB_PERSONAL_ACCESS_TOKEN first (see the comment at the top of this script)}"

case "$GITHUB_PERSONAL_ACCESS_TOKEN" in
  ghp_*)
    die "that is a classic PAT. Classic tokens are broadly scoped and cannot be restricted per repository — create a fine-grained token (github_pat_...) instead." ;;
  gho_*|ghu_*|ghs_*|ghr_*)
    die "that looks like an OAuth/app/refresh token, not a personal access token." ;;
  github_pat_*)
    : ;;
  *)
    warn "token does not look like a fine-grained PAT (github_pat_...). Continuing, but check what you exported." ;;
esac

have docker || die "docker is not installed. Run ./bootstrap.sh first."

# -e NAME (no value) passes the variable through without it appearing in argv.
# The server needs outbound HTTPS to api.github.com, so the network is not
# restricted here. The token is passed as a bare -e NAME so its value never
# appears in argv or in `docker inspect`'s Cmd.
exec docker run --rm -i \
  -e GITHUB_PERSONAL_ACCESS_TOKEN \
  "${GITHUB_MCP_IMAGE:?set GITHUB_MCP_IMAGE in versions.env}"
