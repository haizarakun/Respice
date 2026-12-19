# Background watcher. Runs update.ps1 when:
#   - Spotify starts (update backmusic / extensions, re-apply Spicetify if needed)
#   - Spotify is running but has gone back to normal (Spicetify patch removed by a Spotify update)
$ErrorActionPreference = 'Stop'
$Root   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Update = Join-Path $Root 'update.ps1'

$PollSeconds        = 3     # how often to check whether Spotify is running
$PatchCheckSeconds  = 30    # how often to check the patch while Spotify is running
$RetryAfterFailure  = 600   # wait this long before trying again when a repair did not help

# Allow only one watcher at a time
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, 'Global\backmusic-auto-watch', [ref]$createdNew)
if (-not $createdNew) { return }

function Test-SpotifyRunning {
    [bool](Get-Process -Name 'Spotify' -ErrorAction SilentlyContinue)
}

function Test-SpotifyPatched {
    # Same check as update.ps1: a patched Spotify loads spicetifyWrapper.js from Apps\xpui\index.html
    $index = Join-Path $env:APPDATA 'Spotify\Apps\xpui\index.html'
    if (-not (Test-Path $index)) { return $false }
    return [bool](Select-String -Path $index -Pattern 'spicetifyWrapper' -SimpleMatch -Quiet)
}

function Invoke-Update {
    & $Update
    # Spicetify may have restarted Spotify; wait until it is back before resuming detection
    Start-Sleep -Seconds 10
}

$wasRunning     = $false
$lastPatchCheck = [datetime]::MinValue
$nextRepairAt   = [datetime]::MinValue

while ($true) {
    $running = Test-SpotifyRunning

    if ($running -and -not $wasRunning) {
        Start-Sleep -Seconds 5   # let Spotify finish starting (and finish a self-update)
        Invoke-Update
        $lastPatchCheck = Get-Date
    }
    elseif ($running -and ((Get-Date) - $lastPatchCheck).TotalSeconds -ge $PatchCheckSeconds) {
        $lastPatchCheck = Get-Date
        if (-not (Test-SpotifyPatched) -and (Get-Date) -ge $nextRepairAt) {
            Invoke-Update
            # If it is still unpatched, the repair failed; do not retry every 30 seconds
            if (-not (Test-SpotifyPatched)) { $nextRepairAt = (Get-Date).AddSeconds($RetryAfterFailure) }
        }
    }

    $wasRunning = Test-SpotifyRunning
    Start-Sleep -Seconds $PollSeconds
}
