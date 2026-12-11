@echo off
setlocal EnableExtensions EnableDelayedExpansion

set "SOURCE_DIR=%~dp0"
if "%SOURCE_DIR:~-1%"=="\" set "SOURCE_DIR=%SOURCE_DIR:~0,-1%"
if not defined OPENTTD_AI_DEST set "OPENTTD_AI_DEST=D:\OpenTTD\content_download\ai"
set "DEST_DIR=%OPENTTD_AI_DEST%"
set "TAR_PATH=%DEST_DIR%\RevivalAI.tar"
set "LAST_STATE="
set "TAR_EXE="
set "GIT_USR_BIN=C:\Program Files\Git\usr\bin"
set "TAR_SOURCE_DIR="
set "TAR_ARCHIVE_PATH="

title RevivalAI Package Watcher (Press ESC to Exit)

if not exist "%SOURCE_DIR%\info.nut" (
    echo [ERROR] info.nut was not found beside build.bat.
    exit /b 1
)

rem Prefer Git for Windows GNU tar.
if exist "C:\Program Files\Git\usr\bin\tar.exe" (
    set "TAR_EXE=C:\Program Files\Git\usr\bin\tar.exe"
)

if not defined TAR_EXE (
    for /f "delims=" %%T in ('where tar.exe 2^>nul') do (
        if not defined TAR_EXE set "TAR_EXE=%%T"
    )
)

if not defined TAR_EXE (
    echo [ERROR] Could not find tar.exe.
    exit /b 1
)

if not exist "%GIT_USR_BIN%\cygpath.exe" (
    echo [ERROR] cygpath.exe was not found in Git for Windows.
    exit /b 1
)

rem Put Git for Windows utilities on PATH so FOR /F can invoke cygpath safely.
set "PATH=%GIT_USR_BIN%;%PATH%"
for /f "delims=" %%P in ('cygpath -u "%SOURCE_DIR%"') do set "TAR_SOURCE_DIR=%%P"
for /f "delims=" %%P in ('cygpath -u "%TAR_PATH%"') do set "TAR_ARCHIVE_PATH=%%P"

if not defined TAR_SOURCE_DIR (
    echo [ERROR] Could not convert the source directory for Git TAR.
    exit /b 1
)
if not defined TAR_ARCHIVE_PATH (
    echo [ERROR] Could not convert the archive destination for Git TAR.
    exit /b 1
)

if not exist "%DEST_DIR%" mkdir "%DEST_DIR%"

:LOOP
set "CURR_STATE="

for /f "usebackq delims=" %%S in (`powershell -NoProfile -Command "$root=$env:SOURCE_DIR; Get-ChildItem -LiteralPath $root -Recurse -File | Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' -and $_.Extension -ne '.tar' } | Sort-Object FullName | ForEach-Object { '{0}|{1}|{2}' -f $_.FullName,$_.Length,$_.LastWriteTimeUtc.Ticks }"`) do (
    set "CURR_STATE=!CURR_STATE!%%S;"
)

if not "!CURR_STATE!"=="!LAST_STATE!" (
    cls
    echo ========================================================
    echo   [DETECTED CHANGE] Packaging RevivalAI...
    echo   Time: %TIME%
    echo   Destination: %DEST_DIR%
    echo   TAR: %TAR_EXE%
    echo ========================================================

    if not exist "%DEST_DIR%" mkdir "%DEST_DIR%"

    "%TAR_EXE%" -cf "%TAR_ARCHIVE_PATH%" --exclude=.git --exclude=.github --exclude=docs --exclude=build.bat --exclude=README.md --exclude=CHANGELOG.md --exclude=tests --exclude=.gitignore --exclude=*.tar -C "%TAR_SOURCE_DIR%" .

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
