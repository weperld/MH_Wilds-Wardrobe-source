@echo off
rem Wardrobe Manager: sync and manage Wardrobe without starting the game.
rem It opens a window that only this PC can see. It does not use the internet.
cd /d "%~dp0"
if not exist "python\pythonw.exe" (
  echo Python was not found in this folder. Please reinstall Wardrobe Runtime with your mod manager.
  pause
  exit /b 1
)
if not exist "wardrobe_manager.py" (
  echo Wardrobe Main is not installed. Please install it with your mod manager.
  pause
  exit /b 1
)
start "" "python\pythonw.exe" -X utf8 "wardrobe_manager.py"
