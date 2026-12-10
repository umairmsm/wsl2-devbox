#Requires -Version 5.1
<#
.SYNOPSIS
    Create the WSL2 devbox distro on a drive of your choosing.

.DESCRIPTION
    Downloads the Ubuntu WSL rootfs, imports it as a new WSL2 distro whose
    virtual disk lives on -TargetDrive (not C:), creates your Linux user and
    writes /etc/wsl.conf. Idempotent: if the distro already exists it stops
    unless -Force is given.

    Roughly 1.5-2 GB still lands on C: for the WSL2 kernel and platform
    components. That part cannot be relocated; only the distro disk can.

    Run from an elevated PowerShell prompt the first time, because enabling the
    WSL feature needs administrator rights.

.EXAMPLE
    .\Import-Devbox.ps1 -TargetDrive D

.EXAMPLE
    .\Import-Devbox.ps1 -TargetDrive E -DistroName devbox2 -KeepTarball
#>
[CmdletBinding()]
param(
    # Drive letter only: D, not D: and not D:\
    [Parameter()]
    [ValidatePattern('^[A-Za-z]$')]
    [string]$TargetDrive,

    [Parameter()]
    [string]$DistroName,

    [Parameter()]
    [string]$VersionsFile = (Join-Path $PSScriptRoot '..\versions.env'),

    # Re-import over an existing distro of the same name (destroys it first).
    [switch]$Force,

    # Keep the downloaded rootfs tarball instead of deleting it.
    [switch]$KeepTarball
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is far faster without it

# Make wsl.exe emit UTF-8 instead of UTF-16LE, so its output can be parsed.
$env:WSL_UTF8 = '1'

function Write-Step { param([string]$Message) Write-Host "`n==> $Message" -ForegroundColor Cyan }
function Write-Ok   { param([string]$Message) Write-Host "[  ok  ] $Message" -ForegroundColor Green }
function Write-Warn2 { param([string]$Message) Write-Host "[ warn ] $Message" -ForegroundColor Yellow }
function Exit-WithError { param([string]$Message) Write-Host "[ fail ] $Message" -ForegroundColor Red; exit 1 }

function Import-VersionsFile {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { Exit-WithError "versions file not found: $Path" }
    $map = @{}
    foreach ($line in Get-Content -LiteralPath $Path) {
        $trimmed = $line.Trim()
        if ($trimmed -eq '' -or $trimmed.StartsWith('#')) { continue }
        $idx = $trimmed.IndexOf('=')
        if ($idx -lt 1) { continue }
        $key = $trimmed.Substring(0, $idx).Trim()
        $val = $trimmed.Substring($idx + 1).Trim().Trim('"').Trim("'")
        $map[$key] = $val
    }
    return $map
}

# ---------------------------------------------------------------------------
Write-Step 'Reading versions.env'
$cfg = Import-VersionsFile -Path $VersionsFile
foreach ($required in @('DISTRO_NAME', 'ROOTFS_URL', 'DEVBOX_USER')) {
    if (-not $cfg.ContainsKey($required) -or [string]::IsNullOrWhiteSpace($cfg[$required])) {
        Exit-WithError "$required is missing from $VersionsFile"
    }
}
if (-not $DistroName) { $DistroName = $cfg['DISTRO_NAME'] }
if (-not $TargetDrive) {
    $envFile = Join-Path $PSScriptRoot '..\.env'
    if (Test-Path -LiteralPath $envFile) {
        $envMap = Import-VersionsFile -Path $envFile
        if ($envMap.ContainsKey('TARGET_DRIVE')) { $TargetDrive = $envMap['TARGET_DRIVE'] }
    }
}
if (-not $TargetDrive) { Exit-WithError 'No target drive. Pass -TargetDrive D or set TARGET_DRIVE in .env.' }
$TargetDrive = $TargetDrive.ToUpperInvariant()
$linuxUser = $cfg['DEVBOX_USER']
$rootfsUrl = $cfg['ROOTFS_URL']
$rootfsSha256 = ''
if ($cfg.ContainsKey('ROOTFS_SHA256')) { $rootfsSha256 = $cfg['ROOTFS_SHA256'].ToLowerInvariant() }
Write-Ok "distro=$DistroName  drive=${TargetDrive}:  user=$linuxUser"

Write-Step 'Checking prerequisites'
if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    Exit-WithError 'wsl.exe not found. Install WSL first: wsl --install --no-distribution'
}
if (-not (Test-Path -LiteralPath "${TargetDrive}:\")) {
    Exit-WithError "drive ${TargetDrive}: is not available on this machine."
}
$free = (Get-PSDrive -Name $TargetDrive).Free
if ($free -lt 20GB) {
    Write-Warn2 ("only {0:N1} GB free on {1}: - 20 GB or more is recommended." -f ($free / 1GB), $TargetDrive)
}
& wsl.exe --set-default-version 2 | Out-Null
Write-Ok 'WSL default version set to 2'

Write-Step 'Checking for an existing distro'
$existing = @(& wsl.exe --list --quiet 2>$null | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
if ($existing -contains $DistroName) {
    if (-not $Force) {
        Write-Ok "distro '$DistroName' already exists - nothing to do."
        Write-Host "    Enter it with:  wsl -d $DistroName"
        Write-Host "    Re-import from scratch with:  -Force  (this DESTROYS the existing distro)"
        exit 0
    }
    Write-Warn2 "-Force given: unregistering '$DistroName'. All data inside it will be lost."
    $answer = Read-Host "Type the distro name to confirm destruction"
    if ($answer -ne $DistroName) { Exit-WithError 'confirmation did not match; aborted.' }
    & wsl.exe --unregister $DistroName | Out-Null
    Write-Ok "unregistered $DistroName"
}

Write-Step 'Verifying the rootfs URL before downloading'
try {
    $head = Invoke-WebRequest -Uri $rootfsUrl -Method Head -UseBasicParsing -TimeoutSec 30
} catch {
    Exit-WithError @"
HEAD request failed for:
  $rootfsUrl
Canonical replaces these files between point releases. Open
https://releases.ubuntu.com/noble/ in a browser, copy the current
ubuntu-24.04.<n>-wsl-amd64.wsl link into ROOTFS_URL and its SHA256SUMS line
into ROOTFS_SHA256 in versions.env. See TROUBLESHOOTING.md, 'Image download fails'.
Underlying error: $($_.Exception.Message)
"@
}
$contentType = [string]$head.Headers['Content-Type']
if ($contentType -and $contentType -match 'text/html') {
    Exit-WithError "that URL returns an HTML page, not a tarball. Fix ROOTFS_URL in versions.env."
}
$expectedBytes = 0
if ($head.Headers['Content-Length']) { $expectedBytes = [int64]$head.Headers['Content-Length'] }
Write-Ok ("URL reachable ({0:N0} MB)" -f ($expectedBytes / 1MB))

Write-Step 'Downloading rootfs'
$downloadDir = Join-Path $PSScriptRoot '..\downloads'
New-Item -ItemType Directory -Force -Path $downloadDir | Out-Null
$tarball = Join-Path $downloadDir ([System.IO.Path]::GetFileName(([uri]$rootfsUrl).LocalPath))

function Test-RootfsHash {
    param([Parameter(Mandatory)][string]$Path)
    if (-not $rootfsSha256) { return $true }
    $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    return ($actual -eq $rootfsSha256)
}

if ((Test-Path -LiteralPath $tarball) -and (Test-RootfsHash -Path $tarball)) {
    Write-Ok "already downloaded and verified: $tarball"
} else {
    Invoke-WebRequest -Uri $rootfsUrl -OutFile $tarball -UseBasicParsing
    Write-Ok "downloaded to $tarball"
}

if ($rootfsSha256) {
    if (-not (Test-RootfsHash -Path $tarball)) {
        Remove-Item -LiteralPath $tarball -Force -ErrorAction SilentlyContinue
        Exit-WithError "SHA256 mismatch for $tarball. The download is corrupt or ROOTFS_URL and ROOTFS_SHA256 in versions.env do not match; the file was deleted."
    }
    Write-Ok 'SHA256 matches ROOTFS_SHA256'
} else {
    Write-Warn2 'ROOTFS_SHA256 is empty in versions.env - integrity NOT verified.'
}

Write-Step 'Importing the distro'
$installPath = Join-Path "${TargetDrive}:\wsl" $DistroName
New-Item -ItemType Directory -Force -Path $installPath | Out-Null
& wsl.exe --import $DistroName $installPath $tarball --version 2
if ($LASTEXITCODE -ne 0) { Exit-WithError "wsl --import failed with exit code $LASTEXITCODE" }
Write-Ok "imported to $installPath"

Write-Step "Creating the '$linuxUser' user inside the distro"
# Double-quoted here-string: PowerShell substitutes $linuxUser before bash sees
# the script. Nothing else in it uses $, so bash receives plain literals.
$provision = @"
set -euo pipefail
if ! id -u '$linuxUser' >/dev/null 2>&1; then
  useradd -m -s /bin/bash '$linuxUser'
  usermod -aG sudo '$linuxUser'
  passwd -d '$linuxUser'
  printf '%s ALL=(ALL) NOPASSWD:ALL\n' '$linuxUser' > /etc/sudoers.d/90-$linuxUser
  chmod 0440 /etc/sudoers.d/90-$linuxUser
fi
cat > /etc/wsl.conf <<'WSLCONF'
[boot]
systemd=true

[user]
default=$linuxUser

[interop]
enabled=true
appendWindowsPath=false

[network]
generateResolvConf=true
WSLCONF
echo provisioned
"@
$provision = $provision -replace "`r`n", "`n"
$provision | & wsl.exe -d $DistroName -u root -- bash -s
if ($LASTEXITCODE -ne 0) { Exit-WithError "user provisioning failed with exit code $LASTEXITCODE" }
Write-Ok "user '$linuxUser' created with passwordless sudo, /etc/wsl.conf written"

Write-Step 'Restarting the distro so systemd and the default user take effect'
& wsl.exe --terminate $DistroName | Out-Null
Write-Ok 'terminated; it will restart on next entry'

if (-not $KeepTarball) {
    Remove-Item -LiteralPath $tarball -Force -ErrorAction SilentlyContinue
    Write-Ok 'removed the downloaded tarball (pass -KeepTarball to keep it)'
}

Write-Host ''
Write-Host 'Next steps:' -ForegroundColor Cyan
Write-Host "  1. wsl -d $DistroName"
Write-Host '  2. cd into this repo inside the distro, then:'
Write-Host '       cp .env.example .env'
Write-Host '       ./bootstrap.sh --generate-secrets'
Write-Host '  3. Terminate once more when bootstrap tells you to, then:'
Write-Host '       ./verify.sh'
Write-Host '  4. For trusted HTTPS in your Windows browser, see the README'
Write-Host '     section "mkcert and the Windows trust store".'
