@echo off
setlocal
python "%~dp0compile_bridge.py" --port 8765
pause
