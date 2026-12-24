@echo off
chcp 65001 >nul
title Six-agents-go Launcher
set "ROOT=%~dp0"
set "EXE=%ROOT%app\build\windows\x64\runner\Release\six_agents_go.exe"

curl.exe -s --noproxy "*" http://127.0.0.1:18443/health >nul 2>&1
if errorlevel 1 (
  echo Starting Six-agents-go Daemon...
  start "Six-agents-go Daemon" "%ROOT%start-six-daemon.cmd"
  timeout /t 2 /nobreak >nul
)

if exist "%EXE%" (
  start "" "%EXE%"
) else (
  echo Cannot find %EXE%
  pause
)
