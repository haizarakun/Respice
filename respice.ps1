# Respice: keeps Spicetify, backmusic and your add-ons installed, with no manual steps.
#
#   powershell -ExecutionPolicy Bypass -File respice.ps1            first-time setup (does everything)
#   powershell -ExecutionPolicy Bypass -File respice.ps1 -Mode update   check and repair once
#   powershell -ExecutionPolicy Bypass -File respice.ps1 -Mode uninstall   remove Respice completely
#   (-Mode watch is what the hidden background task runs; you never need to start it yourself.)
# setup.bat / uninstall.bat do the same with a double-click.
#
# Run in a normal PowerShell window, not as Administrator.
param(
    [ValidateSet('setup', 'update', 'watch', 'uninstall')]
    [string]$Mode = 'setup',
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$Repo      = 'rolandyangg/backmusic_extension'
$AppName   = 'backmusic'
$TaskName  = 'respice'
$Root      = Split-Path -Parent $MyInvocation.MyCommand.Path
$StateFile = Join-Path $Root 'state.json'
$LogFile   = Join-Path $Root 'respice.log'

# Respice runs from its own protected copy, so deleting or moving the folder you downloaded breaks nothing.
# The folder you set it up from (the "source") is remembered; anything you add or change there is
# copied into the protected copy automatically. Deleting something in the source never deletes it here.
$InstallDir  = Join-Path $env:LOCALAPPDATA 'Spotify\Respice'   # next to Spotify's data; Spotify updates leave it alone
$SourceFile  = Join-Path $InstallDir 'source.txt'
$ProgramFiles = 'respice.ps1', 'respice.js', 'run-hidden.vbs', 'README.md', 'LICENSE'
$UserFiles    = 'extensions.json', 'translations.json'

# What this run did, shown inside Spotify as a notice after the apply (see Write-Notice)
$script:Notice = @{ reapplied = $false; restored = @(); installed = @() }

# ==================== helpers ====================

function Write-Log([string]$Message) {
    $Message = $Message -replace "\e\[[0-9;]*m", ''   # drop console color codes
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message" | Add-Content -Path $LogFile -Encoding UTF8
}

function Get-SpicetifyPath {
    $cmd = Get-Command spicetify -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $default = Join-Path $env:LOCALAPPDATA 'spicetify\spicetify.exe'
    if (Test-Path $default) { return $default }
    return $null
}

function Install-Spicetify {
    Write-Log 'Spicetify not found. Installing...'
    Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/spicetify/cli/main/install.ps1' | Invoke-Expression
    $path = Get-SpicetifyPath
    if (-not $path) { throw 'Spicetify installation failed.' }
    return $path
}

function Get-SpotifyVersion {
    $exe = Join-Path $env:APPDATA 'Spotify\Spotify.exe'
    if (Test-Path $exe) { return (Get-Item $exe).VersionInfo.FileVersion }
    return ''
}

function Invoke-Spicetify([string]$SpicetifyPath, [string[]]$Arguments) {
    # stderr lines must not become terminating errors, so relax the error preference for the native call
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $SpicetifyPath @Arguments 2>&1 | ForEach-Object { ("$_" -replace "\e\[[0-9;]*m", '').Trim() } |
            Where-Object { $_ -and $_ -notmatch '^[-\\|/] ' -and $_ -ne 'System.Management.Automation.RemoteException' } |
            ForEach-Object { Write-Log "spicetify: $_" }
        return $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previous
    }
}

function Test-SpotifyPatched {
    # A patched Spotify loads spicetifyWrapper.js from Apps\xpui\index.html.
    # A Spotify update restores the plain xpui.spa, which removes that line ("normal Spotify").
    $index = Join-Path $env:APPDATA 'Spotify\Apps\xpui\index.html'
    if (-not (Test-Path $index)) { return $false }
    return [bool](Select-String -Path $index -Pattern 'spicetifyWrapper' -SimpleMatch -Quiet)
}

