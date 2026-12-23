# plasma-windows-applets - Windows-backed system tray items for Plasma.
#
# KDE's own volume (plasma-pa) and battery (powerdevil) applets need
# PulseAudio / UPower, which Windows does not have. These replacements use
# Core Audio and the Windows power APIs and show up in the system tray
# automatically (X-Plasma-NotificationAreaCategory + EnabledByDefault).
#
#   org.kde.plasma.private.windows   QML module (VolumeController, BatteryController)
#   org.kde.plasma.windows.volume     tray applet
#   org.kde.plasma.windows.battery    tray applet
#
# Build and install into CraftRoot with tools\build-windows-applets.ps1.
# (imewin and windowsmenu in this folder are older applets built by
# tools\build-applets.cmd; they are not part of this project.)

cmake_minimum_required(VERSION 3.22)
project(plasma-windows-applets VERSION 1.0 LANGUAGES CXX)

if(NOT WIN32)
    message(FATAL_ERROR "plasma-windows-applets uses Windows APIs and only builds on Windows")
endif()

find_package(ECM 6.0 REQUIRED NO_MODULE)
set(CMAKE_MODULE_PATH ${ECM_MODULE_PATH})

include(KDEInstallDirs)
include(KDECMakeSettings)
include(KDECompilerSettings NO_POLICY_SCOPE)
include(ECMQmlModule)

find_package(Qt6 6.10 REQUIRED COMPONENTS Core Gui Widgets Qml Quick)
# PlasmaConfig.cmake links KF6::ConfigCore publicly but does not look it up
# itself (plasma-workspace always finds KF6Config first), so find it here.
find_package(KF6 REQUIRED COMPONENTS Config CoreAddons I18n Package WindowSystem)
find_package(Plasma REQUIRED)

add_subdirectory(windowsplugin)
add_subdirectory(windows-volume)
add_subdirectory(windows-battery)

# Wi-Fi / network and Bluetooth tray items (own QML module
# org.kde.plasma.private.windowsnet, uses C++/WinRT from the Windows SDK).
add_subdirectory(windowsnetplugin)
add_subdirectory(windows-network)
add_subdirectory(windows-bluetooth)

# trayhost.exe: Windows apps' notification area icons in the system tray.
# build-windows-applets.ps1 copies its sources from src\trayhost to here.
add_subdirectory(trayhost)

# plasma-start.exe: windowless starter of the installed copy, copied from
# src\plasmastart the same way.
add_subdirectory(plasmastart)
