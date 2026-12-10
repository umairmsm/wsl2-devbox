# wsl2-devbox

Reproducible WSL2 + Docker + DDEV development environment installed **off the
system drive** — scripted, idempotent, verifiable. Windows host, Ubuntu guest.

[![ci](https://github.com/umairmsm/wsl2-devbox/actions/workflows/ci.yml/badge.svg)](https://github.com/umairmsm/wsl2-devbox/actions/workflows/ci.yml)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Built because my `C:` drive had no room left and a default `wsl --install` puts
the distro's virtual disk there, where Docker images and a few WordPress
databases grow it past 40 GB. Every path here derives from one `TARGET_DRIVE`
value. Nothing is hardcoded to `D:`.

> **Scope.** Windows 10 22H2 / Windows 11 with WSL2, importing an Ubuntu
> 24.04 image. Nothing else is supported, and the Windows scripts are
> PowerShell 5.1+. There is no macOS or Linux-host story here, by design.

---

## What you get

| | |
|---|---|
| **One command to build** | `./bootstrap.sh` — installs and configures everything, re-runnable |
| **One command to prove it** | `./verify.sh` — 21 checks, pass/fail table, non-zero exit on failure |
| **One command to remove it** | `./destroy.sh` — dry run by default, confirms before anything destructive |
| **Docker Engine, not Docker Desktop** | `docker-ce` + Compose plugin from Docker's apt repo, inside the distro, on the target drive |
| **Pinned versions** | every version in one `versions.env` |
| **No secrets, ever** | generated into a gitignored `.env`; `gitleaks` runs over the full history in CI |

> **Status — what is tested where.** CI runs on every push and pull request:
> `bash -n` + shellcheck, PSScriptAnalyzer, `docker compose config` with a
> check that every published port resolves to `127.0.0.1`, and gitleaks over
> the full history. The compose stacks have also been brought up on a plain
> Linux Docker host (healthy, loopback-only). The end-to-end Windows path —
> `Import-Devbox.ps1` → `bootstrap.sh` → `verify.sh` inside WSL — is a manual
> run on a real Windows machine; CI cannot run WSL.

---

## Architecture

```mermaid
flowchart LR
    subgraph WIN["Windows host"]
        PS["Import-Devbox.ps1"]
        BROWSER["Browser"]
    end
    subgraph DRIVE["TARGET_DRIVE, e.g. D:"]
        VHDX["ext4.vhdx"]
    end
    subgraph WSL["WSL2 distro 'devbox' (systemd)"]
        TOOLS["docker-ce · Compose plugin<br/>Node via nvm · DDEV · mkcert"]
        WP["wordpress<br/>127.0.0.1:8080"]
        DB["mysql:8.4<br/>no published port"]
        N8N["n8n<br/>127.0.0.1:5678"]
    end
    PS -->|wsl --import| VHDX
    VHDX --- WSL
    TOOLS --> WP
    TOOLS --> N8N
    WP --> DB
    BROWSER -->|loopback only| WP
    BROWSER -->|loopback only| N8N
```

Fuller version, including the trust boundary and why `docker-ce` over Docker
Desktop: [`docs/architecture.md`](docs/architecture.md).

---

## Prerequisites

- Windows 10 22H2 or Windows 11, virtualisation enabled in firmware
- WSL2 installed: `wsl --install --no-distribution` (administrator, once)
- A second drive with **20 GB or more free**
- About **1.5–2 GB on `C:`** regardless — the WSL2 kernel and platform
  components live there and cannot be relocated. This repo moves the distro
  disk, not the platform.
- PowerShell 5.1 or later

---

## Quickstart

**1. From Windows PowerShell, in the repo directory:**

```powershell
.\windows\Import-Devbox.ps1 -TargetDrive D
```

Verifies the image URL, downloads it, checks its SHA256 against
`ROOTFS_SHA256`, imports the distro to
`D:\wsl\devbox`, creates your Linux user, writes `/etc/wsl.conf`, and
terminates the distro so systemd takes effect. Safe to re-run: it stops if the
distro already exists unless you pass `-Force`.

**2. Enter the distro and bootstrap:**

```bash
wsl -d devbox
cd /path/to/wsl2-devbox          # or clone it again inside the distro
./bootstrap.sh --generate-secrets
```

`--generate-secrets` creates `.env` from `.env.example` and fills every
`CHANGEME` with a random value. It never rotates a secret that is already set,
so it is safe to pass on every run. Set `TARGET_DRIVE` in `.env` to the drive
letter you used in step 1 — `verify.sh` has no default and fails without it.

`bootstrap.sh` will tell you to terminate the distro once, so systemd and your
default user apply. From PowerShell: `wsl --terminate devbox`. Then re-enter and
run `./bootstrap.sh` again — it is idempotent, so the second pass only does
what the first could not.

**3. Prove it:**

```bash
./verify.sh
```

Output shape (abridged; `<…>` stands for whatever your machine reports):

```
RESULT  CHECK                                 DETAIL
------  ------------------------------------  --------------------------------
PASS    running inside WSL                    <kernel string>
PASS    systemd=true in /etc/wsl.conf         systemd=true
PASS    target drive /mnt/<drive> mounted     /mnt/<drive>  avail <size>
PASS    docker daemon responds                <engine version>
PASS    node matches NODE_MAJOR               v<NODE_MAJOR>.<x>.<y>
...
required failures: 0   warnings: <n>   total checks: 21
devbox is healthy
```

From Windows, check the half `verify.sh` cannot see — that the disk really is
off `C:`:

```powershell
.\windows\Test-Devbox.ps1 -TargetDrive D
```

**4. Bring up a stack (optional):**

```bash
cd docker/wordpress && docker compose --env-file ../../.env up -d
# http://127.0.0.1:8080
cd ../n8n && docker compose --env-file ../../.env up -d
# http://127.0.0.1:5678
```

---

## What gets installed

All versions come from [`versions.env`](versions.env). Change a value, re-run
`./bootstrap.sh`, re-run `./verify.sh`.

| Component | Pin | Source |
|---|---|---|
| Ubuntu | `UBUNTU_RELEASE` | Ubuntu 24.04 LTS WSL image |
| Docker Engine + Compose plugin | repo latest | Docker's official apt repository |
| Node | `NODE_MAJOR` | nvm `NVM_VERSION` |
| DDEV | `DDEV_VERSION` | `pkg.ddev.com` apt repository |
| mkcert | `MKCERT_VERSION` | GitHub release binary |
| MySQL / WordPress / n8n | `*_IMAGE` | Docker Hub official images |
| Ubuntu WSL image | `ROOTFS_URL` + `ROOTFS_SHA256` | `releases.ubuntu.com`, checked against `SHA256SUMS` |

---

## mkcert and the Windows trust store

`bootstrap.sh` creates a local CA **inside the distro**. Your browser runs on
Windows and has not seen it, so DDEV sites show as untrusted until you bridge
the gap. Either:

**A. Install mkcert on Windows and share the CAROOT** (preferred — one CA):

```powershell
winget install FiloSottile.mkcert
# Point Windows mkcert at the distro's CA directory, then trust it:
$env:CAROOT = "\\wsl$\devbox\home\devbox\.local\share\mkcert"
mkcert -install
```

**B. Import the certificate once:**

```powershell
Import-Certificate -FilePath "\\wsl$\devbox\home\devbox\.local\share\mkcert\rootCA.pem" `
  -CertStoreLocation Cert:\CurrentUser\Root
```

Adjust the path if your `DEVBOX_USER` differs, or run `mkcert -CAROOT` inside
the distro to print it. Option A keeps one CA for both sides; option B pins a
copy that goes stale if the CA is ever regenerated.

---

## Teardown

```bash
./destroy.sh                   # dry run — prints the plan, changes nothing
./destroy.sh --apply           # stacks + CA, volumes kept; type the distro name to confirm
./destroy.sh --apply --volumes # also deletes volumes — DATA LOSS
./destroy.sh --apply --all     # also removes docker-ce, ddev, nvm, mkcert
```

A process inside the distro cannot unregister the distro, so the last step runs
from Windows:

```powershell
.\windows\Remove-Devbox.ps1                              # dry run
.\windows\Remove-Devbox.ps1 -Apply -RemoveInstallDirectory
```

---

## Repository layout

```
.
├── bootstrap.sh              provision the toolchain inside the distro (idempotent)
├── verify.sh                 pass/fail table; non-zero exit on failure
├── destroy.sh                teardown; dry-run by default
├── versions.env              every pinned version, one file
├── .env.example              every setting and secret, with placeholders
├── lib/common.sh             logging, guards, env loading, confirm_typed()
├── bin/github-mcp.sh         GitHub MCP server wrapper; token from env only
├── windows/
│   ├── Import-Devbox.ps1     download rootfs, import distro to TARGET_DRIVE
│   ├── Remove-Devbox.ps1     unregister distro; dry-run by default
│   ├── Test-Devbox.ps1       Windows-side checks (is the disk really off C:?)
│   └── PSScriptAnalyzerSettings.psd1   lint settings used by CI
├── docker/
│   ├── wordpress/compose.yaml   WordPress + MySQL 8, loopback-bound
│   └── n8n/compose.yaml         n8n, loopback-bound
├── docs/architecture.md      component view, trust boundary, design rationale
├── docs/PUBLISHING.md        pre-merge / pre-announce checklist
├── docs/social-proof.md      DRAFT evidence checklist (not published anywhere)
├── CLAUDE.md                 rules for AI agents working in this repo
├── TROUBLESHOOTING.md        the failures this build actually hit, and the fixes
├── SECURITY.md               what is hardened, and the trade-offs taken
└── .github/workflows/ci.yml  shellcheck · compose validate · PSScriptAnalyzer · gitleaks
```

---

## Security

Short version: every published port is bound to `127.0.0.1`, the database
publishes no port at all, MySQL is the 8.4 LTS line, no credential
has a default value, no token is ever read from a file, and `gitleaks` runs over
the full git history in CI.

The trade-offs taken — passwordless sudo in the distro, `WORDPRESS_DEBUG=1`,
a local root CA, images pinned by tag rather than digest — are each named and
justified in [`SECURITY.md`](SECURITY.md).

---

## Limitations

- **Windows only.** The guest is Linux; the host scripts are PowerShell and the
  mkcert bridge is Windows-specific. There is no portability claim here.
- **Ubuntu only.** The rootfs URL and apt repositories assume Ubuntu. Debian
  would mostly work; it is untested.
- **One distro per checkout.** `DISTRO_NAME` is a single value. Running two
  devboxes side by side means two checkouts with different names.
- **systemd required** for the Docker service. A WSL build too old for systemd
  falls back to `sudo service docker start`, which `bootstrap.sh` tells you
  about but does not automate.
- **`ext4.vhdx` only grows.** Reclaiming space needs `Optimize-VHD` or
  `diskpart` from Windows. See TROUBLESHOOTING.
- **Images pinned by tag, not digest.** Fine for a dev box, not good enough for
  anything reproducible to the byte.
- **Not a production pattern.** Debug flags on, passwordless sudo, self-signed
  CA. Do not copy this straight to a server.

---

## Licence

MIT — see [LICENSE](LICENSE). Lift any of it.
