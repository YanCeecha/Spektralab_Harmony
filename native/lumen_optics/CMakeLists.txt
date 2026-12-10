cmake_minimum_required(VERSION 3.18)
project(lumen_optics LANGUAGES CXX)

add_library(lumen_optics SHARED
    src/lumen_optics.cpp
    src/lumen_vulkan.cpp
)

target_include_directories(lumen_optics
    PUBLIC
        ${CMAKE_CURRENT_SOURCE_DIR}/include
    PRIVATE
        ${CMAKE_SYSROOT}/usr/include
)

target_link_libraries(lumen_optics PRIVATE ${CMAKE_DL_LIBS})

target_compile_features(lumen_optics PRIVATE cxx_std_20)
target_compile_options(lumen_optics PRIVATE
    -O3
    -ffast-math
    -fvisibility=default
    -Wall
    -Wextra
)
