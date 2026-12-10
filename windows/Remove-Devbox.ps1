#Requires -Version 5.1
<#
.SYNOPSIS
    Unregister the WSL2 devbox distro and remove its disk.

.DESCRIPTION
    SAFE BY DEFAULT. With no switches it only prints what it would do.
    Nothing is removed until -Apply is given, and -Apply still requires you to
    type the distro name to confirm.

    Unregistering a distro permanently deletes its ext4.vhdx - every file in
    the Linux filesystem, every Docker volume, every uncommitted change.

.EXAMPLE
    .\Remove-Devbox.ps1
    Dry run.

.EXAMPLE
    .\Remove-Devbox.ps1 -Apply
    Unregister after confirmation.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [string]$DistroName,

    [Parameter()]
    [string]$VersionsFile = (Join-Path $PSScriptRoot '..\versions.env'),

    # Actually do it. Without this, the script only reports.
    [switch]$Apply,

    # Also delete the install directory left behind on the target drive.
    [switch]$RemoveInstallDirectory
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$env:WSL_UTF8 = '1'

function Write-Step { param([string]$Message) Write-Host "`n==> $Message" -ForegroundColor Cyan }
function Write-Ok   { param([string]$Message) Write-Host "[  ok  ] $Message" -ForegroundColor Green }
function Write-Warn2 { param([string]$Message) Write-Host "[ warn ] $Message" -ForegroundColor Yellow }
function Exit-WithError { param([string]$Message) Write-Host "[ fail ] $Message" -ForegroundColor Red; exit 1 }

if (-not $DistroName) {
    if (-not (Test-Path -LiteralPath $VersionsFile)) { Exit-WithError "versions file not found: $VersionsFile" }
    foreach ($line in Get-Content -LiteralPath $VersionsFile) {
        if ($line -match '^\s*DISTRO_NAME\s*=\s*(.+?)\s*$') { $DistroName = $Matches[1].Trim('"').Trim("'") }
    }
}
if (-not $DistroName) { Exit-WithError 'No distro name. Pass -DistroName or set DISTRO_NAME in versions.env.' }

$existing = @(& wsl.exe --list --quiet 2>$null | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
if ($existing -notcontains $DistroName) {
    Write-Ok "distro '$DistroName' is not registered - nothing to do."
    exit 0
}

# Locate the install directory from the registry so we can report it.
$installDir = $null
$lxssPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
if (Test-Path $lxssPath) {
    foreach ($key in Get-ChildItem $lxssPath -ErrorAction SilentlyContinue) {
        $props = Get-ItemProperty -Path $key.PSPath -ErrorAction SilentlyContinue
        if ($props -and $props.DistributionName -eq $DistroName) { $installDir = $props.BasePath }
    }
}

Write-Step 'Plan'
Write-Host "   1. wsl --terminate $DistroName"
Write-Host "   2. wsl --unregister $DistroName"
Write-Host "      This DELETES the distro's ext4.vhdx: all Linux files, all Docker volumes."
if ($installDir) {
    Write-Host "      Install directory: $installDir"
    if ($RemoveInstallDirectory) { Write-Host "   3. Remove-Item -Recurse on that directory" }
    else { Write-Host "   3. (skipped) pass -RemoveInstallDirectory to delete the leftover folder" }
} else {
    Write-Warn2 'could not determine the install directory from the registry'
}
Write-Host '      Your Windows files, this repo and the mkcert CA are untouched.'

if (-not $Apply) {
    Write-Host ''
    Write-Warn2 'Dry run - nothing was changed. Re-run with -Apply to execute.'
    exit 0
}

Write-Host ''
Write-Warn2 "This permanently deletes the '$DistroName' filesystem."
$answer = Read-Host "Type the distro name to confirm"
if ($answer -ne $DistroName) { Exit-WithError 'confirmation did not match; aborted.' }

Write-Step 'Terminating'
& wsl.exe --terminate $DistroName | Out-Null
Write-Ok 'terminated'

Write-Step 'Unregistering'
& wsl.exe --unregister $DistroName
if ($LASTEXITCODE -ne 0) { Exit-WithError "wsl --unregister failed with exit code $LASTEXITCODE" }
Write-Ok "unregistered $DistroName"

if ($RemoveInstallDirectory -and $installDir -and (Test-Path -LiteralPath $installDir)) {
    Write-Step 'Removing the install directory'
    Remove-Item -LiteralPath $installDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Ok "removed $installDir"
}

Write-Host ''
Write-Host 'Done. To rebuild:  .\Import-Devbox.ps1 -TargetDrive <letter>' -ForegroundColor Cyan
