# org.kde.plasma.private.windowsnet - Wi-Fi / network and Bluetooth status
# for the Windows tray items (windows-network, windows-bluetooth).
# Separate from windowsplugin so the two projects can change independently.

find_package(KF6IconThemes REQUIRED)

ecm_add_qml_module(plasmawindowsnetplugin URI org.kde.plasma.private.windowsnet GENERATE_PLUGIN_SOURCE)

target_sources(plasmawindowsnetplugin
    PRIVATE
        iconutil.h
        winrtradio.cpp winrtradio.h
        radiohub.cpp radiohub.h
        networkcontroller.cpp networkcontroller.h
        bluetoothcontroller.cpp bluetoothcontroller.h
)

target_compile_definitions(plasmawindowsnetplugin PRIVATE UNICODE _UNICODE NOMINMAX)

# C++/WinRT (Windows.Devices.Radios / Enumeration) reports errors as
# exceptions, which KDE's compiler settings switch off by default.
kde_target_enable_exceptions(plasmawindowsnetplugin PRIVATE)
if(MSVC)
    # C++/WinRT headers need standard-conforming mode and are large.
    target_compile_options(plasmawindowsnetplugin PRIVATE /permissive- /bigobj)
endif()

target_link_libraries(plasmawindowsnetplugin
    PRIVATE
        Qt::Core
        Qt::Gui
        Qt::Qml
        KF6::CoreAddons
        KF6::IconThemes
        ole32
        uuid
        wlanapi
        iphlpapi
        windowsapp
)

ecm_finalize_qml_module(plasmawindowsnetplugin)
