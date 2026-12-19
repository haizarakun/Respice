# Installs/updates the backmusic Spicetify custom app from GitHub and applies it when needed.
# Applies when: the repo has a new commit, Spotify itself was updated, or -Force is given.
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
        & $SpicetifyPath @Arguments 2>&1 | ForEach-Object { Write-Log "spicetify: $_" }
        return $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previous
    }
}

function Get-XpuiHash {
    # Spicetify patches this file; Spotify updates overwrite it, so a changed hash means the patch is gone
    $xpui = Join-Path $env:APPDATA 'Spotify\Apps\xpui.spa'
    if (Test-Path $xpui) { return (Get-FileHash $xpui -Algorithm SHA256).Hash }
    return ''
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
    # Register, apply, and verify. Falls back to restore + backup + apply once.
    Invoke-Spicetify $SpicetifyPath @('config', 'custom_apps', $AppName) | Out-Null
    $exitCode = Invoke-Spicetify $SpicetifyPath @('apply')
    if ($exitCode -ne 0) {
        Write-Log 'apply failed. Retrying with restore backup apply...'
        $exitCode = Invoke-Spicetify $SpicetifyPath @('restore', 'backup', 'apply')
        if ($exitCode -ne 0) { throw "spicetify apply failed (exit $exitCode)." }
    }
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

    $state = @{ sha = ''; spotify = ''; xpui = '' }
    if (Test-Path $StateFile) {
        $saved = Get-Content $StateFile -Raw | ConvertFrom-Json
        $state.sha     = [string]$saved.sha
        $state.spotify = [string]$saved.spotify
        $state.xpui    = [string]$saved.xpui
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

    # Health check: is the patch still in place and the app still registered?
    $patchLost  = (Get-XpuiHash) -ne $state.xpui
    $unregistered = -not (Test-AppRegistered $spicetify)

    if (-not ($Force -or $repoChanged -or $spotifyChanged -or $appMissing -or $patchLost -or $unregistered)) {
        Write-Log "Up to date and healthy ($($latestSha.Substring(0,7)))."
        return
    }
    Write-Log "Needs apply: force=$Force repo=$repoChanged spotify=$spotifyChanged missing=$appMissing patchLost=$patchLost unregistered=$unregistered"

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

    @{ sha = $latestSha; spotify = $spotifyVersion; xpui = (Get-XpuiHash) } | ConvertTo-Json | Set-Content $StateFile -Encoding UTF8
    Write-Log 'Applied.'
}
catch {
    Write-Log "ERROR: $($_.Exception.Message)"
}
