@echo off
cd /d "%~dp0"
docker compose exec n8n sh /frontdesk/first-setup.sh
if errorlevel 1 echo Something went wrong. Copy the text above and send it to Claude.
pause
