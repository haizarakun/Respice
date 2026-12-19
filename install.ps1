# One-line installer for Respice. Downloads the latest version and runs the setup.
#   irm https://raw.githubusercontent.com/haizarakun/Respice/main/install.ps1 | iex
# Run in a normal PowerShell window, not as Administrator.
$ErrorActionPreference = 'Stop'
$work = Join-Path ([IO.Path]::GetTempPath()) "respice-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $work | Out-Null
try {
    Write-Host 'Downloading Respice...'
    $zip = Join-Path $work 'respice.zip'
    Invoke-WebRequest -UseBasicParsing 'https://github.com/haizarakun/Respice/archive/refs/heads/main.zip' -OutFile $zip
    Expand-Archive -Path $zip -DestinationPath $work -Force
    $source = Get-ChildItem $work -Directory | Select-Object -First 1

    # respice.ps1 copies itself to %LOCALAPPDATA%\Spotify\Respice and runs from there
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $source.FullName 'respice.ps1')

    # The download was only temporary, so do not keep it as the source folder
    Remove-Item (Join-Path $env:LOCALAPPDATA 'Spotify\Respice\source.txt') -Force -ErrorAction SilentlyContinue
}
finally {
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}
