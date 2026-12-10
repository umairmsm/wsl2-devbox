# Architecture

## Why this layout

The constraint that shaped everything: **the system drive had no room.** A
default `wsl --install` puts the distro's `ext4.vhdx` under
`%LOCALAPPDATA%` on `C:`, where it grows to tens of gigabytes once Docker
images and a few WordPress databases land in it. So the distro is imported
explicitly onto a second drive, and every path in this repo is derived from a
single `TARGET_DRIVE` value rather than hardcoded.

What cannot be moved: roughly 1.5-2 GB on `C:` for the WSL2 kernel, the
virtual machine platform and the WSL store package. That is a platform
constraint, not something this repo can route around, and the README says so
rather than pretending otherwise.

## Component view

```mermaid
flowchart TB
    subgraph WIN["Windows host"]
        BROWSER["Browser<br/>(trusts mkcert root CA)"]
        PS["Import-Devbox.ps1<br/>Remove-Devbox.ps1<br/>Test-Devbox.ps1"]
        TRUST["Windows certificate store"]
    end

    subgraph DRIVE["TARGET_DRIVE (e.g. D:)"]
        VHDX["&lt;drive&gt;:\wsl\devbox\ext4.vhdx"]
    end

    subgraph WSL["WSL2 distro 'devbox' — Ubuntu, systemd enabled"]
        BOOT["bootstrap.sh<br/>verify.sh / destroy.sh"]
        DOCKER["docker-ce + Compose plugin<br/>(apt repo, not Docker Desktop)"]
        NODE["Node via nvm"]
        DDEV["DDEV"]
        MKCERT["mkcert local CA"]

        subgraph STACKS["Compose stacks — 127.0.0.1 only"]
            WP["wordpress<br/>127.0.0.1:8080"]
            DB["mysql:8.4<br/>no published port"]
            N8N["n8n<br/>127.0.0.1:5678"]
        end
    end

    PS -->|wsl --import| VHDX
    VHDX --- WSL
    BOOT --> DOCKER
    BOOT --> NODE
    BOOT --> DDEV
    BOOT --> MKCERT
    DOCKER --> WP
    DOCKER --> N8N
    WP --> DB
    MKCERT -.->|rootCA.pem copied and trusted| TRUST
    TRUST --> BROWSER
    BROWSER -->|http/https on loopback| WP
    BROWSER -->|http on loopback| N8N
```

## Trust boundary

The only thing that crosses from Linux into Windows is the mkcert root CA
certificate, and it crosses because a browser running on Windows has to trust
certificates minted inside the distro. Nothing else is shared: no bind mount of
the Windows filesystem into a container, and `appendWindowsPath=false` keeps the
Windows `PATH` out of the Linux shell so a `docker` or `node` on the Windows side
can never shadow the one inside the distro.

## Why docker-ce and not Docker Desktop

Docker Desktop wires itself into WSL through its own helper distros and keeps a
large footprint on `C:` — which is the problem this build exists to solve. It
also has licensing conditions for larger organisations. Installing `docker-ce`
from Docker's apt repository inside the distro gives the same engine and
Compose plugin, keeps all of it on the target drive, and matches a Linux server
closely enough that what runs here runs there.

The cost, stated honestly: no Docker Desktop GUI, no automatic integration with
other WSL distros, and the `docker` service depends on systemd being enabled in
`/etc/wsl.conf`.
