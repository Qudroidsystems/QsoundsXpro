# qsvst3: the VST3 instrument host of QsoundsXpro (Windows and macOS).
#
# A small shared library with a C interface (src/qsvst3.h) that the app loads with dart:ffi.
# It scans the system's VST3 folders, loads instruments, sends them MIDI from the keyboard, mixes
# them to the sound card (miniaudio) and opens their editor windows.
#
# Uses the Steinberg VST3 SDK (MIT licence since 3.8) and miniaudio (public domain / MIT-0).
# Both are fetched from GitHub the first time it is configured.
#
# Windows: built automatically by `flutter build windows` (windows/CMakeLists.txt adds it).
# macOS:   run native/qsvst3/build_mac.sh once (it builds and installs libqsvst3.dylib).
cmake_minimum_required(VERSION 3.25)
project(qsvst3 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
if(APPLE)
  enable_language(OBJCXX)
endif()

include(FetchContent)

# --- VST3 SDK: only the hosting libraries, no examples, no VSTGUI ----------------------------
set(SMTG_ENABLE_VST3_PLUGIN_EXAMPLES OFF CACHE BOOL "" FORCE)
set(SMTG_ENABLE_VST3_HOSTING_EXAMPLES OFF CACHE BOOL "" FORCE)
set(SMTG_ENABLE_VSTGUI_SUPPORT OFF CACHE BOOL "" FORCE)
set(SMTG_RUN_VST_VALIDATOR OFF CACHE BOOL "" FORCE)
set(SMTG_CREATE_PLUGIN_LINK OFF CACHE BOOL "" FORCE)
set(SMTG_ENABLE_AUV2_BUILDS OFF CACHE BOOL "" FORCE)
set(SMTG_DISABLE_CODE_SIGNING ON CACHE BOOL "" FORCE)
FetchContent_Declare(vst3sdk
  GIT_REPOSITORY https://github.com/steinbergmedia/vst3sdk.git
  GIT_TAG v3.8.1_build_84
  GIT_SHALLOW TRUE
  GIT_SUBMODULES base pluginterfaces public.sdk cmake
)
FetchContent_MakeAvailable(vst3sdk)

# --- miniaudio: the sound card ----------------------------------------------------------------
FetchContent_Declare(miniaudio
  GIT_REPOSITORY https://github.com/mackron/miniaudio.git
  GIT_TAG 0.11.26
  GIT_SHALLOW TRUE
)
FetchContent_GetProperties(miniaudio)
if(NOT miniaudio_POPULATED)
  FetchContent_Populate(miniaudio)
endif()

set(SDK ${vst3sdk_SOURCE_DIR})
set(sources
  src/qsvst3.cpp
  src/qsvst3.h
  src/editor.h
  src/miniaudio_impl.c
  ${SDK}/public.sdk/source/vst/hosting/plugprovider.cpp
)
if(WIN32)
  list(APPEND sources src/editor_win.cpp ${SDK}/public.sdk/source/vst/hosting/module_win32.cpp)
elseif(APPLE)
  list(APPEND sources src/editor_mac.mm ${SDK}/public.sdk/source/vst/hosting/module_mac.mm)
  set_source_files_properties(src/editor_mac.mm ${SDK}/public.sdk/source/vst/hosting/module_mac.mm PROPERTIES COMPILE_FLAGS "-fobjc-arc")
else()
  list(APPEND sources src/editor_none.cpp ${SDK}/public.sdk/source/vst/hosting/module_linux.cpp)
endif()

add_library(qsvst3 SHARED ${sources})
target_include_directories(qsvst3 PRIVATE ${SDK} ${miniaudio_SOURCE_DIR})
target_compile_definitions(qsvst3 PRIVATE QSVST3_BUILD=1)
target_link_libraries(qsvst3 PRIVATE sdk_hosting)
if(APPLE)
  target_link_libraries(qsvst3 PRIVATE "-framework Cocoa" "-framework CoreFoundation" "-framework CoreAudio" "-framework AudioToolbox")
  set_target_properties(qsvst3 PROPERTIES INSTALL_NAME_DIR "@rpath")
elseif(UNIX)
  target_link_libraries(qsvst3 PRIVATE dl pthread m)
endif()
