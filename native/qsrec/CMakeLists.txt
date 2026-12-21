# qsrec: the recording engine of QsoundsXpro's Record Studio (Windows, macOS, Linux).
#
# A small shared library with a C interface (src/qsrec.h) that the app loads with dart:ffi.
# miniaudio (public domain / MIT-0) talks to the sound card; it is fetched from GitHub the first
# time this is configured, unless qssynth already has it.
#
# Windows: built automatically by `flutter build windows` (windows/CMakeLists.txt adds it).
# macOS:   run native/qsrec/build_mac.sh once (it builds and installs libqsrec.dylib).
# Tests:   cmake --build build --target qsrec_test && ./build/qsrec_test
cmake_minimum_required(VERSION 3.20)
project(qsrec LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

include(FetchContent)
FetchContent_Declare(miniaudio
  GIT_REPOSITORY https://github.com/mackron/miniaudio.git
  GIT_TAG 0.11.26
  GIT_SHALLOW TRUE
)
FetchContent_GetProperties(miniaudio)
if(NOT miniaudio_POPULATED)
  FetchContent_Populate(miniaudio)
endif()

find_package(Threads REQUIRED)
add_library(qsrec SHARED src/qsrec.cpp src/qsrec.h src/miniaudio_impl.c)
add_executable(qsrec_test EXCLUDE_FROM_ALL test/qsrec_test.cpp src/miniaudio_impl.c)
foreach(t qsrec qsrec_test)
  target_include_directories(${t} PRIVATE src ${miniaudio_SOURCE_DIR})
  target_link_libraries(${t} PRIVATE Threads::Threads)
  if(MSVC)
    target_compile_definitions(${t} PRIVATE _USE_MATH_DEFINES NOMINMAX _CRT_SECURE_NO_WARNINGS)
    target_compile_options(${t} PRIVATE /O2)
  else()
    target_compile_options(${t} PRIVATE -O2)
  endif()
  if(APPLE)
    target_link_libraries(${t} PRIVATE "-framework CoreFoundation" "-framework CoreAudio" "-framework AudioToolbox")
  elseif(UNIX)
    target_link_libraries(${t} PRIVATE dl m)
  endif()
endforeach()
if(APPLE)
  set_target_properties(qsrec PROPERTIES INSTALL_NAME_DIR "@rpath")
endif()
