# plasma-windows stub: KWin is not built on Windows, but plasma-workspace
# generates D-Bus client code from KWin's interface XML. Installed by
# tools/craft-overlay.py; the XML files come from kwin 6.7.4.
get_filename_component(_kwin_dbus_dir "${CMAKE_CURRENT_LIST_DIR}/../../../bin/data/dbus-1/interfaces" ABSOLUTE)
set(KWIN_INTERFACE "${_kwin_dbus_dir}/org.kde.KWin.xml")
set(KWIN_COMPOSITING_INTERFACE "${_kwin_dbus_dir}/org.kde.kwin.Compositing.xml")
set(KWIN_EFFECTS_INTERFACE "${_kwin_dbus_dir}/org.kde.kwin.Effects.xml")
set(KWIN_VIRTUALKEYBOARD_INTERFACE "${_kwin_dbus_dir}/org.kde.kwin.VirtualKeyboard.xml")
set(KWIN_TABLETMODE_INTERFACE "${_kwin_dbus_dir}/org.kde.KWin.TabletModeManager.xml")
set(KWIN_NIGHTLIGHT_INTERFACE "${_kwin_dbus_dir}/org.kde.KWin.NightLight.xml")
set(KWinDBusInterface_FOUND TRUE)
