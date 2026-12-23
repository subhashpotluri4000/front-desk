@echo off
cd /d "%~dp0"
docker compose exec n8n sh /frontdesk/update-8.sh || goto :fail
docker compose restart n8n web
echo Done. Wait 30 seconds, then open http://localhost:8080/monitor/
pause
exit /b
:fail
echo Something went wrong. Take a photo of this window.
pause
