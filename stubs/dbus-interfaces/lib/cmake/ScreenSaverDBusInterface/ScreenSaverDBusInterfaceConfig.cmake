# plasma-windows stub: kscreenlocker is not built on Windows. Installed by
# tools/craft-overlay.py; the XML file comes from kscreenlocker 6.7.4.
get_filename_component(_ss_dbus_dir "${CMAKE_CURRENT_LIST_DIR}/../../../bin/data/dbus-1/interfaces" ABSOLUTE)
set(SCREENSAVER_DBUS_INTERFACE "${_ss_dbus_dir}/kf6_org.freedesktop.ScreenSaver.xml")
set(ScreenSaverDBusInterface_FOUND TRUE)
