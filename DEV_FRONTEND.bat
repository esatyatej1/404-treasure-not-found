@echo off
title Cipher Hunt - DEV FRONTEND
cd /d "%~dp0"
echo ==========================================================
echo   CIPHER HUNT  -  DEV FRONTEND
echo   Runs the Flutter app in Chrome against the local backend
echo   (http://localhost:8000). No build, no tunnel.
echo.
echo   In this window:  r = hot reload   R = hot restart   q = quit
echo ==========================================================
echo.

echo [1/2] Checking the backend on port 8000 ...
powershell -NoProfile -Command "try{ Invoke-WebRequest -UseBasicParsing -TimeoutSec 2 http://127.0.0.1:8000/api/health | Out-Null; Write-Host '   Backend is running.' }catch{ Write-Host '   Backend not running - starting it ...'; Start-Process wsl -ArgumentList '-d','Ubuntu-22.04','--cd','~','--','bash','-lc','~/treasure-hunt-2026/backend/run.sh' -WindowStyle Minimized; for($i=0;$i -lt 60;$i++){ try{ Invoke-WebRequest -UseBasicParsing -TimeoutSec 2 http://127.0.0.1:8000/api/health | Out-Null; Write-Host '   Backend is up.'; exit 0 }catch{ Start-Sleep 1 } }; Write-Host '   !! Backend did not answer.' }"

echo [2/2] Starting the app in Chrome (first start takes about a minute) ...
cd frontend
call flutter run -d chrome --web-port 5050
echo.
echo Dev frontend stopped.
pause
