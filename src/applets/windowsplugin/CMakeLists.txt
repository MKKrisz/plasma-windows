ecm_add_qml_module(plasmawindowsplugin URI org.kde.plasma.private.windows GENERATE_PLUGIN_SOURCE)

target_sources(plasmawindowsplugin
    PRIVATE
        audioutil.cpp audioutil.h
        audiodevicemodel.cpp audiodevicemodel.h
        audiosessionmodel.cpp audiosessionmodel.h
        volumecontroller.cpp volumecontroller.h
        batterycontroller.cpp batterycontroller.h
)

target_compile_definitions(plasmawindowsplugin PRIVATE UNICODE _UNICODE NOMINMAX)

target_link_libraries(plasmawindowsplugin
    PRIVATE
        Qt::Core
        Qt::Gui
        Qt::Qml
        ole32
        uuid
        powrprof
        setupapi
        shell32
        shlwapi
        version
)

ecm_finalize_qml_module(plasmawindowsplugin)
