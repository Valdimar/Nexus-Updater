@echo off
rem Double-click to install or update your addons. Options go after the name, e.g. Nexus-Updater.bat -DryRun
rem Everything is inside one ( ) block: cmd reads the whole block before running it, so the updater can
rem replace this file while it runs (menu choice U) without cmd reading a half-changed file.
(
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Nexus-Updater.ps1" %*
  echo.
  pause
  exit /b
)
