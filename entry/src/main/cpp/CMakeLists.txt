cmake_minimum_required(VERSION 3.20)
project(spektralab_ohos LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

# Locate upstream JamesQiu2005/SpektraLab engine directory
get_filename_component(REPO_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../.." ABSOLUTE)
set(UPSTREAM_ENGINE "${REPO_ROOT}/third_party/SpektraLab/engine")

if(NOT EXISTS "${UPSTREAM_ENGINE}/include/spektralab/spk_engine.h")
    message(FATAL_ERROR "Upstream SpektraLab engine not found at ${UPSTREAM_ENGINE}")
endif()

find_package(Threads REQUIRED)

# 1. Upstream portable C++20 spectral/math core
add_library(spektralab_core STATIC
    "${UPSTREAM_ENGINE}/src/core/blob.cpp"
    "${UPSTREAM_ENGINE}/src/core/cam16.cpp"
    "${UPSTREAM_ENGINE}/src/core/colour.cpp"
    "${UPSTREAM_ENGINE}/src/core/curves.cpp"
    "${UPSTREAM_ENGINE}/src/core/diffusion_psf.cpp"
    "${UPSTREAM_ENGINE}/src/core/digital_intermediate.cpp"
    "${UPSTREAM_ENGINE}/src/core/hanatos.cpp"
    "${UPSTREAM_ENGINE}/src/core/hdr_curves.cpp"
    "${UPSTREAM_ENGINE}/src/core/json.cpp"
    "${UPSTREAM_ENGINE}/src/core/latitude_fit.cpp"
    "${UPSTREAM_ENGINE}/src/core/minilab.cpp"
    "${UPSTREAM_ENGINE}/src/core/negative_hue.cpp"
    "${UPSTREAM_ENGINE}/src/core/numeric.cpp"
    "${UPSTREAM_ENGINE}/src/core/params.cpp"
    "${UPSTREAM_ENGINE}/src/core/print_lut.cpp"
    "${UPSTREAM_ENGINE}/src/core/printing.cpp"
    "${UPSTREAM_ENGINE}/src/core/profile.cpp"
    "${UPSTREAM_ENGINE}/src/core/scan_hdr.cpp"
    "${UPSTREAM_ENGINE}/src/core/setup_cache.cpp"
    "${UPSTREAM_ENGINE}/src/core/spectral.cpp"
)
target_compile_features(spektralab_core PUBLIC cxx_std_20)
target_compile_options(spektralab_core PRIVATE
    -include "${CMAKE_CURRENT_SOURCE_DIR}/include/ohos_jthread_compat.hpp"
)
target_include_directories(spektralab_core PUBLIC
    "${UPSTREAM_ENGINE}/src/core"
)
target_link_libraries(spektralab_core PUBLIC Threads::Threads)
set_target_properties(spektralab_core PROPERTIES POSITION_INDEPENDENT_CODE ON)

# 2. Upstream volk dynamic Vulkan loader (opens libvulkan.so at runtime via dlopen)
add_library(spk_volk STATIC "${UPSTREAM_ENGINE}/third_party/volk/volk.c")
set_target_properties(spk_volk PROPERTIES POSITION_INDEPENDENT_CODE ON LINKER_LANGUAGE C)
target_include_directories(spk_volk PUBLIC
    "${UPSTREAM_ENGINE}/third_party/volk"
    "${CMAKE_SYSROOT}/usr/include"
)
target_link_libraries(spk_volk PUBLIC ${CMAKE_DL_LIBS})

# 3. Upstream SpektraLab C ABI shared library (libspektralab_engine.so)
add_library(spektralab_engine SHARED
    "${UPSTREAM_ENGINE}/src/pipeline/blur.cpp"
    "${UPSTREAM_ENGINE}/src/pipeline/disk_checkpoint.cpp"
    "${UPSTREAM_ENGINE}/src/pipeline/engine.cpp"
    "${UPSTREAM_ENGINE}/src/pipeline/pipeline.cpp"
    "${UPSTREAM_ENGINE}/src/pipeline/scene_latitude.cpp"
    "${UPSTREAM_ENGINE}/src/pipeline/contrast_mask.cpp"
    "${UPSTREAM_ENGINE}/src/pipeline/lens.cpp"
    "${UPSTREAM_ENGINE}/src/pipeline/overscan.cpp"
    "${UPSTREAM_ENGINE}/src/pipeline/edge_raster.cpp"
    "${UPSTREAM_ENGINE}/src/pipeline/scene_layers.cpp"
    "${UPSTREAM_ENGINE}/src/pipeline/windows_unported.cpp"
    "${UPSTREAM_ENGINE}/src/gpu/vulkan_gpu.cpp"
)
target_compile_features(spektralab_engine PUBLIC cxx_std_20)
target_include_directories(spektralab_engine
    PUBLIC
        "${UPSTREAM_ENGINE}/include"
    PRIVATE
        "${UPSTREAM_ENGINE}/src"
        "${UPSTREAM_ENGINE}/third_party/stb"
        "${CMAKE_SYSROOT}/usr/include"
)
target_link_libraries(spektralab_engine
    PUBLIC
        spektralab_core
        spk_volk
        Threads::Threads
        ${CMAKE_DL_LIBS}
)

# 4. Optional pinned LibRaw 0.22.2 static library for 16-bit linear camera RAW/DNG decoding
set(SPEKTRALAB_DEPS_DIR "${REPO_ROOT}/tools/deps" CACHE PATH "External pinned dependencies directory")
set(SPK_OHOS_LIBRAW_TARGET "")
if(EXISTS "${SPEKTRALAB_DEPS_DIR}/LibRaw-0.22.2/libraw/libraw.h")
    include("${UPSTREAM_ENGINE}/cmake/LibRaw.cmake")
    set(SPK_OHOS_LIBRAW_TARGET spk_libraw)
    message(STATUS "SpektraLab Harmony: LibRaw 0.22.2 enabled for 16-bit linear RAW/DNG decoding")
else()
    message(WARNING "SpektraLab Harmony: LibRaw 0.22.2 not found at ${SPEKTRALAB_DEPS_DIR}/LibRaw-0.22.2; run scripts/setup_libraw.ps1")
endif()

# 4.5. V3.0 Clean-Room Self-Developed Optical Engine (liblumen_optics.so — zero upstream SpektraLab deps)
add_subdirectory("${REPO_ROOT}/native/lumen_optics" "${CMAKE_CURRENT_BINARY_DIR}/lumen_optics")

# 5. HarmonyOS thin native I/O, RAW decoder & Display P3 color manager helper (libspk_ohos_io.so)
add_library(spk_ohos_io SHARED
    "${CMAKE_CURRENT_SOURCE_DIR}/src/spk_ohos_io.cpp"
)
target_compile_features(spk_ohos_io PUBLIC cxx_std_20)
if(SPK_OHOS_LIBRAW_TARGET)
    target_compile_definitions(spk_ohos_io PRIVATE SPK_OHOS_HAS_LIBRAW=1)
endif()
target_include_directories(spk_ohos_io
    PUBLIC
        "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE
        "${UPSTREAM_ENGINE}/include"
        "${UPSTREAM_ENGINE}/third_party/stb"
        "${REPO_ROOT}/native/lumen_optics/include"
        "${CMAKE_SYSROOT}/usr/include"
)
target_link_libraries(spk_ohos_io
    PRIVATE
        spektralab_engine
        lumen_optics
        ${SPK_OHOS_LIBRAW_TARGET}
        image_source
        pixelmap
        image_packer
        image_receiver
        ohimage
        native_buffer
        native_color_space_manager
        hilog_ndk.z
        ${CMAKE_DL_LIBS}
)
