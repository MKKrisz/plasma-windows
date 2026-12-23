@echo off
rem ===========================================================================
rem plasma-common.cmd - shared session bootstrap logic (called via call)
rem
rem Provides labels that all session scripts (start-plasma-session.cmd,
rem session-shell.cmd, plasma-shell.cmd, deploy-vm.cmd) use so environment
rem setup, data mirroring, menu generation, dbus and ksycoca handling are
rem implemented exactly once. ASCII only (no localized text) - callers own
rem their own output.
rem
rem Callers must set CRAFT_ROOT before calling (or call :pc_resolve_root).
rem All labels return via exit /b 0 on success.
rem
rem NOTE: no setlocal here - environment changes (PATH, QT_PLUGIN_PATH, ...)
rem must survive back into the caller.
rem
rem Usage from another batch file:
rem   call "%~dp0plasma-common.cmd" :pc_setup_env
rem   call "%~dp0plasma-common.cmd" :pc_mirror_data
rem ===========================================================================

goto %~1 2>nul
goto :eof

rem ---------------------------------------------------------------------------
rem :pc_resolve_root - set CRAFT_ROOT to this script's folder
rem ---------------------------------------------------------------------------
:pc_resolve_root
if "%CRAFT_ROOT%"=="" set "CRAFT_ROOT=%~dp0"
if "%CRAFT_ROOT:~-1%"=="\" set "CRAFT_ROOT=%CRAFT_ROOT:~0,-1%"
set "CRAFT_BIN=%CRAFT_ROOT%\bin"
set "CRAFT_DATA=%CRAFT_ROOT%\bin\data"
exit /b 0

rem ---------------------------------------------------------------------------
rem :pc_setup_env - PATH, Qt plugins, DBus address, software backend
rem ---------------------------------------------------------------------------
:pc_setup_env
call :pc_resolve_root
set "PATH=%CRAFT_BIN%;%PATH%"
set "QT_PLUGIN_PATH=%CRAFT_ROOT%\plugins"
rem A Craft shell sets this too; without it plasmashell finds none of the KDE
rem QML modules ("org.kde.kirigami is not installed") and crashes.
set "QML_IMPORT_PATH=%CRAFT_ROOT%\qml"
rem NOTE: no XDG_* overrides here on purpose. Qt's QStandardPaths on
rem Windows already resolves GenericDataLocation/GenericConfigLocation to
rem %LOCALAPPDATA% (verified with qtpaths6), so KDE data and configs land
rem there without any environment help. Setting XDG_DATA_HOME/XDG_CONFIG_HOME
rem session-wide would re-route every XDG-aware application (opencode, ...)
rem into %LOCALAPPDATA% as well, breaking data locations and making it
rem impossible to switch between explorer and plasma without restarting apps.
set "DBUS_SESSION_BUS_ADDRESS=tcp:host=127.0.0.1,port=12443"
set "QT_QUICK_BACKEND=software"
rem KDE styles (org.kde.desktop controls, Breeze widgets, kdeglobals colors)
rem are set inside plasmashell (plasma-workspace 0009), not here: these env
rem vars leak into every app launched from the shell, and QT_STYLE_OVERRIDE
rem also wins over QT_QUICK_CONTROLS_STYLE, which blanked the shell.
exit /b 0

rem ---------------------------------------------------------------------------
rem :pc_mirror_data - mirror KDE package data to %LOCALAPPDATA%
rem (QStandardPaths on Windows resolves GenericDataLocation to LOCALAPPDATA)
rem ---------------------------------------------------------------------------
:pc_mirror_data
call :pc_resolve_root
for %%S in (plasmoids shells wallpapers layout-templates desktoptheme look-and-feel) do (
    if exist "%CRAFT_DATA%\plasma\%%S" (
        if not exist "%LOCALAPPDATA%\plasma\%%S" mkdir "%LOCALAPPDATA%\plasma\%%S"
        for /d %%D in ("%CRAFT_DATA%\plasma\%%S\*") do (
            xcopy /e /i /y "%%D" "%LOCALAPPDATA%\plasma\%%S\%%~nxD" >nul
        )
    )
)
if not exist "%LOCALAPPDATA%\applications" mkdir "%LOCALAPPDATA%\applications"
copy /y "%CRAFT_DATA%\applications\*.desktop" "%LOCALAPPDATA%\applications\" >nul 2>&1
rem Download definitions ("Get New..."). System Settings finds them in bin\data,
rem but knshandler.exe, which fetches what a global theme depends on, runs from
rem bin\kpackagehandlers and does not look there.
if not exist "%LOCALAPPDATA%\knsrcfiles" mkdir "%LOCALAPPDATA%\knsrcfiles"
copy /y "%CRAFT_DATA%\knsrcfiles\*.knsrc" "%LOCALAPPDATA%\knsrcfiles\" >nul 2>&1
exit /b 0

