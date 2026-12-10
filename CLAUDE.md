# CLAUDE.md — rules for agents working in this repository

This is a **public** repository. Everything committed here, including history,
is published. These rules are not optional; if a request conflicts with them,
stop and say so instead of guessing.

## Hard rules

1. **Fresh public repo only.** Do not import, copy history from, rename, or
   reference content from any earlier private repository of this setup.
2. **No secrets, ever.** No credentials, tokens, keys, personal data or
   machine-specific private paths in any committed file or commit message.
   - Tokens come from the environment only (`bin/github-mcp.sh` reads
     `GITHUB_PERSONAL_ACCESS_TOKEN` and refuses arguments and classic `ghp_` tokens).
   - Passwords live only in the gitignored `.env`; `.env.example` holds
     `CHANGEME` placeholders and nothing else.
3. **Localhost only.** Every published port is `127.0.0.1:<host>:<container>`.
   Databases publish no port. Never add a `0.0.0.0` or bare `<host>:<container>`
   mapping.
4. **MySQL 8.** `MYSQL_IMAGE` is `mysql:8.x` (currently the 8.4 LTS line).
   Not MariaDB, not MySQL 5.x.
5. **No hardcoded drive.** Paths derive from `TARGET_DRIVE`. Scripts must not
   default to or embed a drive letter; docs and examples may show `D:`.
6. **No unverified versions.** Every pin lives in `versions.env` and is checked
   against its official upstream source before it changes. Anything that can't be
   verified stays marked `CONFIRM` with what still needs checking. Never invent
   a version, and never claim one was tested on a machine it was not run on.
7. **Idempotent and verifiable.** Every `bootstrap.sh` step checks for its own
   result first and is safe to re-run. `--generate-secrets` never rotates
   a value that is already set. `verify.sh` is read-only and exits non-zero on
   any required failure.
8. **Destructive means dry-run first.** `destroy.sh` and
   `windows/Remove-Devbox.ps1` only print a plan by default, and `--apply`/`-Apply`
   requires typing the distro name. Keep it that way.
9. **No unsubstantiated claims.** README and docs state only what CI or a
   recorded run shows. `docs/social-proof.md` is a draft and is never posted
   anywhere by an agent.
10. **Branch + PR.** Never push to `main`; never merge without the owner's
    explicit go-ahead.

## Checks to run before every push

```bash
for f in bootstrap.sh verify.sh destroy.sh bin/*.sh lib/*.sh; do bash -n "$f"; done
shellcheck -S warning -x bootstrap.sh verify.sh destroy.sh bin/*.sh lib/*.sh
git ls-files -s bootstrap.sh verify.sh destroy.sh bin/github-mcp.sh   # want 100755

# compose resolves and every published port is on 127.0.0.1
cp .env.example .env && set -a && . ./versions.env && . ./.env && set +a
for d in docker/*/; do
  docker compose --project-directory "$d" -f "${d}compose.yaml" config --format json \
    | jq -e '[.services[] | (.ports // [])[] | select(.host_ip != "127.0.0.1")] | length == 0'
done
rm -f .env

# secret scan over the full history
gitleaks detect --source . --log-opts="--all" --redact
```

CI (`.github/workflows/ci.yml`) runs the same checks plus PSScriptAnalyzer on
`windows/` with `windows/PSScriptAnalyzerSettings.psd1`. See `docs/PUBLISHING.md`
for the full pre-announce checklist.
