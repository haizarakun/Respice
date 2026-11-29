# Background watcher: every time Spotify starts, run update.ps1 (update backmusic + re-apply Spicetify if needed).
$ErrorActionPreference = 'Stop'
$Root   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Update = Join-Path $Root 'update.ps1'

# Allow only one watcher at a time
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, 'Global\backmusic-auto-watch', [ref]$createdNew)
if (-not $createdNew) { return }

function Test-SpotifyRunning {
    [bool](Get-Process -Name 'Spotify' -ErrorAction SilentlyContinue)
}

$wasRunning = $false
while ($true) {
    $running = Test-SpotifyRunning
    if ($running -and -not $wasRunning) {
        Start-Sleep -Seconds 5   # let Spotify finish starting
        & $Update
        # Spicetify may have restarted Spotify; wait until it is back before resuming detection
        Start-Sleep -Seconds 10
        $running = Test-SpotifyRunning
    }
    $wasRunning = $running
    Start-Sleep -Seconds 3
}
