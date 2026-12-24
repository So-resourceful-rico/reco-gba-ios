# This defines the `vbam-core-base` target.
# `vbam-core-base` is a collection of utilies and definitions use by the core
# and frontends.

# Generate version_gen.h
string(REGEX REPLACE "([0-9]+)\\.([0-9]+)\\.([0-9]+).*" "\\1,\\2,\\3,0" VBAM_WIN_VERSION "${VBAM_VERSION}")
set(VBAM_GENERATED_VERSION_H ${VBAM_GENERATED_DIR}/core/base/version_gen.h)
add_custom_command(
    OUTPUT
        ${VBAM_GENERATED_VERSION_H}
    COMMAND ${CMAKE_COMMAND}
        -DVBAM_GENERATED_VERSION_H=${VBAM_GENERATED_VERSION_H}
        -DVBAM_VERSION=${VBAM_VERSION}
        -DVBAM_REVISION=${VBAM_REVISION}
        -DVBAM_VERSION_RELEASE=${VBAM_VERSION_RELEASE}
        -DVBAM_WIN_VERSION=${VBAM_WIN_VERSION}
        -P ${CMAKE_CURRENT_SOURCE_DIR}/build-version.cmake
    DEPENDS
        version_gen.h.in
        build-version.cmake
)

add_library(vbam-core-base OBJECT)

# iOS imports a single ROM file (or passes ROM bytes straight to the core),
# so its file utility does not need the fex archive readers and the bzip2 /
# liblzma libraries they pull in.
if(CMAKE_SYSTEM_NAME STREQUAL "iOS")
    set(VBAM_FILE_UTIL_SRC file_util_ios.cpp)
else()
    set(VBAM_FILE_UTIL_SRC file_util_desktop.cpp)
endif()

target_sources(vbam-core-base
    PRIVATE
    file_util_common.cpp
    ${VBAM_FILE_UTIL_SRC}
    image_util.cpp
    internal/file_util_internal.cpp
    internal/file_util_internal.h
    internal/memgzio.c
    internal/memgzio.h
    null_sound_driver.cpp
    patch.cpp
    script_hooks.cpp
    version.cpp

    PUBLIC
    check.h
    array.h
    file_util.h
    image_util.h
    message.h
    null_sound_driver.h
    patch.h
    port.h
    ringbuffer.h
    script_hooks.h
    sizes.h
    sound_driver.h
    system.h
    version.h
    # Generated file.
    ${VBAM_GENERATED_VERSION_H}
)

target_include_directories(vbam-core-base
    PRIVATE ${STB_INCLUDE_DIR}
    PUBLIC ${ZLIB_INCLUDE_DIR}
)

set(VBAM_CORE_BASE_PRIVATE_LIBS stb-image nonstd-lib)
if(NOT CMAKE_SYSTEM_NAME STREQUAL "iOS")
    list(APPEND VBAM_CORE_BASE_PRIVATE_LIBS vbam-fex)
endif()

target_link_libraries(vbam-core-base
    PRIVATE ${VBAM_CORE_BASE_PRIVATE_LIBS}
    PUBLIC ${ZLIB_LIBRARY}
)

if(VBAM_RETRO68_PTHREADS)
    target_link_libraries(vbam-core-base PUBLIC pthreads-retro68::pthread)
endif()

# Accelerometer/gyro support built on SDL, used by the wx and SDL ports. The
# libretro core gets motion state from the frontend instead, so this target is
# skipped (along with the SDL dependency) when neither port is being built.
if(VBAM_NEED_SDL)
    add_library(vbam-sdl-motion STATIC)
    target_sources(vbam-sdl-motion
        PRIVATE
        sdl_motion.cpp

        PUBLIC
        sdl_motion.h
    )
    target_link_libraries(vbam-sdl-motion PUBLIC ${VBAM_SDL_LIBS})
endif()

add_subdirectory(test)
