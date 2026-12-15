@echo off
REM One-click wrapper: flash_nano.bat COM7 calibration.json "C:\path\to\nano_dispenser_driver_v5.ino"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0flash_nano.ps1" %*
