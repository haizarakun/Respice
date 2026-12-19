# One-time setup: installs Spicetify (if missing) + backmusic, then registers the logon task.
# Run (not as Administrator):  powershell -ExecutionPolicy Bypass -File install.ps1
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path

& (Join-Path $Root 'update.ps1') -Force -AllowInstall
& (Join-Path $Root 'register-task.ps1')

Write-Host "Done. Log: $(Join-Path $Root 'update.log')"
