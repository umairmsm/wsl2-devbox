# Troubleshooting

Real failures from building this, with the fix that actually worked. Ordered by
how often they bite.

---

## Image download fails: DNS error, 404, HTML instead of a tarball, or SHA256 mismatch

**Symptom.** `Invoke-WebRequest` reports the host cannot be resolved, or the
download finishes suspiciously fast and `wsl --import` then fails with an
unhelpful error because the "tarball" is an HTML error page.

**Cause.** The image URL is the fragile part, for three reasons:

1. **A typo in the hostname.** A DNS failure looks like a network problem and
   is not one. Copy the URL, don't retype it.
2. **Files move.** Canonical has published WSL images in several places over
   the years (`cloud-images.ubuntu.com/wsl/`, `cdimages.ubuntu.com/ubuntu-wsl/`,
   `releases.ubuntu.com/<codename>/`). The default here is the point-release
   image on `releases.ubuntu.com/noble/`; the older
   `cloud-images.ubuntu.com/wsl/releases/24.04/current/` path still resolves
   but serves the April 2024 image.
3. **A new point release replaces the file.** When 24.04.6 appears, the
   `.wsl` filename changes and the checksum with it.

**Fix.** `Import-Devbox.ps1` sends a `HEAD` request before downloading and
fails loudly, naming the URL, rather than saving an error page; after the
download it checks the SHA256 against `ROOTFS_SHA256` and deletes the file on a
mismatch. When either step fails: open <https://releases.ubuntu.com/noble/>,
copy the exact `ubuntu-24.04.<n>-wsl-amd64.wsl` link into `ROOTFS_URL`, and copy
its line from `SHA256SUMS` in the same directory into `ROOTFS_SHA256`, both in
`versions.env`.

**Fallback.** Let WSL fetch the image itself, then relocate it:

```powershell
wsl --install Ubuntu-24.04
wsl --terminate Ubuntu-24.04
wsl --export Ubuntu-24.04 D:\wsl\ubuntu-export.tar
wsl --unregister Ubuntu-24.04
wsl --import devbox D:\wsl\devbox D:\wsl\ubuntu-export.tar --version 2
Remove-Item D:\wsl\ubuntu-export.tar
```

Then run `bootstrap.sh` inside `devbox` as usual. This route costs a round trip
through `C:` for the export, so make sure there is a few GB free first.

---

## `docker` says "Cannot connect to the Docker daemon"

Three distinct causes, in the order to check them.

**1. systemd is not running.** `docker-ce` is a systemd service. A distro
imported with `wsl --import` does not have systemd enabled by default.

```bash
grep systemd /etc/wsl.conf      # want: systemd=true
pidof systemd                   # want: a PID
```

If `/etc/wsl.conf` is right but `pidof systemd` is empty, the distro has not
been restarted since the file was written. From Windows:

```powershell
wsl --terminate devbox
```

Then re-enter. A `wsl --shutdown` is the bigger hammer if that is not enough.

**2. Your user is not in the `docker` group yet.** `bootstrap.sh` adds you, but
group membership is only picked up by a new login session.

```bash
id -nG | tr ' ' '\n' | grep -x docker
```

If that prints nothing, terminate the distro as above. `newgrp docker` works for
the current shell as a stopgap.

**3. systemd genuinely unavailable.** On an older WSL build, start the daemon
the old way:

```bash
sudo service docker start
```

---

## The distro ended up on `C:` anyway

`wsl --import` honours the path you give it, so this means the path argument was
wrong. Confirm where the disk actually is:

```powershell
.\windows\Test-Devbox.ps1 -TargetDrive D
```

It reads the install path out of
`HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss` and fails the
`disk is on D: not C:` check if the disk is in the wrong place. To move an
existing distro, export it, unregister it, and import it again at the right
path — there is no in-place move.

---

## `ddev=<version>` is not available

```
E: Version '<DDEV_VERSION>' for 'ddev' was not found
```

The DDEV apt repository keeps a window of versions, not all of them. See what is
actually there and pick one:

```bash
apt-cache madison ddev
```

Then set `DDEV_VERSION` in `versions.env` to a version that exists, or leave it
empty to take whatever the repo currently serves.

---

## Browser shows "Not secure" for a DDEV site

mkcert created and installed a root CA **inside the distro**. Your browser runs
on Windows and has never seen it. See the README section
"mkcert and the Windows trust store" — the short version is that you install
`mkcert` on Windows too and point it at the same `CAROOT`, or import
`rootCA.pem` into the Windows store once.

---

## n8n login loops or rejects the session cookie

n8n refuses to set a session cookie over plain HTTP unless told to. The compose
file sets `N8N_SECURE_COOKIE: "false"` for exactly this reason, because the
stack is reachable only on `127.0.0.1`. If you put a TLS terminator in front of
it, remove that line.

---

## Everything was working, now nothing resolves inside the distro

WSL regenerates `/etc/resolv.conf` on boot when `generateResolvConf=true`, which
is what `/etc/wsl.conf` sets here. A VPN client on Windows can leave the distro
pointing at a nameserver it can no longer reach. Reconnect or disconnect the VPN
and terminate the distro to force regeneration:

```powershell
wsl --terminate devbox
```

If you have pinned `generateResolvConf=false` at some point and hand-written
`/etc/resolv.conf`, that file is now stale and is the first thing to check.

---

## Disk keeps growing after deleting images

`ext4.vhdx` is a sparse, grow-only file: deleting files inside Linux does not
shrink it. Reclaim the space from Windows:

```powershell
wsl --shutdown
Optimize-VHD -Path D:\wsl\devbox\ext4.vhdx -Mode Full   # needs Hyper-V tools
```

Without the Hyper-V module, `diskpart`'s `compact vdisk` does the same job.
Prune inside Linux first:

```bash
docker system prune -a --volumes   # destructive; read what it lists
```
