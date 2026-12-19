# Respice: keeps Spicetify and your extensions / custom apps installed, with no manual steps.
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
$TaskName  = 'respice'
$Root      = Split-Path -Parent $MyInvocation.MyCommand.Path
$StateFile = Join-Path $Root 'state.json'
$LogFile   = Join-Path $Root 'respice.log'

# Respice runs from its own protected copy, so deleting or moving the folder you downloaded breaks nothing.
# The folder you set it up from (the "source") is remembered; anything you add or change there is
# copied into the protected copy automatically. Deleting something in the source never deletes it here.
$InstallDir  = Join-Path $env:LOCALAPPDATA 'Spotify\Respice'   # next to Spotify's data; Spotify updates leave it alone
$SourceFile  = Join-Path $InstallDir 'source.txt'
$ProgramFiles = 'respice.ps1', 'respice.js', 'run-hidden.vbs', 'setup.bat', 'uninstall.bat', 'README.md', 'LICENSE'
$UserFiles    = 'extensions.json', 'translations.json', 'settings.json'

# What this run did, shown inside Spotify as a notice after the apply (see Write-Notice)
$script:Notice = @{ reapplied = $false; restored = @(); installed = @(); found = @() }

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

function Get-Settings {
    # settings.json: "auto" or "manual" for each choice. Missing or invalid values mean "auto".
    $settings = @{ extensionUpdates = 'auto'; manualExtensions = 'auto' }
    $file = Join-Path $Root 'settings.json'
    if (Test-Path $file) {
        try {
            $saved = Get-Content $file -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($name in @($settings.Keys)) {
                if (@('auto', 'manual') -contains $saved.$name) { $settings[$name] = $saved.$name }
            }
        }
        catch { Write-Log 'settings.json is not valid JSON; using automatic mode for everything' }
    }
    return $settings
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
    # Installs respice.js with the translation table (translations.json) and settings (settings.json) built in.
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
    $settingsJson = (Get-Settings | ConvertTo-Json -Compress)
    $script = (Get-Content $source -Raw -Encoding UTF8).
        Replace('/*USER_TRANSLATIONS*/{}', $table).
        Replace('/*SETTINGS*/{}', $settingsJson)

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

function Import-ManualExtensions([string]$SpicetifyPath, [string]$UserData) {
    # Finds extensions you put straight into Spicetify's Extensions folder yourself.
    #   "manualExtensions": "auto"   -> enables them and keeps a protected copy in addons\ (restored if deleted)
    #   "manualExtensions": "manual" -> only reports them; you enable them yourself
    # Returns $true when anything changed.
    $extDir = Join-Path $UserData 'Extensions'
    if (-not (Test-Path $extDir)) { return $false }

    $managed = @()
    $listFile = Join-Path $Root 'extensions.json'
    if (Test-Path $listFile) { $managed = @((Get-Content $listFile -Raw | ConvertFrom-Json) | ForEach-Object { "$($_.name).js" }) }
    $addons     = Join-Path $Root 'addons'
    $registered = Get-SpicetifyList $SpicetifyPath 'extensions'
    $changed    = $false

    $automatic = (Get-Settings).manualExtensions -eq 'auto'

    foreach ($file in (Get-ChildItem $extDir -Filter '*.js' -File)) {
        if ($file.Name -like 'respice*' -or $managed -contains $file.Name) { continue }
        if (-not $automatic) {
            if (($registered -notcontains $file.Name) -and -not (Test-Path (Join-Path $addons $file.Name))) {
                Write-Log "Found extension not enabled (manual mode, left as is): $($file.Name)"
                $script:Notice.found += $file.BaseName
            }
            continue
        }
        $backup = Join-Path $addons $file.Name
        if (-not (Test-Path $backup)) {
            New-Item -ItemType Directory -Path $addons -Force | Out-Null
            Copy-Item $file.FullName $backup
            Write-Log "Adopted manually added extension: $($file.Name)"
            $script:Notice.installed += $file.BaseName
        }
        if ($registered -notcontains $file.Name) {
            Invoke-Spicetify $SpicetifyPath @('config', 'extensions', $file.Name) | Out-Null
            Write-Log "Extension registered: $($file.Name)"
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

function Write-Notice([string]$SpicetifyPath, [string]$UserData) {
    # Writes a tiny extension that hands this run's results to respice.js, which shows them
    # as a notice in Spotify once (e.g. "re-applied Spicetify and restored 3 extensions").
    $notice = [ordered]@{
        id        = (Get-Date).ToString('yyyyMMddHHmmss')
        reapplied = $script:Notice.reapplied
        restored  = @($script:Notice.restored | Where-Object { $_ -notlike 'respice*' } | Select-Object -Unique)
        installed = @($script:Notice.installed | Select-Object -Unique)
        found     = @($script:Notice.found | Select-Object -Unique)
    }
    if (-not ($notice.reapplied -or $notice.restored.Count -or $notice.installed.Count -or $notice.found.Count)) { return }

    $json   = $notice | ConvertTo-Json -Compress
    $script = "window.__respiceNotice = $json;"
    $target = Join-Path $UserData 'Extensions\respice-notice.js'
    [IO.File]::WriteAllText($target, $script, (New-Object Text.UTF8Encoding $false))
    if ((Get-SpicetifyList $SpicetifyPath 'extensions') -notcontains 'respice-notice.js') {
        Invoke-Spicetify $SpicetifyPath @('config', 'extensions', 'respice-notice.js') | Out-Null
    }
}

function Test-ItemExists([string]$SpicetifyPath, [string]$UserData, [string]$Key, [string]$Item) {
    # An extension or custom app exists when its file / folder is in your Spicetify folder
    # or in Spicetify's own install folder (built-in ones such as Marketplace or fullAppDisplay).
    $folder = if ($Key -eq 'extensions') { 'Extensions' } else { 'CustomApps' }
    foreach ($base in $UserData, (Split-Path -Parent $SpicetifyPath)) {
        if (Test-Path (Join-Path $base "$folder\$Item")) { return $true }
    }
    return $false
}

function Restore-RememberedItems([string]$SpicetifyPath, [string]$UserData, [hashtable]$State) {
    # Re-registers every extension and custom app that was enabled at the last successful apply,
    # so a Spotify update or a reset config never drops what you had. Items whose files are gone
    # (you deleted them on purpose) are not brought back, and are unregistered so Spicetify stops
    # reporting "not found". Returns $true when it changed anything.
    $changed = $false
    foreach ($key in 'extensions', 'custom_apps') {
        $current = Get-SpicetifyList $SpicetifyPath $key
        foreach ($item in @($State[$key])) {
            if (-not $item -or $current -contains $item) { continue }
            if (-not (Test-ItemExists $SpicetifyPath $UserData $key $item)) { continue }
            Invoke-Spicetify $SpicetifyPath @('config', $key, $item) | Out-Null
            Write-Log "Restored $key entry: $item"
            $script:Notice.restored += ($item -replace '\.js$', '')
            $changed = $true
        }
        foreach ($item in $current) {
            if ($item -like 'respice*' -or (Test-ItemExists $SpicetifyPath $UserData $key $item)) { continue }
            Invoke-Spicetify $SpicetifyPath @('config', $key, "$item-") | Out-Null
            Write-Log "Unregistered $key entry with no files: $item"
            $changed = $true
        }
    }
    return $changed
}

function Invoke-ApplyWithRepair([string]$SpicetifyPath) {
    # Apply. When apply fails, try the repair commands in order:
    #   backup apply          - after a Spotify update the old backup no longer matches, so take a new one
    #   restore backup apply  - when Spotify is still patched and the backup is valid
    $exitCode = Invoke-Spicetify $SpicetifyPath @('apply')
    foreach ($repair in @(@('backup', 'apply'), @('restore', 'backup', 'apply'))) {
        if ($exitCode -eq 0) { break }
        Write-Log "apply failed. Retrying with: spicetify $($repair -join ' ')"
        $exitCode = Invoke-Spicetify $SpicetifyPath $repair
    }
    if ($exitCode -ne 0) { throw "spicetify apply failed (exit $exitCode)." }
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
        $state = @{ spotify = ''; extensions = @(); custom_apps = @() }
        if (Test-Path $StateFile) {
            $saved = Get-Content $StateFile -Raw | ConvertFrom-Json
            $state.spotify     = [string]$saved.spotify
            $state.extensions  = @($saved.extensions)
            $state.custom_apps = @($saved.custom_apps)
        }

        $headers = @{ 'User-Agent' = 'respice' }
        $spotifyVersion = Get-SpotifyVersion

        $userData = (& $spicetify path userdata | Select-Object -First 1).Trim()
        $spotifyChanged = $spotifyVersion -ne $state.spotify

        # Health check: is Spotify still patched (not back to normal)?
        $patchLost = -not (Test-SpotifyPatched)

        $itemsRestored = Restore-RememberedItems $spicetify $userData $state

        # Run every step (no short-circuit), then combine
        $ownChanged        = Install-OwnExtension $spicetify $userData
        $remoteChanged     = Sync-RemoteExtensions $spicetify $userData $headers
        $manualChanged     = Import-ManualExtensions $spicetify $userData
        $addonsChanged     = Sync-Addons $spicetify $userData
        $extensionsChanged = $ownChanged -or $remoteChanged -or $manualChanged -or $addonsChanged -or $itemsRestored

        if (-not ($Force -or $spotifyChanged -or $patchLost -or $extensionsChanged)) {
            Write-Log "Up to date and healthy."
            return
        }
        Write-Log "Needs apply: force=$Force spotify=$spotifyChanged patchLost=$patchLost extensions=$extensionsChanged"

        # Apply (Spotify is restarted by Spicetify), with a notice of what was done
        $script:Notice.reapplied = $patchLost -or $spotifyChanged
        Write-Notice $spicetify $userData
        Invoke-ApplyWithRepair $spicetify

        @{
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

    function Clear-PendingEvents {
        Get-Event -ErrorAction SilentlyContinue | Remove-Event -ErrorAction SilentlyContinue
    }

    $lastRun      = [datetime]::MinValue
    $nextRepairAt = [datetime]::MinValue

    # Check once right away: after a PC restart, Spotify may have started (or updated itself)
    # before this watcher was running, so no event would ever arrive for that.
    Start-Sleep -Seconds $SettleSeconds
    Invoke-Update
    $lastRun = Get-Date
    Start-Sleep -Seconds $SettleSeconds
    Clear-PendingEvents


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

function Stop-Watcher {
    # Stops a running background watcher
    Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
        Where-Object { $_.CommandLine -match 'watch' -and $_.CommandLine -match 'respice' -and $_.ProcessId -ne $PID } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal $identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Entry in Windows "Settings > Apps > Installed apps", so Respice can be removed like any other app
$UninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Respice'

function Register-UninstallEntry {
    $command = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $InstallDir 'respice.ps1')`" -Mode uninstall"
    New-Item -Path $UninstallKey -Force | Out-Null
    $values = @{
        DisplayName     = 'Respice'
        Publisher       = 'haizarakun'
        DisplayIcon     = Join-Path $env:APPDATA 'Spotify\Spotify.exe'
        InstallLocation = $InstallDir
        UninstallString = $command
        NoModify        = 1
        NoRepair        = 1
    }
    foreach ($name in $values.Keys) {
        $type = if ($values[$name] -is [int]) { 'DWord' } else { 'String' }
        New-ItemProperty -Path $UninstallKey -Name $name -Value $values[$name] -PropertyType $type -Force | Out-Null
    }
}

function Uninstall-Respice {
    # Removes the task, the watcher, Respice's own extensions, and the protected copy.
    # Spicetify and your other extensions are left as they are.
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Stop-Watcher
    Remove-Item $UninstallKey -Recurse -Force -ErrorAction SilentlyContinue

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
    Write-Host 'Respice was removed. Spicetify and your other extensions were left as they are.'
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
        Invoke-Update -AllowInstall
        Register-WatchTask
        Register-UninstallEntry
        Write-Host "Done. Everything is automatic from now on."
        Write-Host "Respice runs from $InstallDir (safe even if you delete the folder you set it up from)."
        Write-Host "Log: $LogFile"
    }
    'update' { Invoke-Update }
    'watch'  { Start-Watch }
}
