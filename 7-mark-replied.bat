@echo off
cd /d "%~dp0"
docker compose exec n8n sh /frontdesk/update-3.sh || goto :fail
docker compose restart n8n
echo Done. Wait 30 seconds before using the inbox.
pause
exit /b
:fail
echo Something went wrong. Take a photo of this window.
pause
