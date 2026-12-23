@echo off
cd /d "%~dp0"
docker info >nul 2>&1
if errorlevel 1 (
  echo Docker Desktop is not running. Open it, wait until it says it is running, then try again.
  pause
  exit /b 1
)
docker compose up -d
if errorlevel 1 (
  echo Something went wrong. Copy the text above and send it to Claude.
  pause
  exit /b 1
)
echo.
echo Front Desk is starting. The first start can take a few minutes.
echo   n8n:             http://localhost:5678
echo   Enquiry form:    http://localhost:8080
echo   Approval inbox:  http://localhost:8080/inbox/
pause
