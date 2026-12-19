# One-line uninstaller for Respice.
#   irm https://raw.githubusercontent.com/haizarakun/Respice/main/uninstall.ps1 | iex
& {
    $installed = Join-Path $env:LOCALAPPDATA 'Spotify\Respice\respice.ps1'
    if (Test-Path $installed) {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $installed -Mode uninstall
    }
    else {
        Write-Host 'Respice is not installed.'
    }
}
