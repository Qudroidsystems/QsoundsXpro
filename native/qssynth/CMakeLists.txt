# qssynth: the live synth engine of QsoundsXpro's Keys (Windows, macOS, Linux).
#
# A small shared library with a C interface (src/qssynth.h) that the app loads with dart:ffi.
# Our own DSP (no third-party synth code); miniaudio (public domain / MIT-0) for the sound card,
# fetched from GitHub the first time it is configured. It also decodes audio files for stem
# separation on Windows (src/qsdecode.cpp: qs_decode_file).
#
# Windows: built automatically by `flutter build windows` (windows/CMakeLists.txt adds it).
# macOS:   run native/qssynth/build_mac.sh once (it builds and installs libqssynth.dylib).
# Tests:   cmake --build build --target qssynth_test && ./build/qssynth_test
cmake_minimum_required(VERSION 3.20)
project(qssynth LANGUAGES C CXX)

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

add_library(qssynth SHARED src/qssynth.cpp src/qssynth.h src/qsdecode.cpp src/miniaudio_impl.c)
target_include_directories(qssynth PRIVATE ${miniaudio_SOURCE_DIR})
if(MSVC)
  target_compile_definitions(qssynth PRIVATE _USE_MATH_DEFINES)
  target_compile_options(qssynth PRIVATE /O2 /fp:fast)
else()
  target_compile_options(qssynth PRIVATE -O2 -ffast-math)
endif()
if(APPLE)
  target_link_libraries(qssynth PRIVATE "-framework CoreFoundation" "-framework CoreAudio" "-framework AudioToolbox")
  set_target_properties(qssynth PROPERTIES INSTALL_NAME_DIR "@rpath")
elseif(UNIX)
  target_link_libraries(qssynth PRIVATE dl pthread m)
endif()

add_executable(qssynth_test EXCLUDE_FROM_ALL test/qssynth_test.cpp)
target_include_directories(qssynth_test PRIVATE src)
target_link_libraries(qssynth_test PRIVATE qssynth)
