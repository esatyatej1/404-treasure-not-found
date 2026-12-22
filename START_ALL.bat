@echo off
title Cipher Hunt - START ALL
cd /d "%~dp0"
echo ==========================================================
echo   CIPHER HUNT  -  EST Treasure Hunt 2026
echo   Starts everything:  backend + app + public tunnel
echo   Public address:  https://treasurehunt.xarvis.online
echo ==========================================================
echo.

echo [1/4] Closing any old copies ...
powershell -NoProfile -Command "Get-CimInstance Win32_Process | Where-Object { ($_.Name -eq 'python.exe' -and $_.CommandLine -match 'share_server\.py') -or ($_.Name -eq 'cloudflared.exe' -and $_.CommandLine -match 'Tressure Hunt 2026.cloudflare_tunnel') } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"
wsl -d Ubuntu-22.04 -- pkill -f "uvicorn app.main:app --host 0.0.0.0 --port 8000" >nul 2>&1
timeout /t 2 /nobreak >nul

echo [2/4] Building the app (takes about a minute) ...
pushd frontend
call flutter build web --dart-define=API_BASE=same-origin
if errorlevel 1 echo    !! Build failed - starting with the last good build.
popd

echo [3/4] Starting backend, app and tunnel ...
start "Cipher Hunt - Backend" /min wsl -d Ubuntu-22.04 --cd ~ -- bash -lc "~/treasure-hunt-2026/backend/run.sh"
powershell -NoProfile -Command "for($i=0;$i -lt 60;$i++){ try{ Invoke-WebRequest -UseBasicParsing -TimeoutSec 2 http://127.0.0.1:8000/api/health | Out-Null; exit 0 }catch{ Start-Sleep 1 } }; Write-Host '   !! Backend did not answer - check the Backend window.'"
start "Cipher Hunt - App" /min python "%~dp0share_server.py" 8081
start "Cipher Hunt - Tunnel" /min "C:\Program Files (x86)\cloudflared\cloudflared.exe" tunnel --config "%~dp0cloudflare_tunnel\config.yml" run
timeout /t 8 /nobreak >nul

echo [4/4] Opening the app ...
start "" https://treasurehunt.xarvis.online
echo.
echo ==========================================================
echo   RUNNING.  Three small windows are open in the taskbar:
echo   Backend, App and Tunnel. Keep them open during the event.
echo.
echo   Teams / phones / QR stickers:  https://treasurehunt.xarvis.online
echo   Organiser key:                 Admin@123#
echo.
echo   To restart: run START_ALL.bat again (it closes old copies).
echo   To stop:    close the three windows.
echo ==========================================================
pause
