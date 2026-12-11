@echo off
setlocal EnableExtensions EnableDelayedExpansion

set "SOURCE_DIR=%~dp0"
if not defined OPENTTD_AI_DEST set "OPENTTD_AI_DEST=D:\OpenTTD\content_download\ai"
set "DEST_DIR=%OPENTTD_AI_DEST%"
set "TAR_PATH=%DEST_DIR%\RevivalAI.tar"
set "LAST_STATE="

title RevivalAI Package Watcher (Press ESC to Exit)

if not exist "%SOURCE_DIR%info.nut" (
    echo [ERROR] info.nut was not found beside build.bat.
    exit /b 1
)
if not exist "%DEST_DIR%" mkdir "%DEST_DIR%"

:LOOP
set "CURR_STATE="
for /f "usebackq delims=" %%S in (`powershell -NoProfile -Command "$root=$env:SOURCE_DIR; Get-ChildItem -LiteralPath $root -Recurse -File | Where-Object { $_.FullName -notmatch '[\\\\/]\.git[\\\\/]' -and $_.Extension -ne '.tar' } | Sort-Object FullName | ForEach-Object { '{0}|{1}|{2}' -f $_.FullName,$_.Length,$_.LastWriteTimeUtc.Ticks }"`) do (
    set "CURR_STATE=!CURR_STATE!%%S;"
)

if not "!CURR_STATE!"=="!LAST_STATE!" (
    cls
    echo ========================================================
    echo   [DETECTED CHANGE] Packaging RevivalAI...
    echo   Time: %TIME%
    echo   Destination: %DEST_DIR%
    echo ========================================================
    if not exist "%DEST_DIR%" mkdir "%DEST_DIR%"
    tar -cf "%TAR_PATH%" --exclude=.git --exclude=.github --exclude=docs --exclude=build.bat --exclude=README.md --exclude=CHANGELOG.md --exclude=tests --exclude=.gitignore -C "%SOURCE_DIR%" .
    if !errorlevel! equ 0 (
        echo.
        echo [SUCCESS] Updated "%TAR_PATH%"
        echo Click 'Reload AI' in OpenTTD to apply changes.
    ) else (
        echo [ERROR] Failed to create tar archive.
    )
    echo.
    echo Watching repository files recursively... Press [ESC] to quit.
    set "LAST_STATE=!CURR_STATE!"
)

powershell -NoProfile -Command "for($i=0;$i -lt 10;$i++){if([Console]::KeyAvailable){$k=[Console]::ReadKey($true);if($k.Key -eq 'Escape'){exit 27}};Start-Sleep -Milliseconds 100}"
if !errorlevel! equ 27 (
    echo.
    echo Exiting RevivalAI Package Watcher...
    exit /b 0
)
goto LOOP
