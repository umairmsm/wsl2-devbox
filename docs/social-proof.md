# Social proof — DRAFT

> **DRAFT. Not for posting.** Working notes for collecting evidence before
> anything about this repo is shared publicly. Nothing here has been published.
> Every number in the draft copy is a `[placeholder]` until it is replaced by a
> value taken from a real, recorded run. If a claim has no evidence row marked
> ✅, it does not go in a post.

---

## 1. Evidence checklist

Collect each item, save it under `assets/` (or link it), then tick it.

| # | Evidence | How to capture | Where it comes from | Got it? |
|---|---|---|---|---|
| E1 | CI green on `main` | Link to the Actions run; screenshot the job list | GitHub Actions | ☐ |
| E2 | `verify.sh` table from a real build: `required failures: 0` | `./verify.sh \| tee verify.txt` inside the distro; screenshot or asciinema (`docs/PUBLISHING.md` §4) | Your Windows machine | ☐ |
| E3 | Disk really off `C:` | `.\windows\Test-Devbox.ps1 -TargetDrive <letter>` output, with the `disk is on <letter>: not C:` row | Your Windows machine | ☐ |
| E4 | `C:` free space before and after | `Get-PSDrive C` before the import and after a full bootstrap and a WordPress stack up | Your Windows machine | ☐ |
| E5 | Ports bound to loopback only | `docker port <container>` and `ss -ltn \| grep -E ':(8080\|5678)'` inside the distro: `127.0.0.1` only, MySQL absent | Your Windows machine | ☐ |
| E6 | Idempotency | Run `./bootstrap.sh` a second time; capture that every step reports `ok … present` and nothing reinstalls | Your Windows machine | ☐ |
| E7 | Safe teardown | `./destroy.sh` (dry run) output, and `Remove-Devbox.ps1` dry run | Your Windows machine | ☐ |
| E8 | Clean secret history | gitleaks job log from E1, plus a local `gitleaks detect --log-opts="--all"` | CI + local | ☐ |
| E9 | Time to a working box | Wall-clock from `Import-Devbox.ps1` start to `devbox is healthy`, on a stated connection | Your Windows machine | ☐ |
| E10 | Stacks come up healthy | `docker compose ps` showing `healthy`; `curl` to `127.0.0.1:8080` and `:5678/healthz` | Already done on a Linux Docker host (see §3); repeat inside WSL for E2 | ☐ |

Before posting any screenshot, check it for usernames, hostnames, internal IPs,
drive contents, browser tabs and notification pop-ups.

---

## 2. Claims inventory

Status key: ✅ substantiated now · 🟡 needs evidence from your machine · ⛔ do not claim

| Claim | Evidence | Status |
|---|---|---|
| Scripts pass `bash -n` and shellcheck (warning+) | CI `shell lint` job; local run before the first PR | ✅ once E1 is green |
| Every published port resolves to `127.0.0.1`; the DB publishes none | CI `compose validate` job (resolved config, jq check); local smoke test (§3) | ✅ |
| MySQL 8 (8.4 LTS line), not 5.7 / MariaDB | `versions.env`, CI `MySQL 8 only` step | ✅ |
| No secrets in history; gitleaks runs on full history in CI | CI `secret scan` job | ✅ once E1 is green |
| Ubuntu image is SHA256-verified before import | `Import-Devbox.ps1` code; a real run's `SHA256 matches` line | 🟡 code ✅, run needs E2/E3 |
| "One command to build, one to prove, one to remove" | README; E2, E6, E7 | 🟡 |
| Distro disk lives off `C:` | E3 | 🟡 |
| Saves `[N] GB` on `C:` | E4 | 🟡 — use your measured number only |
| `bootstrap.sh` is idempotent | E6 | 🟡 |
| Builds in `[N]` minutes | E9 | 🟡 — state the connection speed too |
| Works on Windows 10 and Windows 11 | Only the versions you actually ran it on | ⛔ until each one is run |
| "Production-ready" / "secure" (unqualified) | — | ⛔ README says it is a dev box, not a production pattern |
| Any user count, star count or adoption figure | — | ⛔ |

---

## 3. Evidence already gathered (build environment, not Windows)

Recorded on 2026-12-10 in a Linux container with Docker Engine 29.9.3 and
Compose 5.7.1. **This is not a WSL run**, so it can't stand in for E2–E9.

- `docker compose up --wait`: `mysql:8.4` (reports `8.4.13`) healthy,
  `wordpress:7.2-php8.3-apache` up, `n8nio/n8n:3.5.6` healthy.
- `curl http://127.0.0.1:8080/` → 302 to `/wp-admin/install.php`;
  `curl http://127.0.0.1:5678/healthz` → 200 `{"status":"ok"}`.
- `docker port`: wordpress `127.0.0.1:8080`, n8n `127.0.0.1:5678`, db none.
  Connections to the host's non-loopback address on 8080/5678 were refused.
- `./verify.sh` outside WSL: 21 checks; the WSL and toolchain checks fail as
  designed, exit code 1. The repo-hygiene, MySQL, port and stack checks pass.
- `generate_secrets` run three times: the second run changed nothing, and the
  third refilled only a key reset to `CHANGEME` and kept the n8n key.

---

## 4. Draft copy (three tones). Fill placeholders only from the evidence above

### A. LinkedIn, practitioner tone

> My `C:` drive was out of room, and a default WSL install puts the Linux
> disk right there. So I scripted the whole dev environment onto a second
> drive: WSL2 + Docker Engine + DDEV + Node, one `TARGET_DRIVE` setting.
>
> - one command builds it, one proves it (`verify.sh`, [21] checks, non-zero
>   exit on failure), and one tears it down (dry run by default)
> - every service binds to 127.0.0.1 only; the database publishes no port
> - MySQL 8.4, no default passwords, and secret scanning over the full git history in CI
>
> On my machine it moved [N] GB off `C:` and builds in about [N] minutes.
> It's open source (MIT): [repo link]

### B. Short post (X / Mastodon / Bluesky)

> Scripted my WSL2 + Docker + DDEV dev box onto a second drive. Build, verify
> ([21] checks) and teardown are one command each. Loopback-only ports, MySQL 8.4,
> CI secret scan over the full history. MIT: [repo link]

### C. Plain / README-style blurb

> `wsl2-devbox` provisions a WSL2 development environment whose virtual disk
> lives on a drive you choose. Docker Engine (not Docker Desktop), DDEV, Node
> and mkcert. Versions are pinned in one file, a `verify.sh` gate checks the
> build, and teardown is dry-run by default.

---

## 5. Before posting

- [ ] Every ✅ claim in the post has its evidence link or screenshot ready
- [ ] Every `[placeholder]` replaced with a measured value, or the sentence cut
- [ ] Screenshots checked for personal or machine-identifying details
- [ ] CI green on `main` at the commit being linked
- [ ] Nothing in the post that `README.md` "Limitations" contradicts
