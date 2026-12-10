# Publishing runbook

For whoever executes the publish — human or agent. Follow it in order. Do not
skip step 2.

## 0. Confirm the placeholders

Nothing below should run until every line marked `CONFIRM` in `versions.env`
has been checked on a real machine:

- `DDEV_VERSION` — `apt-cache madison ddev` with the DDEV apt repo added
- `WORDPRESS_IMAGE` — the PHP variant you actually develop against

When bumping any pin, re-check it against its upstream source:

- `ROOTFS_URL` + `ROOTFS_SHA256` — <https://releases.ubuntu.com/noble/> and its `SHA256SUMS`
- `NVM_VERSION`, `MKCERT_VERSION`, `GITHUB_MCP_IMAGE` — the projects' GitHub releases
- `NODE_MAJOR` — an LTS line in <https://nodejs.org/dist/index.json>
- `MYSQL_IMAGE` (must stay `mysql:8.x`), `WORDPRESS_IMAGE`, `N8N_IMAGE` — real, existing Docker Hub tags

## 1. Land changes through a pull request

The repository already exists and `main` is the published branch. Work on a
branch, never on `main` directly:

```bash
git switch -c <topic-branch>
git add -A
git status            # read this; confirm no .env, no downloads/, no *.wsl
git commit -m "<what changed>"
git push -u origin <topic-branch>
```

Open a pull request, wait for every CI job to pass, read the diff once more,
then merge.

## 2. Verify before announcing it anywhere

Run all of these. Every one must pass.

```bash
# No secret anywhere in history
gitleaks detect --source . --log-opts="--all" --verbose
trufflehog git "file://$(pwd)" --no-update

# No token-shaped string in any commit
git grep -nIE '(ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{22,}|sk-[A-Za-z0-9]{32,}|-----BEGIN [A-Z ]*PRIVATE KEY-----)' $(git rev-list --all) -- . \
  && echo "FOUND — STOP" || echo "clean"

# No .env, no image/tarball, no downloads directory tracked
git ls-files | grep -E '(^|/)\.env$|\.tar\.gz$|\.wsl$|^downloads/' && echo "FOUND — STOP" || echo "clean"

# Shell is clean
shellcheck -S warning -x bootstrap.sh verify.sh destroy.sh bin/*.sh lib/*.sh

# Scripts are executable in the index, not just on disk
git ls-files -s bootstrap.sh verify.sh destroy.sh bin/github-mcp.sh   # want mode 100755
# if any shows 100644:
#   git update-index --chmod=+x <file> && git commit -m "chore: mark scripts executable"

# Compose files resolve, and every published port is on 127.0.0.1
cp .env.example .env && set -a && . ./versions.env && . ./.env && set +a
for d in docker/*/; do
  docker compose --project-directory "$d" -f "${d}compose.yaml" config -q && echo "ok $d"
  docker compose --project-directory "$d" -f "${d}compose.yaml" config --format json \
    | jq -e '[.services[] | (.ports // [])[] | select(.host_ip != "127.0.0.1")] | length == 0' >/dev/null \
    && echo "loopback-only $d" || echo "NON-LOOPBACK PORT in $d — STOP"
done
rm -f .env

# No absolute local paths left in the tree
grep -rnE '([A-Za-z]:\\\\|/mnt/[c-z]/Users/)' --exclude-dir=.git . && echo "FOUND — fix" || echo "clean"

# No personal data, private repo names, client, employer or project names
grep -rniE '<add your own list here>' --exclude-dir=.git . || true
```

Then confirm CI is green on GitHub before linking the repo anywhere.
Claims made anywhere about this repo must be backed by an item in
[`social-proof.md`](social-proof.md).

## 3. Repository settings

**Description** (About panel):

> Reproducible WSL2 + Docker + DDEV development environment installed off the system drive — scripted, idempotent, verifiable. Windows.

**Topics:**

```
wsl2  windows  docker  ddev  development-environment  provisioning  bash  powershell  devops  wordpress
```

**Settings to turn on:**

- Settings → Code security → **Secret scanning** and **Push protection**
- Settings → Code security → **Private vulnerability reporting** (SECURITY.md
  points at it)
- Settings → General → disable Wikis and Projects; keep Issues on
- Add a release once `verify.sh` passes on a clean build: tag `v0.1.0`, title
  "First public build", notes = the Quickstart plus the known limitations

## 4. A terminal recording for the README (10 minutes, worth it)

```bash
sudo apt-get install -y asciinema
asciinema rec verify.cast --command './verify.sh' --idle-time-limit 1
# convert to a GIF with agg, then commit assets/verify.gif
```

Put it directly under the "One command to prove it" row. A reviewer who sees
the table actually render believes the rest of the README.
