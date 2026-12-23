@echo off
cd /d "%~dp0"
docker compose exec n8n sh /frontdesk/add-phase3.sh
if errorlevel 1 (
  echo Something went wrong. Copy the text above and send it to Claude.
  pause
  exit /b 1
)
docker compose restart n8n
docker compose up -d --force-recreate web
echo Done. Wait 30 seconds, then open http://localhost:8080/inbox/
pause
