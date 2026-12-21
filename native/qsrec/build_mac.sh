#!/bin/bash
# Builds the Record Studio's recording engine for the Mac and puts it where QsoundsXpro looks for it.
# Needs Xcode's command line tools and CMake (brew install cmake). Run once, and again after updates.
set -euo pipefail
cd "$(dirname "$0")"
have="$PWD/../qssynth/build/_deps/miniaudio-src"
args=()
if [ -f "$have/miniaudio.h" ]; then args+=("-DFETCHCONTENT_SOURCE_DIR_MINIAUDIO=$have"); fi
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release ${args[@]+"${args[@]}"}
cmake --build build --config Release -j 8
dest="$HOME/Library/Application Support/QsoundsXpro"
mkdir -p "$dest"
cp build/libqsrec.dylib "$dest/"
echo "Installed $dest/libqsrec.dylib — restart QsoundsXpro; Record Studio then uses it."