function Get-SpicetifyList([string]$SpicetifyPath, [string]$Key) {
    # Items currently registered in Spicetify's config, e.g. extensions or custom_apps
    return (& $SpicetifyPath config $Key 2>$null | Out-String) -split '[|\s]+' | Where-Object { $_ }
}

function Copy-IfChanged([string]$Source, [string]$Target) {
    # Copies a file only when it is missing or different. Returns $true when it copied.
    if ((Test-Path $Target) -and ((Get-FileHash $Source).Hash -eq (Get-FileHash $Target).Hash)) { return $false }
    New-Item -ItemType Directory -Path (Split-Path -Parent $Target) -Force | Out-Null
    Copy-Item $Source $Target -Force
    return $true
}

function Install-OwnExtension([string]$SpicetifyPath, [string]$UserData) {
    # Installs respice.js with the translation table (translations.json) built in.
    # Returns $true when the installed file or its registration changed.
    $source = Join-Path $Root 'respice.js'
    if (-not (Test-Path $source)) { return $false }

    $table = '{}'
    $tableFile = Join-Path $Root 'translations.json'
    if (Test-Path $tableFile) {
        $raw = Get-Content $tableFile -Raw -Encoding UTF8
        try { $raw | ConvertFrom-Json | Out-Null; $table = $raw.Trim() }
        catch { Write-Log "translations.json is not valid JSON; using the built-in table only" }
    }
    $script = (Get-Content $source -Raw -Encoding UTF8).Replace('/*USER_TRANSLATIONS*/{}', $table)

    $staged = Join-Path ([IO.Path]::GetTempPath()) "respice-$([guid]::NewGuid().ToString('N')).js"
    try {
        [IO.File]::WriteAllText($staged, $script, (New-Object Text.UTF8Encoding $false))
        $changed = Copy-IfChanged $staged (Join-Path $UserData 'Extensions\respice.js')
    }
    finally {
        Remove-Item $staged -Force -ErrorAction SilentlyContinue
    }
    if ($changed) { Write-Log 'Extension installed/updated: respice.js' }
    if ((Get-SpicetifyList $SpicetifyPath 'extensions') -notcontains 'respice.js') {
        Invoke-Spicetify $SpicetifyPath @('config', 'extensions', 'respice.js') | Out-Null
        Write-Log 'Extension registered: respice.js'
        $changed = $true
    }
    return $changed
}

function Sync-Addons([string]$SpicetifyPath, [string]$UserData) {
    # Installs everything placed in the "addons" folder. What it is decides where it goes:
    #   addons\<file>.js                         -> extension
    #   addons\<folder>\ with manifest.json      -> custom app (needs index.js too)
    # Missing, changed or unregistered items are restored. Returns $true when anything changed.
    $addons = Join-Path $Root 'addons'
    if (-not (Test-Path $addons)) { return $false }

    $extensions = Get-SpicetifyList $SpicetifyPath 'extensions'
    $apps       = Get-SpicetifyList $SpicetifyPath 'custom_apps'
    $changed    = $false

    foreach ($file in (Get-ChildItem $addons -Filter '*.js' -File)) {
        if (Copy-IfChanged $file.FullName (Join-Path $UserData "Extensions\$($file.Name)")) {
            Write-Log "Extension installed/updated: $($file.Name) (addons)"
            $script:Notice.installed += $file.BaseName
            $changed = $true
        }
        if ($extensions -notcontains $file.Name) {
            Invoke-Spicetify $SpicetifyPath @('config', 'extensions', $file.Name) | Out-Null
            Write-Log "Extension registered: $($file.Name)"
            $changed = $true
        }
    }

    foreach ($folder in (Get-ChildItem $addons -Directory)) {
        if (-not (Test-Path (Join-Path $folder.FullName 'manifest.json'))) {
            Write-Log "Skipped addons\$($folder.Name): not a custom app (no manifest.json)"
            continue
        }
        if (-not (Test-Path (Join-Path $folder.FullName 'index.js'))) {
            Write-Log "Skipped addons\$($folder.Name): index.js is missing"
            continue
        }
        $targetDir  = Join-Path $UserData "CustomApps\$($folder.Name)"
        $appChanged = $false
        foreach ($file in (Get-ChildItem $folder.FullName -File -Recurse)) {
            $relative = $file.FullName.Substring($folder.FullName.Length + 1)
            if (Copy-IfChanged $file.FullName (Join-Path $targetDir $relative)) { $appChanged = $true }
        }
        if ($apps -notcontains $folder.Name) {
            Invoke-Spicetify $SpicetifyPath @('config', 'custom_apps', $folder.Name) | Out-Null
            Write-Log "Custom app registered: $($folder.Name)"
            $appChanged = $true
        }
        if ($appChanged) {
            Write-Log "Custom app installed/updated: $($folder.Name) (addons)"
            $script:Notice.installed += $folder.Name
            $changed = $true
        }
    }
    return $changed
}

