#Requires -RunAsAdministrator
<#
.SYNOPSIS
  Installs or updates the Ohm Helper on this PC.

.DESCRIPTION
  - Copies OhmHelper.Service.exe and OhmHelper.Tray.exe to "C:\Program Files\Ohm Helper".
  - Writes C:\ProgramData\Ohm\helper.json, keeping the token on reinstall, and limits it to
    SYSTEM, Administrators and you.
  - Installs the "OhmHelper" Windows Service (automatic start, restarts on failure).
  - Starts the tray icon at your login.
  - Publishes the service over HTTPS on your tailnet with `tailscale serve`.

  Run it from the folder that holds the two .exe files, in an elevated PowerShell:
    powershell -ExecutionPolicy Bypass -File .\install.ps1 -DryRun

.PARAMETER DryRun
  Only log shutdown requests; never shut down. Use this for the first test.

.PARAMETER Port
  Loopback port for the service. Default 47123.
#>
param(
    [switch]$DryRun,
    [int]$Port = 47123
)

$ErrorActionPreference = 'Stop'

$serviceName = 'OhmHelper'
$eventSource = 'Ohm Helper'
$installDir = Join-Path $env:ProgramFiles 'Ohm Helper'
$dataDir = Join-Path $env:ProgramData 'Ohm'
$configPath = Join-Path $dataDir 'helper.json'
$serviceExe = Join-Path $installDir 'OhmHelper.Service.exe'
$trayExe = Join-Path $installDir 'OhmHelper.Tray.exe'

foreach ($file in 'OhmHelper.Service.exe', 'OhmHelper.Tray.exe') {
    if (-not (Test-Path (Join-Path $PSScriptRoot $file))) {
        throw "$file is missing next to install.ps1. Run scripts/publish.sh first and copy the whole folder."
    }
}

# --- Tailscale ---------------------------------------------------------------
$tailscale = (Get-Command tailscale.exe -ErrorAction SilentlyContinue).Source
if (-not $tailscale) { $tailscale = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe' }
if (-not (Test-Path $tailscale)) { throw 'Tailscale is not installed. See docs/setup/03-pc-helper-and-tailscale.md.' }

$tsStatus = & $tailscale status --json | ConvertFrom-Json
if ($tsStatus.BackendState -ne 'Running') { throw "Tailscale isn't connected (state: $($tsStatus.BackendState)). Sign in first." }
$dnsName = "$($tsStatus.Self.DNSName)".TrimEnd('.')
if (-not $dnsName) { throw 'Tailscale has no MagicDNS name for this PC. Turn on MagicDNS in the admin console.' }
$publicUrl = "https://$dnsName"

# --- Stop the old version ----------------------------------------------------
$existing = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($existing -and $existing.Status -ne 'Stopped') {
    Write-Host 'Stopping the running service...'
    Stop-Service -Name $serviceName -Force
}
Get-Process -Name 'OhmHelper.Tray' -ErrorAction SilentlyContinue | Stop-Process -Force

# --- Files -------------------------------------------------------------------
New-Item -ItemType Directory -Force -Path $installDir, $dataDir | Out-Null
Copy-Item -Force (Join-Path $PSScriptRoot 'OhmHelper.Service.exe') $serviceExe
Copy-Item -Force (Join-Path $PSScriptRoot 'OhmHelper.Tray.exe') $trayExe
Copy-Item -Force (Join-Path $PSScriptRoot 'uninstall.ps1') (Join-Path $installDir 'uninstall.ps1') -ErrorAction SilentlyContinue

# --- Config (keeps the existing token) ---------------------------------------
$initArgs = @('init', '--public-url', $publicUrl, '--port', "$Port")
if ($DryRun) { $initArgs += '--dry-run' }
& $serviceExe @initArgs
if ($LASTEXITCODE -ne 0) { throw 'Writing the config failed.' }

# Only SYSTEM (the service), Administrators and you (the tray app) may read the token.
$acl = New-Object System.Security.AccessControl.FileSecurity
$acl.SetAccessRuleProtection($true, $false)
$system = New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-18'
$admins = New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-544'
$me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
foreach ($rule in @(
        (New-Object System.Security.AccessControl.FileSystemAccessRule($system, 'FullControl', 'Allow')),
        (New-Object System.Security.AccessControl.FileSystemAccessRule($admins, 'FullControl', 'Allow')),
        (New-Object System.Security.AccessControl.FileSystemAccessRule($me, 'Read', 'Allow')))) {
    $acl.AddAccessRule($rule)
}
Set-Acl -Path $configPath -AclObject $acl

# --- Event log source --------------------------------------------------------
if (-not [System.Diagnostics.EventLog]::SourceExists($eventSource)) {
    [System.Diagnostics.EventLog]::CreateEventSource($eventSource, 'Application')
}

# --- Service -----------------------------------------------------------------
if (-not $existing) {
    New-Service -Name $serviceName -DisplayName 'Ohm Helper' `
        -Description 'Lets the Ohm app shut this PC down safely before it switches the smart plug off.' `
        -BinaryPathName "`"$serviceExe`"" -StartupType Automatic | Out-Null
}
# Restart after 5 s, 5 s, then 30 s if it crashes.
& sc.exe failure $serviceName reset= 86400 actions= restart/5000/restart/5000/restart/30000 | Out-Null
Start-Service -Name $serviceName

# --- Tray icon at login ------------------------------------------------------
Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'Ohm Helper' -Value "`"$trayExe`""
# Start it un-elevated through Explorer.
Start-Process explorer.exe -ArgumentList "`"$trayExe`""

# --- HTTPS on the tailnet ----------------------------------------------------
& $tailscale serve --bg --https=443 "http://127.0.0.1:$Port"
if ($LASTEXITCODE -ne 0) {
    Write-Warning 'tailscale serve failed. Turn on HTTPS certificates in the Tailscale admin console (DNS page), then run this script again.'
}

# --- Done --------------------------------------------------------------------
Write-Host ''
Write-Host 'Ohm Helper is installed.' -ForegroundColor Green
if ($DryRun) { Write-Host 'Dry run is ON: shutdown requests are only logged.' -ForegroundColor Yellow }
Write-Host 'Pair Ohm by double-clicking the tray icon (QR code), or enter these in Ohm -> plug -> PC helper:'
& $serviceExe pairing
