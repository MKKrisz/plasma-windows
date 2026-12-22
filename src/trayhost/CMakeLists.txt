# trayhost - shows Windows notification area icons in Plasma's system tray.
# Built as part of plasma-windows-applets (tools\build-windows-applets.ps1).

find_package(Qt6 6.10 REQUIRED COMPONENTS DBus)

add_executable(trayhost WIN32
    trayhost_main.cpp
    log.h
    windowstrayhost.cpp windowstrayhost.h
    snibridge.cpp snibridge.h
)

target_compile_definitions(trayhost PRIVATE UNICODE _UNICODE NOMINMAX)

target_link_libraries(trayhost
    PRIVATE
        Qt::Core
        Qt::Gui
        Qt::DBus
        user32
        gdi32
        shell32
        ole32
        version
)

install(TARGETS trayhost ${KDE_INSTALL_TARGETS_DEFAULT_ARGS})
