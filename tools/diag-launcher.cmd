@echo off
setlocal
rem diag-launcher.cmd - collect what Kickoff's app list depends on into
rem %LOCALAPPDATA%\plasma-win-session\launcher-diag (for debugging).
if not defined CRAFT_ROOT set "CRAFT_ROOT=C:\CraftRoot"
call "%~dp0plasma-common.cmd" :pc_setup_env
set "OUT=%LOCALAPPDATA%\plasma-win-session\launcher-diag"
if not exist "%OUT%" mkdir "%OUT%"
copy /y "%TEMP%\plasmashell-debug.log" "%OUT%\" >nul 2>&1
copy /y "%LOCALAPPDATA%\menus\applications.menu" "%OUT%\" >nul 2>&1
dir /s /b "%LOCALAPPDATA%\menus" > "%OUT%\menus-list.txt" 2>&1
dir /b "%LOCALAPPDATA%\applications" > "%OUT%\applications-list.txt" 2>&1
dir /s "%LOCALAPPDATA%\ksycoca6*" > "%OUT%\ksycoca-files.txt" 2>&1
dir /s "%LOCALAPPDATA%\cache\ksycoca6*" >> "%OUT%\ksycoca-files.txt" 2>&1
rem Only the variables that matter for Plasma; a full "set" dump leaks tokens.
set | findstr /i /b "CRAFT_ QT_ KDE XDG_ DBUS_ LOCALAPPDATA= APPDATA= USERPROFILE= Path=" > "%OUT%\env.txt"
copy /y "%LOCALAPPDATA%\plasma-win-session\startmenu-desktops.log" "%OUT%\" >nul 2>&1
set "QT_FORCE_STDERR_LOGGING=1"
set "QT_LOGGING_RULES=kf.service.*=true"
"%CRAFT_BIN%\kbuildsycoca6.exe" --noincremental > "%OUT%\kbuildsycoca.txt" 2>&1
"%CRAFT_BIN%\qtpaths6.exe" --paths GenericConfigLocation > "%OUT%\qtpaths.txt" 2>&1
"%CRAFT_BIN%\qtpaths6.exe" --paths GenericDataLocation >> "%OUT%\qtpaths.txt" 2>&1
"%CRAFT_BIN%\qtpaths6.exe" --paths GenericCacheLocation >> "%OUT%\qtpaths.txt" 2>&1
echo Done. Files are in %OUT%
