@echo off
chcp 65001 >nul
title Six-agents-go Daemon (127.0.0.1:18443)
echo ==================================================
echo   Six-agents-go Backend Daemon
echo   Listening on: http://127.0.0.1:18443
echo   Data root:    %USERPROFILE%\.six-agents-go
echo   Keep this window open while using Six-agents-go.
echo ==================================================
echo.
set "NODE_EXE=D:\nodejs\node.exe"
if not exist "%NODE_EXE%" set "NODE_EXE=node"
"%NODE_EXE%" "%~dp0runtime\agent-host\bin\six-agents-daemon.js" --host 127.0.0.1 --port 18443
echo.
echo [Six-agents-go Daemon exited with code %ERRORLEVEL%]
pause
