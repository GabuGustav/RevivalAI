@echo off
setlocal EnableDelayedExpansion

set "SOURCE_DIR=D:\OpenTTD\ai"
set "FOLDER_NAME=REVIVALAI"
set "DEST_DIR=D:\OpenTTD\content_download\ai"
set "TAR_NAME=RevivalAI.tar"
set "LAST_STATE="

title Revival AI Live Watcher (Press ESC to Exit)

:LOOP
set "CURR_STATE="
for %%F in ("%SOURCE_DIR%\%FOLDER_NAME%\*.nut") do (
    set "CURR_STATE=!CURR_STATE!%%~nxF:%%~tF;"
)

if not "!CURR_STATE!"=="!LAST_STATE!" (
    cls
    echo ========================================================
    echo   [DETECTED CHANGE] Packaging %FOLDER_NAME%...
    echo   Time: %TIME%
    echo ========================================================
    if not exist "%DEST_DIR%" mkdir "%DEST_DIR%"
    pushd "%SOURCE_DIR%"
    tar -cvf "%DEST_DIR%\%TAR_NAME%" "%FOLDER_NAME%"
    popd
    if !errorlevel! equ 0 (
        echo.
        echo [SUCCESS] Updated %DEST_DIR%\%TAR_NAME%
        echo Click 'Reload AI' in OpenTTD to apply changes.
    ) else (
        echo [ERROR] Failed to create tar archive.
    )
    echo.
    echo Watching for file changes... Press [ESC] at any time to quit.
    set "LAST_STATE=!CURR_STATE!"
)

:: Wait 1 second and check if ESC (ASCII 27) was pressed
powershell -NoProfile -Command "for($i=0;$i -lt 10;$i++){if([Console]::KeyAvailable){$k=[Console]::ReadKey($true);if($k.Key -eq 'Escape'){exit 27}};Start-Sleep -Milliseconds 100}"
if %errorlevel% equ 27 (
    echo.
    echo Exiting Revival AI Watcher...
    exit /b 0
)

goto LOOP
