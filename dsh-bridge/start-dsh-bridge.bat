@echo off
chcp 65001 >nul
title FeiYu DSH Bridge
cd /d "%~dp0"
where node >nul 2>nul
if errorlevel 1 (
  echo [!] Node.js not found. Install Node.js 22.19+ or 24+ from https://nodejs.org then run this again.
  pause
  exit /b 1
)
where dsh >nul 2>nul
if errorlevel 1 (
  echo [!] dsh not found on PATH. Installing DeepSeek Harness: npm i -g @deepseek-ai/dsh
  call npm i -g @deepseek-ai/dsh
)
node bridge.mjs
pause
