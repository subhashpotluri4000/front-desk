@echo off
cd /d "%~dp0"
docker compose exec n8n sh /frontdesk/add-phase2.sh
if errorlevel 1 goto bad
docker compose restart n8n
echo.
echo Phase 2 added. Wait about 30 seconds, then open http://localhost:5678
pause
exit /b 0
:bad
echo Something went wrong. Copy the text above and send it to Claude.
pause
