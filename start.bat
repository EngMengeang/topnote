@echo off
rem Double-click to start TopNote on Windows.
cd /d "%~dp0"
set PYTHONUTF8=1
where py >nul 2>nul && (py -3 telenote.py & goto end)
python --version >nul 2>nul && (python telenote.py & goto end)
echo Install Python from python.org first, then double-click this file again.
:end
if errorlevel 1 pause
