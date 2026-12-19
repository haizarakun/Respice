' Starts watch.ps1 with no window at all.
' (powershell.exe -WindowStyle Hidden still flashes a console window for a moment.)
Dim shell, folder
Set shell  = CreateObject("WScript.Shell")
folder = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)
shell.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -File """ & folder & "\watch.ps1""", 0, False
