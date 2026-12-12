@echo off
setlocal EnableExtensions EnableDelayedExpansion

set "SOURCE_DIR=%~dp0"
if "%SOURCE_DIR:~-1%"=="\" set "SOURCE_DIR=%SOURCE_DIR:~0,-1%"

for %%I in ("%SOURCE_DIR%") do (
    set "PARENT_DIR=%%~dpI"
    set "FOLDER_NAME=%%~nxI"
)
if "%PARENT_DIR:~-1%"=="\" set "PARENT_DIR=%PARENT_DIR:~0,-1%"

if not defined OPENTTD_AI_DEST set "OPENTTD_AI_DEST=D:\OpenTTD\content_download\ai"
set "DEST_DIR=%OPENTTD_AI_DEST%"
set "TAR_PATH=%DEST_DIR%\RevivalAI.tar"
set "LAST_STATE="
set "TAR_EXE="
set "CYGPATH_EXE=C:\Program Files\Git\usr\bin\cygpath.exe"
set "TAR_PARENT_DIR="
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

if not exist "%CYGPATH_EXE%" (
    echo [ERROR] cygpath.exe was not found at "%CYGPATH_EXE%".
    exit /b 1
)

rem Extra outer quotes prevent cmd.exe from stripping quotes around C:\Program Files
for /f "delims=" %%P in ('""%CYGPATH_EXE%" -u "%PARENT_DIR%""') do set "TAR_PARENT_DIR=%%P"
for /f "delims=" %%P in ('""%CYGPATH_EXE%" -u "%TAR_PATH%""') do set "TAR_ARCHIVE_PATH=%%P"

if not defined TAR_PARENT_DIR (
    echo [ERROR] Could not convert the parent directory for Git TAR.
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
    echo   [DETECTED CHANGE] Packaging %FOLDER_NAME%...
    echo   Time: %TIME%
    echo   Destination: %DEST_DIR%
    echo   TAR: %TAR_EXE%
    echo ========================================================

    if not exist "%DEST_DIR%" mkdir "%DEST_DIR%"

    "%TAR_EXE%" -cf "%TAR_ARCHIVE_PATH%" --exclude=.git --exclude=.github --exclude=docs --exclude=build.bat --exclude=README.md --exclude=CHANGELOG.md --exclude=tests --exclude=.gitignore --exclude=*.tar -C "%TAR_PARENT_DIR%" "%FOLDER_NAME%"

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