rem ---------------------------------------------------------------------------
rem :pc_write_menu - write %LOCALAPPDATA%\menus\applications.menu
rem ---------------------------------------------------------------------------
:pc_write_menu
call :pc_resolve_root
if not exist "%LOCALAPPDATA%\menus" mkdir "%LOCALAPPDATA%\menus"
rem No DOCTYPE line: cmd eats the '!' of "<!DOCTYPE" under delayed
rem expansion, producing "<DOCTYPE ..." which kf.service.sycoca rejects
rem ("Expected '=', got '[a-zA-Z]'" at line 1). The DTD is not needed.
rem The user AppDir is relative ("../applications" from the menus folder):
rem cmd writes the OEM code page, so an absolute path with accents (e.g. an
rem accented user name) broke the XML for sycoca ("incorrectly encoded
rem content"). <DefaultAppDirs/> is no help: on Windows it means the Start
rem Menu folder, which holds .lnk files, not .desktop files.
(
    echo ^<Menu^>
    echo   ^<Name^>Applications^</Name^>
    echo   ^<Directory^>applications.directory^</Directory^>
    echo   ^<AppDir^>../applications^</AppDir^>
    echo   ^<AppDir^>%CRAFT_DATA:\=/%/applications^</AppDir^>
    echo   ^<DefaultDirectoryDirs/^>
    echo   ^<DefaultMergeDirs/^>
    echo   ^<Include^>
    echo     ^<All/^>
    echo   ^</Include^>
    echo ^</Menu^>
) > "%LOCALAPPDATA%\menus\applications.menu"
exit /b 0

rem ---------------------------------------------------------------------------
rem :pc_rebuild_ksycoca - rebuild the KService database
rem ---------------------------------------------------------------------------
:pc_rebuild_ksycoca
call :pc_resolve_root
"%CRAFT_BIN%\kbuildsycoca6.exe" --noincremental >nul 2>&1
exit /b 0

rem ---------------------------------------------------------------------------
rem :pc_start_bus - start the session bus if not already listening (port 12443)
rem ---------------------------------------------------------------------------
:pc_start_bus
call :pc_resolve_root
rem A bus left by the installed copy (tools\package) uses the same port, but
rem starts that copy's programs. Stop such leftovers; fail if its desktop runs.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0plasma-processes.ps1" -TakeOver -CopyRoot "%CRAFT_ROOT%"
if errorlevel 1 exit /b 1
set "DBUS_CONF=%~dp0dbus\session-plasma.conf"
powershell -NoProfile -Command "if (Get-NetTCPConnection -LocalPort 12443 -State Listen -ErrorAction SilentlyContinue) { exit 0 } else { exit 1 }"
if errorlevel 1 (
    if exist "%DBUS_CONF%" (
        start "plasma-dbus" "%CRAFT_BIN%\dbus-daemon.exe" --config-file="%DBUS_CONF%" --nofork
    ) else (
        start "plasma-dbus" "%CRAFT_BIN%\dbus-daemon.exe" --session --nofork
    )
    rem Wait until the bus is actually listening. A fixed sleep raced the
    rem daemon's TCP listener initialization at logon, so services started
    rem right after connected nowhere and Qt spawned a second, private
    rem dbus-daemon --session per process.
    powershell -NoProfile -Command "$i = 0; while ($i -lt 50 -and -not (Get-NetTCPConnection -LocalPort 12443 -State Listen -ErrorAction SilentlyContinue)) { Start-Sleep -Milliseconds 200; $i++ }; if (Get-NetTCPConnection -LocalPort 12443 -State Listen -ErrorAction SilentlyContinue) { exit 0 } else { exit 1 }"
    if errorlevel 1 (
        echo ERROR: the D-Bus session bus did not start listening on 127.0.0.1:12443.
        exit /b 1
    )
)
rem The bus reads its .service files only at startup (no directory watch on
rem Windows). A bus that survived a rebuild did not know services installed
rem since, e.g. org.kde.kglobalaccel ("not provided by any .service files").
"%CRAFT_BIN%\gdbus.exe" call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus --method org.freedesktop.DBus.ReloadConfig >nul 2>&1
exit /b 0

rem ---------------------------------------------------------------------------
rem :pc_start_services - kactivitymanagerd + kglobalacceld + kded6 + trayhost
rem + toast mirror + taskbar hider
rem in the background
rem ---------------------------------------------------------------------------
:pc_start_services
call :pc_resolve_root
start "plasma-activitymanager" "%CRAFT_BIN%\kactivitymanagerd.exe"
rem Global shortcuts daemon (Windows keyboard-hook backend, see
rem patches/kglobalacceld). Started before kded6 and plasmashell so their
rem shortcuts register at once; the bus can also start it on demand.
if exist "%CRAFT_BIN%\kglobalacceld.exe" (
    start "plasma-kglobalaccel" "%CRAFT_BIN%\kglobalacceld.exe"
)
start "plasma-kded" "%CRAFT_BIN%\kded6.exe"
rem Windows tray host: shows the notification area icons of Windows apps in
rem the Plasma system tray and passes them on to Explorer (src\trayhost, built
rem by tools\build-windows-applets.ps1). Exits when plasmashell does.
rem Log: %LOCALAPPDATA%\plasma-win-session\trayhost.log
if exist "%CRAFT_BIN%\trayhost.exe" (
    start "plasma-trayhost" "%CRAFT_BIN%\trayhost.exe"
)
rem Windows toast mirror: forwards Windows notifications to the Plasma
rem notification server (tools\toast-mirror.ps1, single instance, survives
rem session restarts). Needs Windows PowerShell 5.1 for WinRT.
if exist "%~dp0toast-mirror.ps1" (
    start "plasma-toast-mirror" /min powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0toast-mirror.ps1"
)
rem Keep the Windows taskbar hidden while plasmashell runs (it slid in
rem under the Plasma panel even on auto-hide); shows it again when
rem plasmashell exits. tools\taskbar-hider.ps1 -Restore brings it back by hand.
if exist "%~dp0taskbar-hider.ps1" (
    start "plasma-taskbar-hider" /min powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0taskbar-hider.ps1"
)
timeout /t 3 /nobreak >nul
exit /b 0
