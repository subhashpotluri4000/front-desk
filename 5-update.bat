@echo off
cd /d "%~dp0"
docker compose exec n8n sh /frontdesk/update-2.sh
if errorlevel 1 (
  echo Something went wrong. Copy the text above and send it to Claude.
  pause
  exit /b 1
)
docker compose restart n8n
echo Done. Wait 30 seconds, then open http://localhost:5678
pause
