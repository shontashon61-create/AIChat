@echo off
cd /d "%~dp0"
python -m pip install -r requirements.txt
if errorlevel 1 exit /b 1
python -m unittest -v test_app
if errorlevel 1 exit /b 1
python build.py
