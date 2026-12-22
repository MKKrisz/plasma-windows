@echo off
setlocal EnableExtensions
rem ===========================================================================
rem start-plasma-session.cmd - Plasma session bootstrap on Windows (dev box)
rem
rem Starts the session bus, kactivitymanagerd and kded6, then runs
rem plasmashell in the foreground. Also prepares the KDE runtime data on
rem first use (mirror + applications.menu + ksycoca) - see plasma-common.cmd
rem for the shared implementation.
rem
rem Clients must use: DBUS_SESSION_BUS_ADDRESS=tcp:host=127.0.0.1,port=12443
rem (exported by pc_setup_env for everything this script launches).
rem ===========================================================================

if not defined CRAFT_ROOT set "CRAFT_ROOT=C:\CraftRoot"

call "%~dp0plasma-common.cmd" :pc_setup_env
if errorlevel 1 goto :fail

echo Preparing KDE runtime data in %LOCALAPPDATA%...
call "%~dp0plasma-common.cmd" :pc_mirror_data
call "%~dp0plasma-common.cmd" :pc_write_menu

rem Generate .desktop bridges for the Windows Start Menu (native apps in kickoff).
if not exist "%LOCALAPPDATA%\plasma-win-session" mkdir "%LOCALAPPDATA%\plasma-win-session"
powershell -ExecutionPolicy Bypass -File "%~dp0build-startmenu-desktops.ps1" > "%LOCALAPPDATA%\plasma-win-session\startmenu-desktops.log" 2>&1

call "%~dp0plasma-common.cmd" :pc_rebuild_ksycoca

call "%~dp0plasma-common.cmd" :pc_start_bus
if errorlevel 1 goto :fail
rem kactivitymanagerd, kded6 (and trayhost if built) start in the background.
call "%~dp0plasma-common.cmd" :pc_start_services

rem Run plasmashell in the foreground; closing it ends the session.
rem Qt GUI apps on Windows send log output to the debugger, not stderr;
rem force it into the log file so startup problems are visible.
set "QT_FORCE_STDERR_LOGGING=1"
set "QT_LOGGING_RULES=kf.*.debug=false;qt.*.debug=false"
rem Extra rules for debugging, e.g. set PLASMA_LOG_RULES=qt.qpa.mime.debug=true
if defined PLASMA_LOG_RULES set "QT_LOGGING_RULES=%QT_LOGGING_RULES%;%PLASMA_LOG_RULES%"
echo Starting plasmashell...  (logs: %LOCALAPPDATA%\plasma-win-session\plasmashell.log)
if not exist "%LOCALAPPDATA%\plasma-win-session" mkdir "%LOCALAPPDATA%\plasma-win-session"
"%CRAFT_BIN%\plasmashell.exe" > "%LOCALAPPDATA%\plasma-win-session\plasmashell.log" 2>&1
echo plasmashell exited with code %errorlevel%. See %LOCALAPPDATA%\plasma-win-session\plasmashell.log
exit /b %errorlevel%

:fail
echo start-plasma-session: setup failed.
exit /b 1
