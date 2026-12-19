@echo off
rem Double-click to remove Respice. Spicetify and your extensions are left as they are.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0respice.ps1" -Mode uninstall
pause
