@echo off
rem Launch OneLife. Keep this file in the project folder next to project.godot.
setlocal
set "GODOT=C:\Godot\Godot_v4.7.2-stable_win64_console.exe"

if not exist "%GODOT%" set "GODOT=C:\Godot\Godot_v4.7.2-stable_win64.exe"
if not exist "%GODOT%" goto no_godot
pushd "%~dp0." || goto no_project
if not exist "project.godot" goto missing_project

if not exist ".godot" mkdir ".godot"
if not exist ".godot\global_script_class_cache.cfg" (
    echo Importing OneLife assets for the first run...
    "%GODOT%" --headless --path . --import --log-file ".godot/onelife-import.log"
    if errorlevel 1 goto import_failed
    if not exist ".godot\global_script_class_cache.cfg" goto import_failed
)

if /i "%~1"=="--check" goto check_launch
"%GODOT%" --path . --log-file ".godot/onelife-playtest.log"
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" (
    echo OneLife could not start. Log: "%CD%\.godot\onelife-playtest.log"
    pause
)
goto done

:check_launch
"%GODOT%" --headless --path . --quit --log-file ".godot/onelife-playtest.log"
set "RESULT=%ERRORLEVEL%"
goto done

:import_failed
echo OneLife assets could not be imported. Log: "%CD%\.godot\onelife-import.log"
if /i not "%~1"=="--check" pause
set "RESULT=1"
goto done

:missing_project
popd
goto no_project

:done
popd
exit /b %RESULT%

:no_godot
echo Godot not found: "%GODOT%"
echo Install Godot 4.7.2 into C:\Godot, or edit this file.
pause
exit /b 1

:no_project
echo project.godot not found next to this file.
echo Move this launcher into the game folder.
pause
exit /b 1
