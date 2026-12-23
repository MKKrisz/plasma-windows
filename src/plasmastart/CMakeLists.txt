# plasma-start.exe - starts the session script of the installed copy without a
# console window. Plain Win32, no Qt.
# Built as part of plasma-windows-applets (tools\build-windows-applets.ps1).

add_executable(plasma-start WIN32 main.cpp)
target_compile_definitions(plasma-start PRIVATE UNICODE _UNICODE NOMINMAX)
target_link_libraries(plasma-start PRIVATE user32)

install(TARGETS plasma-start ${KDE_INSTALL_TARGETS_DEFAULT_ARGS})
