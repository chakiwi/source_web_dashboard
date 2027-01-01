@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
set "PYTHONUTF8=1"
set "PYTHONIOENCODING=utf-8"
set "PYTHONPATH=%~dp0"

if not exist ".venv\Scripts\python.exe" (
    echo [ERROR] Project Python runtime is missing.
    echo Please double-click setup.bat first.
    pause
    exit /b 1
)

if not exist ".env" (
    echo [ERROR] .env configuration is missing.
    echo Please double-click setup.bat first.
    pause
    exit /b 1
)

if not exist "frontend\dist\index.html" (
    echo [ERROR] Frontend build is missing.
    echo Please double-click setup.bat to build the Dashboard.
    pause
    exit /b 1
)

echo Starting Attenda server...
echo Keep this window open while the server is running.
echo Press Ctrl+C to stop the server.
echo.
"%~dp0.venv\Scripts\python.exe" -X utf8 "%~dp0main_windows.py"
set "SERVER_EXIT=%ERRORLEVEL%"

if not "%SERVER_EXIT%"=="0" (
    echo.
    echo [ERROR] Server stopped with exit code %SERVER_EXIT%.
    pause
)

exit /b %SERVER_EXIT%
