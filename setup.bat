@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"

where powershell.exe >nul 2>nul
if errorlevel 1 (
    echo [ERROR] Windows PowerShell was not found.
    echo Windows 11 normally includes Windows PowerShell 5.1.
    pause
    exit /b 1
)

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup_windows.ps1"
set "SETUP_EXIT=%ERRORLEVEL%"

if not "%SETUP_EXIT%"=="0" (
    echo.
    echo [ERROR] Setup did not complete. Read the error above.
    pause
    exit /b %SETUP_EXIT%
)

echo.
echo Setup completed successfully. You can now double-click start.bat.
pause
exit /b 0
