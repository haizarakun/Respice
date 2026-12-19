' Starts the background watcher (backmusic-auto.ps1 -Mode watch) with no window at all.
' (powershell.exe -WindowStyle Hidden still flashes a console window for a moment.)
Dim shell, folder
Set shell = CreateObject("WScript.Shell")
folder = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)
shell.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -File """ & folder & "\backmusic-auto.ps1"" -Mode watch", 0, False
