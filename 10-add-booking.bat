@echo off
cd /d "%~dp0"
docker compose exec n8n sh /frontdesk/update-5.sh || goto :fail
docker compose restart n8n
docker compose up -d --force-recreate web
echo Done. Wait 30 seconds, then refresh the inbox page.
pause
exit /b
:fail
echo Something went wrong. Take a photo of this window.
pause
