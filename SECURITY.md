# Security notes

This is a local development environment, not a server. It is still written to a
standard, because a laptop joins untrusted networks and a dev box holds real
credentials for third-party services.

Every decision below is deliberate. Where a choice trades safety for
convenience, the trade is named rather than hidden.

## Reporting a problem

If you find a security problem in these scripts, open a GitHub issue for
anything non-sensitive, or use GitHub's private vulnerability reporting on this
repository for anything you would rather not post publicly. There is no bug
bounty; this is a personal project.

## What this repo does

**Every published port is bound to `127.0.0.1`.**
A compose mapping of `8080:80` listens on every interface, including the Wi-Fi
you joined at an airport. The mappings here are `127.0.0.1:8080:80`. CI resolves
every compose file with `docker compose config` and fails if any published port
has a host address other than `127.0.0.1`; `verify.sh` runs the same check
(with a static fallback before Docker is installed).

**The database publishes no port at all.**
MySQL is reachable only from the `wordpress` service on the compose network.
Use `docker compose exec db mysql ...` when you need a shell.

**MySQL 8, on the 8.4 LTS line.**
The stack pins `mysql:8.4`. The 8.0 series is no longer updated (its last
official Docker image was published in May 2026) and 5.7 passed end of life in
October 2023. CI fails on any `mysql:5.*` or MariaDB reference in the compose
and env files, and on a `MYSQL_IMAGE` that is not `mysql:8.x`.

**No credential has a default.**
Every secret is `${VAR:?...}` in the compose files, so the stack refuses to
start rather than silently coming up with a well-known password.
`bootstrap.sh --generate-secrets` writes `.env` with values from
`openssl rand`, at mode `600`, and never rotates a secret that is already set.
`.env` is gitignored; `verify.sh` fails if it is ever tracked and warns if a
value is still `CHANGEME`.

**No token is ever read from a file.**
`bin/github-mcp.sh` takes its token from the environment only. It refuses
arguments, because an argument is visible in `ps` to every user on the machine.
It also refuses classic `ghp_` tokens outright: classic PATs cannot be scoped to
individual repositories, so a leak exposes everything the account can reach. Use
a fine-grained token, read-only, shortest expiry you can tolerate.

**Secret scanning runs on the whole history, in CI.**
`gitleaks` runs with `fetch-depth: 0`, plus a `git grep` across every commit.
This repo exists partly because an earlier version of this setup had a classic
PAT hardcoded in a script. The lesson was not "be more careful" — it was "make
the check automatic and make it fail the build."

**Downloads are pinned and, where upstream allows, checksummed.**
The Ubuntu WSL image is checked against `ROOTFS_SHA256` (taken from Ubuntu's
`SHA256SUMS`) before import, and a mismatch deletes the file and stops. nvm is
fetched from a pinned tag. The mkcert binary is fetched from a pinned GitHub
release over HTTPS; mkcert publishes no checksum file, so that download is not
hash-verified — the one remaining gap.

**Destructive steps are dry-run by default and need a typed confirmation.**
`destroy.sh` and `Remove-Devbox.ps1` only print a plan unless told to apply it,
and then require the distro name to be typed (`destroy.sh --volumes` also needs
`delete-volumes`).

**Telemetry off where it is optional.**
`N8N_DIAGNOSTICS_ENABLED: "false"`.

**`appendWindowsPath=false`.**
The Windows `PATH` is kept out of the Linux shell, so a `docker.exe` or
`node.exe` on the Windows side can never shadow the binary inside the distro.
It also keeps Windows directories off the search path of anything running in the
distro.

## Accepted trade-offs

**Passwordless sudo for the devbox user.**
`Import-Devbox.ps1` writes a `NOPASSWD` sudoers entry. This matches how cloud
images behave and is what lets `bootstrap.sh` run unattended. It means anything
that can execute code as your user inside the distro can become root inside the
distro. Acceptable for a single-user dev VM with no inbound network service; not
acceptable on anything shared or reachable. To opt out: delete
`/etc/sudoers.d/90-<user>`, run `sudo passwd <user>`, and expect to type a
password during `bootstrap.sh`.

**`WORDPRESS_DEBUG=1` by default.**
Verbose errors are the point in development. Never carry this environment file
to anything internet-facing.

**mkcert installs a local root CA.**
That CA can mint a trusted certificate for any hostname on the machines that
trust it. It is the normal cost of local HTTPS. Keep `rootCA-key.pem` private —
it is gitignored here — and run `mkcert -uninstall` when you are done with the
box. `destroy.sh` does that for you.

**Images are pinned by tag, not by digest.**
A tag can be re-pointed. Pinning by digest would be stricter and is the right
call for anything that matters; for a dev box that gets rebuilt often, tags are
the pragmatic choice.

## Out of scope

This repo does not harden the Windows host, manage firewall rules, or protect
against a hostile process already running as your user. It assumes you control
the machine.
