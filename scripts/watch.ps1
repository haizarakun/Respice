# Background watcher. Event-driven: it sleeps until Windows reports something, so it uses no CPU while idle.
# Runs update.ps1 when:
#   - Spotify starts (update backmusic / extensions, re-apply Spicetify if needed)
#   - Spotify's app files change and Spotify is back to normal (Spicetify patch removed by a Spotify update)
#   - a file is added or changed in the local "extensions" or "apps" folder (installed right away)
$ErrorActionPreference = 'Stop'
$Root   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Update = Join-Path $Root 'update.ps1'
$AppsDir = Join-Path $env:APPDATA 'Spotify\Apps'

$SettleSeconds     = 15    # wait until Spotify has finished writing files / starting
$MinGapSeconds     = 60    # Spotify starts several Spotify.exe processes; handle one launch only once
$RetryAfterFailure = 600   # wait this long before trying again when a repair did not help

# Allow only one watcher at a time
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, 'Global\backmusic-auto-watch', [ref]$createdNew)
if (-not $createdNew) { return }

function Test-SpotifyPatched {
    # Same check as update.ps1: a patched Spotify loads spicetifyWrapper.js from Apps\xpui\index.html
    $index = Join-Path $AppsDir 'xpui\index.html'
    if (-not (Test-Path $index)) { return $false }
    return [bool](Select-String -Path $index -Pattern 'spicetifyWrapper' -SimpleMatch -Quiet)
}

# Spotify launch: WMI tells us when a Spotify.exe process is created
Register-CimIndicationEvent -SourceIdentifier 'SpotifyStarted' -Query (
    "SELECT * FROM __InstanceCreationEvent WITHIN 5 " +
    "WHERE TargetInstance ISA 'Win32_Process' AND TargetInstance.Name = 'Spotify.exe'")

# Spotify update: the file system tells us when files under Spotify\Apps change
$fileWatcher = New-Object System.IO.FileSystemWatcher $AppsDir
$fileWatcher.IncludeSubdirectories = $true
$fileWatcher.NotifyFilter = [IO.NotifyFilters]'FileName, DirectoryName, LastWrite'
foreach ($kind in 'Changed', 'Created', 'Deleted', 'Renamed') {
    Register-ObjectEvent $fileWatcher $kind -SourceIdentifier "SpotifyFiles$kind" | Out-Null
}
$fileWatcher.EnableRaisingEvents = $true

# Drop-in folders: a new or changed extension / custom app is installed right away
$localWatchers = @()
foreach ($folder in 'extensions', 'apps') {
    $path = Join-Path (Split-Path -Parent $Root) $folder
    if (-not (Test-Path $path)) { continue }
    $watcher = New-Object System.IO.FileSystemWatcher $path
    $watcher.IncludeSubdirectories = $true
    foreach ($kind in 'Changed', 'Created', 'Renamed') {
        Register-ObjectEvent $watcher $kind -SourceIdentifier "Local$folder$kind" | Out-Null
    }
    $watcher.EnableRaisingEvents = $true
    $localWatchers += $watcher
}

$lastRun      = [datetime]::MinValue
$nextRepairAt = [datetime]::MinValue

function Clear-PendingEvents {
    Get-Event -ErrorAction SilentlyContinue | Remove-Event -ErrorAction SilentlyContinue
}

while ($true) {
    $event = Wait-Event   # blocks here with no CPU use until something happens
    Clear-PendingEvents
    Start-Sleep -Seconds $SettleSeconds
    Clear-PendingEvents   # a file update or launch fires many events; handle them as one

    $isLaunch  = $event.SourceIdentifier -eq 'SpotifyStarted'
    $isDropIn  = $event.SourceIdentifier -like 'Local*'
    if ($isLaunch -and ((Get-Date) - $lastRun).TotalSeconds -lt $MinGapSeconds) { continue }
    if (-not ($isLaunch -or $isDropIn) -and ((Test-SpotifyPatched) -or (Get-Date) -lt $nextRepairAt)) { continue }

    & $Update
    $lastRun = Get-Date
    if (-not (Test-SpotifyPatched)) { $nextRepairAt = (Get-Date).AddSeconds($RetryAfterFailure) }

    # The repair itself rewrites Spotify's files and restarts Spotify; ignore those events
    Start-Sleep -Seconds $SettleSeconds
    Clear-PendingEvents
}
