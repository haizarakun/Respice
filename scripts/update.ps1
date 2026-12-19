# Installs/updates the backmusic Spicetify custom app from GitHub and applies it when needed.
# Applies when: the repo has a new commit, Spotify was updated or is back to normal (unpatched),
# an extension in extensions.json changed, or -Force is given.
# -AllowInstall lets it install Spicetify when missing. The installer asks questions, so only
# pass it from an interactive window (install.ps1); the hidden watcher must never wait for input.
param([switch]$Force, [switch]$AllowInstall)

$ErrorActionPreference = 'Stop'
$Repo      = 'rolandyangg/backmusic_extension'
$AppName   = 'backmusic'
$Root      = Split-Path -Parent $MyInvocation.MyCommand.Path
$StateFile = Join-Path $Root 'state.json'
$LogFile   = Join-Path $Root 'update.log'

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

function Sync-LocalExtensions([string]$SpicetifyPath, [string]$UserData) {
    # Installs extensions that must be placed as files:
    #   - this repository's own backmusic-auto.js
    #   - every .js in the local "extensions" folder (drop a file there to add it)
    # Files that went missing or were unregistered are restored. Returns $true when anything changed.
    $sources = @(Join-Path (Split-Path -Parent $Root) 'backmusic-auto.js')
    $dropIn  = Join-Path (Split-Path -Parent $Root) 'extensions'
    if (Test-Path $dropIn) { $sources += (Get-ChildItem $dropIn -Filter '*.js' -File).FullName }

    $extDir     = Join-Path $UserData 'Extensions'
    $registered = Get-SpicetifyList $SpicetifyPath 'extensions'
    $changed    = $false

    foreach ($source in ($sources | Where-Object { Test-Path $_ })) {
        $fileName = Split-Path -Leaf $source
        if (Copy-IfChanged $source (Join-Path $extDir $fileName)) {
            Write-Log "Extension installed/updated: $fileName (local)"
            $changed = $true
        }
        if ($registered -notcontains $fileName) {
            Invoke-Spicetify $SpicetifyPath @('config', 'extensions', $fileName) | Out-Null
            Write-Log "Extension registered: $fileName"
            $changed = $true
        }
    }
    return $changed
}

function Sync-LocalApps([string]$SpicetifyPath, [string]$UserData) {
    # Installs custom apps placed in the local "apps" folder: apps\<name>\ (with manifest.json and index.js).
    # Missing, changed or unregistered apps are restored. Returns $true when anything changed.
    $dropIn = Join-Path (Split-Path -Parent $Root) 'apps'
    if (-not (Test-Path $dropIn)) { return $false }

    $registered = Get-SpicetifyList $SpicetifyPath 'custom_apps'
    $changed    = $false

    foreach ($app in (Get-ChildItem $dropIn -Directory)) {
        if (-not ((Test-Path (Join-Path $app.FullName 'manifest.json')) -and (Test-Path (Join-Path $app.FullName 'index.js')))) {
            Write-Log "Skipped app $($app.Name): manifest.json and index.js are required"
            continue
        }
        $targetDir  = Join-Path $UserData "CustomApps\$($app.Name)"
        $appChanged = $false
        foreach ($file in (Get-ChildItem $app.FullName -File -Recurse)) {
            $relative = $file.FullName.Substring($app.FullName.Length + 1)
            if (Copy-IfChanged $file.FullName (Join-Path $targetDir $relative)) { $appChanged = $true }
        }
        if ($registered -notcontains $app.Name) {
            Invoke-Spicetify $SpicetifyPath @('config', 'custom_apps', $app.Name) | Out-Null
            Write-Log "Custom app registered: $($app.Name)"
            $appChanged = $true
        }
        if ($appChanged) {
            Write-Log "Custom app synced: $($app.Name) (local)"
            $changed = $true
        }
    }
    return $changed
}

function Sync-Extensions([string]$SpicetifyPath, [string]$UserData, [hashtable]$Headers) {
    # Downloads every extension listed in extensions.json into Spicetify's Extensions folder.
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

try {
    $spicetify = Get-SpicetifyPath
    if (-not $spicetify) {
        if (-not $AllowInstall) { throw 'Spicetify not found. Run scripts\install.ps1 once in a normal PowerShell window.' }
        $spicetify = Install-Spicetify
    }
    if (-not (Get-SpotifyVersion)) {
        throw 'Spotify desktop (non-Store) not found in %APPDATA%\Spotify. The Microsoft Store edition is not supported.'
    }

    $state = @{ sha = ''; spotify = '' }
    if (Test-Path $StateFile) {
        $saved = Get-Content $StateFile -Raw | ConvertFrom-Json
        $state.sha     = [string]$saved.sha
        $state.spotify = [string]$saved.spotify
    }

    # Latest commit of the default branch
    $headers   = @{ 'User-Agent' = 'backmusic-auto-updater' }
    $latestSha = (Invoke-RestMethod "https://api.github.com/repos/$Repo/commits/HEAD" -Headers $headers).sha
    $spotifyVersion = Get-SpotifyVersion

    $userData = (& $spicetify path userdata | Select-Object -First 1).Trim()
    $appDir   = Join-Path $userData "CustomApps\$AppName"
    $appMissing = -not ((Test-Path (Join-Path $appDir 'manifest.json')) -and (Test-Path (Join-Path $appDir 'index.js')))

    $repoChanged    = $latestSha -ne $state.sha
    $spotifyChanged = $spotifyVersion -ne $state.spotify

    # Health check: is Spotify still patched (not back to normal) and the app still registered?
    $patchLost  = -not (Test-SpotifyPatched)
    $unregistered = -not (Test-AppRegistered $spicetify)
    # Run all three (no short-circuit), then combine
    $remoteChanged     = Sync-Extensions $spicetify $userData $headers
    $localChanged      = Sync-LocalExtensions $spicetify $userData
    $appsChanged       = Sync-LocalApps $spicetify $userData
    $extensionsChanged = $remoteChanged -or $localChanged -or $appsChanged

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

    # Apply (Spotify is restarted by Spicetify)
    Invoke-ApplyWithRepair $spicetify

    @{ sha = $latestSha; spotify = $spotifyVersion } | ConvertTo-Json | Set-Content $StateFile -Encoding UTF8
    Write-Log 'Applied.'
}
catch {
    Write-Log "ERROR: $($_.Exception.Message)"
}
