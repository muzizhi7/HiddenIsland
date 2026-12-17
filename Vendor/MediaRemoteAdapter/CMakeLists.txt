cmake_minimum_required(VERSION 3.15)
project(MediaRemoteAdapter LANGUAGES OBJC)

if(NOT APPLE)
    message(FATAL_ERROR "MediaRemoteAdapter requires macOS")
endif()

set(ADAPTER_SOURCES
    src/adapter/env.m
    src/adapter/get.m
    src/adapter/globals.m
    src/adapter/keys.m
    src/adapter/now_playing.m
    src/adapter/seek.m
    src/adapter/send.m
    src/adapter/stream.m
    src/private/MediaRemote.m
    src/utility/Debounce.m
    src/utility/helpers.m)

add_library(MediaRemoteAdapter SHARED ${ADAPTER_SOURCES})
set_target_properties(
    MediaRemoteAdapter
    PROPERTIES FRAMEWORK TRUE
               FRAMEWORK_VERSION A
               MACOSX_FRAMEWORK_IDENTIFIER "com.vandenbe.MediaRemoteAdapter"
               MACOSX_FRAMEWORK_SHORT_VERSION_STRING "0.1"
               MACOSX_FRAMEWORK_BUNDLE_VERSION "0.1.0"
               MACOSX_FRAMEWORK_BUNDLE_NAME "MediaRemoteAdapter"
               PUBLIC_HEADER "${CMAKE_CURRENT_SOURCE_DIR}/include/MediaRemoteAdapter.h"
               OUTPUT_NAME "MediaRemoteAdapter")

target_include_directories(MediaRemoteAdapter
                           PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/include
                           PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src)
target_compile_options(MediaRemoteAdapter PRIVATE -fobjc-arc -fvisibility=default)
target_link_libraries(MediaRemoteAdapter "-framework Foundation" "-framework AppKit")
find_library(UNIFORM_TYPE_IDENTIFIERS_FRAMEWORK UniformTypeIdentifiers)
if(UNIFORM_TYPE_IDENTIFIERS_FRAMEWORK)
    target_link_libraries(MediaRemoteAdapter ${UNIFORM_TYPE_IDENTIFIERS_FRAMEWORK})
endif()

add_custom_command(
    TARGET MediaRemoteAdapter POST_BUILD
    COMMAND codesign --force --deep --sign - $<TARGET_BUNDLE_DIR:MediaRemoteAdapter>
    COMMENT "Ad-hoc signing MediaRemoteAdapter.framework")
