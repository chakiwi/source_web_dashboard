# Attenda — AIoT Attendance System

The server runs on a Windows 11 laptop. The dashboard is published on the Internet through Cloudflare Tunnel; see `HUONG_DAN_CLOUDFLARE.md`.

## Windows 11: first-time setup

The Windows distribution is designed for a clean Windows 11 PC. The user does **not** need to install Python, Node.js, npm, or a virtual-environment tool manually.

1. Extract the entire project folder to a writable location, for example `C:\Attenda`. Do not place it under `C:\Program Files`.
2. Connect the PC to the Internet for the first setup.
3. Double-click `setup.bat` and follow the output. If Windows requests administrator approval to install the Microsoft Visual C++ Runtime prerequisite, approve the UAC prompt.
4. Save the generated administrator password displayed at the end of setup. The credentials and device token are stored in the local `.env` file.
5. Double-click `start.bat`. The server opens the Dashboard at `http://127.0.0.1:8000`; the console also prints the LAN URL for the ESP32.

`setup.bat` uses Windows PowerShell (included with Windows 11) to download project-local runtimes. It downloads a managed CPython 3.13 runtime through `uv`, downloads a portable Node.js 26 LTS archive to build the React Dashboard, creates `.venv`, installs Backend dependencies, initializes/upgrades SQLite without inserting demo data, and builds `frontend/dist`. Python and Node.js are not added to the system PATH or installed system-wide.

The first setup requires Internet access. After a successful setup, starting the server and communicating over the local Wi-Fi/LAN does not require Internet access. Keep the project folder in place after setup because the virtual environment is tied to that folder. If the folder is copied to a different PC or moved to a different path, run `setup.bat` again.

### Windows Firewall / LAN access

The server listens on `0.0.0.0:8000` so the ESP32 can connect over the same private LAN. When Windows Defender Firewall prompts, allow access on **Private networks only**. Do not configure router port forwarding. Internet access goes only through Cloudflare Tunnel.

### Re-running setup

It is safe to run `setup.bat` again. Existing `.env` configuration and SQLite records are preserved; dependency installation and the frontend build are repeated. Back up `database/attendance.db` before manually changing schema or replacing project files.

## Project structure

- `backend/app/main.py` — FastAPI endpoints, device flow, admin endpoints, and WebSocket events.
- `database/` — SQLite schema, migrations, repository functions, and seed utilities.
- `frontend/` — React + TypeScript dashboard.
- `setup.bat` / `setup_windows.ps1` — first-time setup.
- `start.bat` / `main_windows.py` — server launcher.

## Security

Do not upload `.env` or share its contents. Change credentials if it is exposed. The dashboard is public once the tunnel is on, so keep the generated `ADMIN_PASSWORD`, `APP_SECRET` and `DEVICE_TOKEN`.
