#Requires -Version 5.1
<#
.SYNOPSIS
    Windows-side checks that verify.sh cannot make from inside the distro.

.DESCRIPTION
    Confirms the distro is registered, is WSL version 2, and that its virtual
    disk actually lives on the intended drive rather than on C:. Read-only.
    Exits non-zero on failure so another agent or CI can gate on it.

.EXAMPLE
    .\Test-Devbox.ps1 -TargetDrive D
#>
[CmdletBinding()]
param(
    [Parameter()][ValidatePattern('^[A-Za-z]$')][string]$TargetDrive,
    [Parameter()][string]$DistroName,
    [Parameter()][string]$VersionsFile = (Join-Path $PSScriptRoot '..\versions.env')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$env:WSL_UTF8 = '1'

$script:Failures = 0
function Add-Result {
    param([string]$Name, [bool]$Pass, [string]$Detail)
    $tag = if ($Pass) { 'PASS' } else { 'FAIL' }
    if (-not $Pass) { $script:Failures++ }
    $colour = if ($Pass) { 'Green' } else { 'Red' }
    Write-Host ("{0,-6} {1,-40} {2}" -f $tag, $Name, $Detail) -ForegroundColor $colour
}

$cfg = @{}
if (Test-Path -LiteralPath $VersionsFile) {
    foreach ($line in Get-Content -LiteralPath $VersionsFile) {
        if ($line -match '^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$') { $cfg[$Matches[1]] = $Matches[2].Trim('"').Trim("'") }
    }
}
if (-not $DistroName) { $DistroName = $cfg['DISTRO_NAME'] }
if (-not $TargetDrive) {
    $envFile = Join-Path $PSScriptRoot '..\.env'
    if (Test-Path -LiteralPath $envFile) {
        foreach ($line in Get-Content -LiteralPath $envFile) {
            if ($line -match '^\s*TARGET_DRIVE\s*=\s*(.*?)\s*$') { $TargetDrive = $Matches[1].Trim('"').Trim("'") }
        }
    }
}
if (-not $DistroName)  { Write-Host 'DISTRO_NAME not resolved' -ForegroundColor Red; exit 1 }
if (-not $TargetDrive) { Write-Host 'TARGET_DRIVE not resolved' -ForegroundColor Red; exit 1 }
$TargetDrive = $TargetDrive.ToUpperInvariant()

Write-Host ("{0,-6} {1,-40} {2}" -f 'RESULT', 'CHECK', 'DETAIL')
Write-Host ('-' * 86)

$wsl = Get-Command wsl.exe -ErrorAction SilentlyContinue
Add-Result 'wsl.exe available' ([bool]$wsl) $(if ($wsl) { $wsl.Source } else { 'not found' })

$registered = @(& wsl.exe --list --quiet 2>$null | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
Add-Result "distro '$DistroName' registered" ($registered -contains $DistroName) ($registered -join ', ')

$verbose = & wsl.exe --list --verbose 2>$null
$isV2 = $false
foreach ($line in $verbose) {
    $clean = ($line -replace '^\s*\*?\s*', '').Trim()
    if ($clean -match ("^" + [regex]::Escape($DistroName) + "\s+\S+\s+2$")) { $isV2 = $true }
}
Add-Result 'distro is WSL version 2' $isV2 $(if ($isV2) { 'version 2' } else { 'not reported as version 2' })

$installDir = $null
$lxssPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
if (Test-Path $lxssPath) {
    foreach ($key in Get-ChildItem $lxssPath -ErrorAction SilentlyContinue) {
        $props = Get-ItemProperty -Path $key.PSPath -ErrorAction SilentlyContinue
        if ($props -and $props.DistributionName -eq $DistroName) { $installDir = $props.BasePath }
    }
}
$onTargetDrive = $false
if ($installDir) { $onTargetDrive = ($installDir -replace '^\\\\\?\\', '').StartsWith("${TargetDrive}:", 'OrdinalIgnoreCase') }
Add-Result "disk is on ${TargetDrive}: not C:" $onTargetDrive $(if ($installDir) { $installDir } else { 'install path not found in registry' })

$vhdx = $null
if ($installDir) {
    $candidate = Join-Path ($installDir -replace '^\\\\\?\\', '') 'ext4.vhdx'
    if (Test-Path -LiteralPath $candidate) { $vhdx = Get-Item -LiteralPath $candidate }
}
Add-Result 'ext4.vhdx exists' ([bool]$vhdx) $(if ($vhdx) { ('{0:N1} GB' -f ($vhdx.Length / 1GB)) } else { 'not found' })

$mkcertOnWindows = Get-Command mkcert.exe -ErrorAction SilentlyContinue
Add-Result 'mkcert.exe on Windows (browser trust)' ([bool]$mkcertOnWindows) `
    $(if ($mkcertOnWindows) { $mkcertOnWindows.Source } else { 'optional - see README' })

Write-Host ''
if ($script:Failures -gt 0) {
    Write-Host "$($script:Failures) check(s) failed" -ForegroundColor Red
    exit 1
}
Write-Host 'Windows-side checks passed' -ForegroundColor Green
exit 0
