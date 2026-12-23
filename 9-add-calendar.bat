@echo off
cd /d "%~dp0"
docker compose exec n8n sh /frontdesk/add-calendar-slot.sh || goto :fail
echo Done. Now open n8n, Credentials, "Clinic calendar".
pause
exit /b
:fail
echo Something went wrong. Take a photo of this window.
pause
