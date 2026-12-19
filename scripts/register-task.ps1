# Registers a logon task that runs watch.ps1 (hidden, via run-hidden.vbs) and starts it now.
# Run (not as Administrator):  powershell -ExecutionPolicy Bypass -File register-task.ps1
$ErrorActionPreference = 'Stop'
$Root     = Split-Path -Parent $MyInvocation.MyCommand.Path
$TaskName = 'backmusic-auto'
$launcher = Join-Path $Root 'run-hidden.vbs'

# wscript runs the launcher with no window, so nothing flashes on screen at logon or during repairs
$action   = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$launcher`""
$trigger  = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
            -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew

# Stop an older watcher (if any) so the new task's watcher can take over
Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
    Where-Object { $_.CommandLine -like '*watch.ps1*' -and $_.ProcessId -ne $PID } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName $TaskName
Write-Host "Registered '$TaskName'. Log: $(Join-Path $Root 'update.log')"
