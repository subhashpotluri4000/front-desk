@echo off
cd /d "%~dp0"
docker compose stop
echo Front Desk is stopped. Your data is kept.
pause