function Sync-RemoteExtensions([string]$SpicetifyPath, [string]$UserData, [hashtable]$Headers) {
    # Downloads every extension listed in extensions.json (name + direct .js URL) into Spicetify's Extensions folder.
    # Returns $true when a file was added or changed, or an extension was not registered yet.
    $listFile = Join-Path $Root 'extensions.json'
    if (-not (Test-Path $listFile)) { return $false }

    $extDir = Join-Path $UserData 'Extensions'
    New-Item -ItemType Directory -Path $extDir -Force | Out-Null
    $registered = Get-SpicetifyList $SpicetifyPath 'extensions'
    $changed = $false

    foreach ($ext in (Get-Content $listFile -Raw | ConvertFrom-Json)) {
        $fileName = "$($ext.name).js"
        $target   = Join-Path $extDir $fileName
        $tmp      = "$target.download"
        try {
            Invoke-WebRequest -UseBasicParsing $ext.url -OutFile $tmp -Headers $Headers
            $isNew = -not (Test-Path $target) -or
                     ((Get-FileHash $tmp).Hash -ne (Get-FileHash $target).Hash)
            if ($isNew) {
                Move-Item $tmp $target -Force
                Write-Log "Extension updated: $fileName"
                $script:Notice.installed += $ext.name
                $changed = $true
            }
        }
        catch {
            Write-Log "Extension download failed: $fileName ($($_.Exception.Message))"
        }
        finally {
            Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        }
        if ((Test-Path $target) -and ($registered -notcontains $fileName)) {
            Invoke-Spicetify $SpicetifyPath @('config', 'extensions', $fileName) | Out-Null
            Write-Log "Extension registered: $fileName"
            $changed = $true
        }
    }
    return $changed
}

function Test-AppRegistered([string]$SpicetifyPath) {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $value = (& $SpicetifyPath config custom_apps 2>$null | Out-String)
        return (($value -split '[|\s]+') -contains $AppName)
    }
    finally {
        $ErrorActionPreference = $previous
    }
}

function Write-Notice([string]$SpicetifyPath, [string]$UserData) {
    # Writes a tiny extension that hands this run's results to respice.js, which shows them
    # as a notice in Spotify once (e.g. "re-applied Spicetify and restored 3 extensions").
    $notice = [ordered]@{
        id        = (Get-Date).ToString('yyyyMMddHHmmss')
        reapplied = $script:Notice.reapplied
        restored  = @($script:Notice.restored | Where-Object { $_ -notlike 'respice*' -and $_ -notlike 'backmusic-auto*' } | Select-Object -Unique)
        installed = @($script:Notice.installed | Select-Object -Unique)
    }
    if (-not ($notice.reapplied -or $notice.restored.Count -or $notice.installed.Count)) { return }

    $json   = $notice | ConvertTo-Json -Compress
    $script = "window.__respiceNotice = $json;"
    $target = Join-Path $UserData 'Extensions\respice-notice.js'
    [IO.File]::WriteAllText($target, $script, (New-Object Text.UTF8Encoding $false))
    if ((Get-SpicetifyList $SpicetifyPath 'extensions') -notcontains 'respice-notice.js') {
        Invoke-Spicetify $SpicetifyPath @('config', 'extensions', 'respice-notice.js') | Out-Null
    }
}

