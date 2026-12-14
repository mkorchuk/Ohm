#Requires -RunAsAdministrator
<#
.SYNOPSIS
  Removes the Ohm Helper: the service, the tray icon, the tailscale serve rule and the program files.

.PARAMETER RemoveConfig
  Also delete C:\ProgramData\Ohm (the token). Ohm will need pairing again after a reinstall.
#>
param([switch]$RemoveConfig)

$ErrorActionPreference = 'Stop'
$serviceName = 'OhmHelper'
$installDir = Join-Path $env:ProgramFiles 'Ohm Helper'
$dataDir = Join-Path $env:ProgramData 'Ohm'

if (Get-Service -Name $serviceName -ErrorAction SilentlyContinue) {
    Stop-Service -Name $serviceName -Force -ErrorAction SilentlyContinue
    & sc.exe delete $serviceName | Out-Null
}

Get-Process -Name 'OhmHelper.Tray' -ErrorAction SilentlyContinue | Stop-Process -Force
Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'Ohm Helper' -ErrorAction SilentlyContinue

$tailscale = (Get-Command tailscale.exe -ErrorAction SilentlyContinue).Source
if (-not $tailscale) { $tailscale = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe' }
if (Test-Path $tailscale) { & $tailscale serve --https=443 off }

# The script may live in the folder it removes; leave this file if so.
Get-ChildItem -Path $installDir -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -ne $PSCommandPath } |
    Remove-Item -Recurse -Force

if ($RemoveConfig) { Remove-Item -Recurse -Force $dataDir -ErrorAction SilentlyContinue }

Write-Host 'Ohm Helper is removed.' -ForegroundColor Green
if (-not $RemoveConfig) { Write-Host "The token stays in $dataDir. Use -RemoveConfig to delete it." }
