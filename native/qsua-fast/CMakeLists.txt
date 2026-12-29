cmake_minimum_required(VERSION 3.21)
project(QsuaFast VERSION 1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 REQUIRED COMPONENTS Core Qml Quick)

qt_standard_project_setup(REQUIRES 6.5)

qt_add_qml_module(QsuaFast
    URI QsuaFast
    VERSION 1.0
    PLUGIN_TARGET QsuaFast
    NO_PLUGIN_OPTIONAL
    OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/QsuaFast"
    SOURCES
        FastSpectrum.h
        FastSpectrum.cpp
        FastParticles.h
        FastParticles.cpp
        FastSparkline.h
        FastSparkline.cpp
        FastWallpaperReveal.h
        FastWallpaperReveal.cpp
        FastQrCode.h
        FastQrCode.cpp
        third_party/qrcodegen.hpp
        third_party/qrcodegen.cpp
)

target_link_libraries(QsuaFast PRIVATE
    Qt6::Core
    Qt6::Qml
    Qt6::Quick
)

set_target_properties(QsuaFast PROPERTIES
    BUILD_RPATH "$ORIGIN"
    INSTALL_RPATH "$ORIGIN"
)