function Restore-RememberedItems([string]$SpicetifyPath, [hashtable]$State) {
    # Re-registers every extension and custom app that was enabled at the last successful apply,
    # so a Spotify update or a reset config never drops what you had. Returns $true when it restored any.
    $restored = $false
    foreach ($key in 'extensions', 'custom_apps') {
        $current = Get-SpicetifyList $SpicetifyPath $key
        foreach ($item in @($State[$key])) {
            if (-not $item -or $current -contains $item) { continue }
            Invoke-Spicetify $SpicetifyPath @('config', $key, $item) | Out-Null
            Write-Log "Restored $key entry: $item"
            $script:Notice.restored += ($item -replace '\.js$', '')
            $restored = $true
        }
    }
    return $restored
}

function Invoke-ApplyWithRepair([string]$SpicetifyPath) {
    # Register, apply, and verify. When apply fails, try the repair commands in order:
    #   backup apply          - after a Spotify update the old backup no longer matches, so take a new one
    #   restore backup apply  - when Spotify is still patched and the backup is valid
    Invoke-Spicetify $SpicetifyPath @('config', 'custom_apps', $AppName) | Out-Null
    $exitCode = Invoke-Spicetify $SpicetifyPath @('apply')
    foreach ($repair in @(@('backup', 'apply'), @('restore', 'backup', 'apply'))) {
        if ($exitCode -eq 0) { break }
        Write-Log "apply failed. Retrying with: spicetify $($repair -join ' ')"
        $exitCode = Invoke-Spicetify $SpicetifyPath $repair
    }
    if ($exitCode -ne 0) { throw "spicetify apply failed (exit $exitCode)." }
    if (-not (Test-AppRegistered $SpicetifyPath)) { throw "$AppName is not registered after apply." }
}

# ==================== protected copy ====================

function Copy-IfNewer([string]$Source, [string]$Target) {
    # Copies when the target is missing or older. Returns $true when it copied.
    if ((Test-Path $Target) -and ((Get-Item $Source).LastWriteTimeUtc -le (Get-Item $Target).LastWriteTimeUtc)) { return $false }
    New-Item -ItemType Directory -Path (Split-Path -Parent $Target) -Force | Out-Null
    Copy-Item $Source $Target -Force
    return $true
}

function Sync-FromSource([string]$SourceDir) {
    # Brings new or changed files from the source folder into the protected copy.
    # Nothing is ever deleted here, so an accidental delete in the source loses nothing.
    if (-not $SourceDir -or -not (Test-Path $SourceDir) -or ($SourceDir -eq $InstallDir)) { return }
    foreach ($name in $ProgramFiles + $UserFiles) {
        $from = Join-Path $SourceDir $name
        if ((Test-Path $from) -and (Copy-IfNewer $from (Join-Path $InstallDir $name))) { Write-Log "Copied from source: $name" }
    }
    $addons = Join-Path $SourceDir 'addons'
    if (Test-Path $addons) {
        foreach ($file in (Get-ChildItem $addons -File -Recurse)) {
            $relative = $file.FullName.Substring($addons.Length + 1)
            if (Copy-IfNewer $file.FullName (Join-Path $InstallDir "addons\$relative")) { Write-Log "Copied from source: addons\$relative" }
        }
    }
}

function Get-SourceDir {
    if (Test-Path $SourceFile) { return (Get-Content $SourceFile -Raw).Trim() }
    return $null
}

# ==================== update: check, install and repair once ====================

