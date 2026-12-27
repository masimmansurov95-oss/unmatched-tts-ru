@echo off
chcp 65001 >nul
if not exist "%~dp0install.ps1" (
  echo Extract the whole ZIP archive first, then run START.bat again.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
pause
