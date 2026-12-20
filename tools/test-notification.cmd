@echo off
setlocal
rem test-notification.cmd - check that Plasma's notification server owns
rem org.freedesktop.Notifications on the session bus and send it a test
rem notification. Run while the Plasma session is up. Output goes to
rem notify-test.log in the repository root.
if not defined CRAFT_ROOT set "CRAFT_ROOT=C:\CraftRoot"
call "%~dp0plasma-common.cmd" :pc_setup_env
set "OUT=%~dp0..\notify-test.log"
echo === %date% %time% > "%OUT%"
echo --- owner of org.freedesktop.Notifications >> "%OUT%"
"%CRAFT_BIN%\gdbus.exe" call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus --method org.freedesktop.DBus.GetNameOwner org.freedesktop.Notifications >> "%OUT%" 2>&1
echo --- GetServerInformation >> "%OUT%"
"%CRAFT_BIN%\gdbus.exe" call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications --method org.freedesktop.Notifications.GetServerInformation >> "%OUT%" 2>&1
echo --- Notify >> "%OUT%"
"%CRAFT_BIN%\gdbus.exe" call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications --method org.freedesktop.Notifications.Notify "plasma-test" 0 "dialog-information" "Hello from Plasma" "If you can read this, Plasma notification popups work." "[]" "{}" 8000 >> "%OUT%" 2>&1
echo --- bus names >> "%OUT%"
"%CRAFT_BIN%\qdbus.exe" >> "%OUT%" 2>&1
type "%OUT%"
echo.
echo Done. Results are in %OUT%