# -AllowInstall lets it install Spicetify when missing. The installer asks questions, so only setup
# (an interactive window) passes it; the hidden watcher must never wait for input.
function Invoke-Update([switch]$AllowInstall) {
    try {
        Sync-FromSource (Get-SourceDir)

        $spicetify = Get-SpicetifyPath
        if (-not $spicetify) {
            if (-not $AllowInstall) { throw 'Spicetify not found. Run "respice.ps1" once in a normal PowerShell window.' }
            $spicetify = Install-Spicetify
        }
        if (-not (Get-SpotifyVersion)) {
            throw 'Spotify desktop (non-Store) not found in %APPDATA%\Spotify. The Microsoft Store edition is not supported.'
        }

        # Remembered from the last successful apply: versions, and every enabled extension / custom app
        $state = @{ sha = ''; spotify = ''; extensions = @(); custom_apps = @() }
        if (Test-Path $StateFile) {
            $saved = Get-Content $StateFile -Raw | ConvertFrom-Json
            $state.sha         = [string]$saved.sha
            $state.spotify     = [string]$saved.spotify
            $state.extensions  = @($saved.extensions)
            $state.custom_apps = @($saved.custom_apps)
        }

        # Latest commit of the default branch
        $headers   = @{ 'User-Agent' = 'respice-updater' }
        # Offline or rate-limited: keep the known version, so repairs still run
        try   { $latestSha = (Invoke-RestMethod "https://api.github.com/repos/$Repo/commits/HEAD" -Headers $headers).sha }
        catch { $latestSha = $state.sha; Write-Log "GitHub not reachable; skipped the backmusic update check" }
        if (-not $latestSha) { throw 'GitHub not reachable and backmusic was never installed.' }
        $spotifyVersion = Get-SpotifyVersion

        $userData = (& $spicetify path userdata | Select-Object -First 1).Trim()
        $appDir   = Join-Path $userData "CustomApps\$AppName"
        $appMissing = -not ((Test-Path (Join-Path $appDir 'manifest.json')) -and (Test-Path (Join-Path $appDir 'index.js')))

        $repoChanged    = $latestSha -ne $state.sha
        $spotifyChanged = $spotifyVersion -ne $state.spotify

        # Health check: is Spotify still patched (not back to normal) and the app still registered?
        $patchLost  = -not (Test-SpotifyPatched)
        $unregistered = -not (Test-AppRegistered $spicetify)

        $itemsRestored = Restore-RememberedItems $spicetify $state

        # Run all three (no short-circuit), then combine
        $ownChanged        = Install-OwnExtension $spicetify $userData
        $remoteChanged     = Sync-RemoteExtensions $spicetify $userData $headers
        $addonsChanged     = Sync-Addons $spicetify $userData
        $extensionsChanged = $ownChanged -or $remoteChanged -or $addonsChanged -or $itemsRestored

        if (-not ($Force -or $repoChanged -or $spotifyChanged -or $appMissing -or $patchLost -or $unregistered -or $extensionsChanged)) {
            Write-Log "Up to date and healthy ($($latestSha.Substring(0,7)))."
            return
        }
        Write-Log "Needs apply: force=$Force repo=$repoChanged spotify=$spotifyChanged missing=$appMissing patchLost=$patchLost unregistered=$unregistered extensions=$extensionsChanged"

        # Download and extract the repository snapshot
        if ($Force -or $repoChanged -or $appMissing) {
            $tmp = Join-Path ([IO.Path]::GetTempPath()) "backmusic-$([guid]::NewGuid().ToString('N'))"
            New-Item -ItemType Directory -Path $tmp | Out-Null
            try {
                $zip = Join-Path $tmp 'repo.zip'
                Invoke-WebRequest -UseBasicParsing "https://github.com/$Repo/archive/$latestSha.zip" -OutFile $zip -Headers $headers
                Expand-Archive -Path $zip -DestinationPath $tmp -Force
                $src = Get-ChildItem $tmp -Directory | Select-Object -First 1
                foreach ($file in 'manifest.json', 'index.js') {
                    if (-not (Test-Path (Join-Path $src.FullName $file))) { throw "$file not found in repository." }
                }
                New-Item -ItemType Directory -Path $appDir -Force | Out-Null
                Copy-Item (Join-Path $src.FullName 'manifest.json'), (Join-Path $src.FullName 'index.js') -Destination $appDir -Force
            }
            finally {
                Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
            }
            Write-Log "Deployed $($latestSha.Substring(0,7)) to $appDir"
        }

        # Apply (Spotify is restarted by Spicetify), with a notice of what was done
        $script:Notice.reapplied = $patchLost -or $spotifyChanged
        Write-Notice $spicetify $userData
        Invoke-ApplyWithRepair $spicetify

        @{
            sha         = $latestSha
            spotify     = $spotifyVersion
            extensions  = @(Get-SpicetifyList $spicetify 'extensions')
            custom_apps = @(Get-SpicetifyList $spicetify 'custom_apps')
        } | ConvertTo-Json | Set-Content $StateFile -Encoding UTF8
        Write-Log 'Applied.'
    }
    catch {
        Write-Log "ERROR: $($_.Exception.Message)"
    }
}

# ==================== watch: background task, event-driven ====================

function Start-Watch {
    # Allow only one watcher at a time
    $createdNew = $false
    $mutex = New-Object System.Threading.Mutex($true, 'Global\respice-watch', [ref]$createdNew)
    if (-not $createdNew) { return }

    $AppsDir           = Join-Path $env:APPDATA 'Spotify\Apps'
    $SettleSeconds     = 15    # wait until Spotify has finished writing files / starting
    $MinGapSeconds     = 60    # Spotify starts several Spotify.exe processes; handle one launch only once
    $RetryAfterFailure = 600   # wait this long before trying again when a repair did not help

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

    # Drop-in files: a new or changed add-on, URL list or translation table is installed right away
    $localWatchers = @()
    $watchRoots = @($Root) + @(Get-SourceDir | Where-Object { $_ -and (Test-Path $_) -and $_ -ne $Root })
    foreach ($folder in ($watchRoots | ForEach-Object { (Join-Path $_ 'addons'), $_ })) {
        $path = $folder
        if (-not (Test-Path $path)) { continue }
        $watcher = New-Object System.IO.FileSystemWatcher $path
        $isAddons = (Split-Path -Leaf $folder) -eq 'addons'
        $watcher.IncludeSubdirectories = $isAddons
        if (-not $isAddons) { $watcher.Filter = '*.json' }   # extensions.json, translations.json (not state.json: see below)
        foreach ($kind in 'Changed', 'Created', 'Renamed') {
            Register-ObjectEvent $watcher $kind -SourceIdentifier "Local$($localWatchers.Count)$kind" | Out-Null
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
        $trigger = Wait-Event   # blocks here with no CPU use until something happens
        Clear-PendingEvents
        Start-Sleep -Seconds $SettleSeconds
        Clear-PendingEvents   # a file update or launch fires many events; handle them as one

        $isLaunch  = $trigger.SourceIdentifier -eq 'SpotifyStarted'
        $isDropIn  = ($trigger.SourceIdentifier -like 'Local*') -and
                     ($trigger.SourceEventArgs.Name -notlike 'state.json*')   # our own state file is not an add-on
        if ($isLaunch -and ((Get-Date) - $lastRun).TotalSeconds -lt $MinGapSeconds) { continue }
        if (-not ($isLaunch -or $isDropIn) -and ((Test-SpotifyPatched) -or (Get-Date) -lt $nextRepairAt)) { continue }

        Invoke-Update
        $lastRun = Get-Date
        if (-not (Test-SpotifyPatched)) { $nextRepairAt = (Get-Date).AddSeconds($RetryAfterFailure) }

        # The repair itself rewrites Spotify's files and restarts Spotify; ignore those events
        Start-Sleep -Seconds $SettleSeconds
        Clear-PendingEvents
    }
}

# ==================== setup: first run ====================

function Remove-OldVersion([string]$SpicetifyPath) {
    # Cleans up what the previous name (backmusic-auto) installed: its logon task and its extension files
    Unregister-ScheduledTask -TaskName 'backmusic-auto' -Confirm:$false -ErrorAction SilentlyContinue
    $userData = (& $SpicetifyPath path userdata | Select-Object -First 1).Trim()
    foreach ($old in 'backmusic-auto.js', 'backmusic-auto-notice.js') {
        if ((Get-SpicetifyList $SpicetifyPath 'extensions') -contains $old) {
            Invoke-Spicetify $SpicetifyPath @('config', 'extensions', "$old-") | Out-Null
            Write-Log "Removed old extension: $old"
        }
        Remove-Item (Join-Path $userData "Extensions\$old") -Force -ErrorAction SilentlyContinue
    }
}

function Stop-Watcher {
    # Stops a running background watcher (current or older name)
    Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
        Where-Object { $_.CommandLine -match 'watch' -and $_.CommandLine -match 'respice|backmusic-auto|watch\.ps1' -and $_.ProcessId -ne $PID } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal $identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Uninstall-Respice {
    # Removes the task, the watcher, Respice's own extensions, and the protected copy.
    # Spicetify, backmusic and your other extensions are left as they are.
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Stop-Watcher

    $spicetify = Get-SpicetifyPath
    if ($spicetify) {
        $userData = (& $spicetify path userdata | Select-Object -First 1).Trim()
        foreach ($own in 'respice.js', 'respice-notice.js') {
            if ((Get-SpicetifyList $spicetify 'extensions') -contains $own) {
                Invoke-Spicetify $spicetify @('config', 'extensions', "$own-") | Out-Null
            }
            Remove-Item (Join-Path $userData "Extensions\$own") -Force -ErrorAction SilentlyContinue
        }
        Invoke-Spicetify $spicetify @('apply') | Out-Null
    }

    # The running script may live inside the protected copy; delete it after this process exits
    if (Test-Path $InstallDir) {
        Start-Process cmd.exe -WindowStyle Hidden -ArgumentList "/c timeout /t 3 >nul & rmdir /s /q `"$InstallDir`""
    }
    Write-Host 'Respice was removed. Spicetify, backmusic and your other extensions were left as they are.'
}

function Register-WatchTask {
    # Logon task that starts the watcher with no window (wscript + run-hidden.vbs)
    $launcher = Join-Path $Root 'run-hidden.vbs'
    $action   = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$launcher`""
    $trigger  = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew

    Stop-Watcher

    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName $TaskName
}

if ($Mode -ne 'watch' -and (Test-Administrator)) {
    # Spicetify refuses to run as Administrator, and the task must belong to your own account
    Write-Host 'Please run this in a normal PowerShell window (not "Run as administrator").'
    exit 1
}

switch ($Mode) {
    'uninstall' { Uninstall-Respice }
    'setup' {
        if ($Root -ne $InstallDir) {
            # First copy everything into the protected folder, remember this folder as the source, and continue from there
            New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
            Set-Content -Path $SourceFile -Value $Root -Encoding UTF8
            Sync-FromSource $Root
            & (Join-Path $InstallDir 'respice.ps1') -Mode setup
            return
        }
        $Force = $true
        $spicetifyPath = Get-SpicetifyPath
        if ($spicetifyPath) { Remove-OldVersion $spicetifyPath }
        Invoke-Update -AllowInstall
        Register-WatchTask
        Write-Host "Done. Everything is automatic from now on."
        Write-Host "Respice runs from $InstallDir (safe even if you delete the folder you set it up from)."
        Write-Host "Log: $LogFile"
    }
    'update' { Invoke-Update }
    'watch'  { Start-Watch }
}
