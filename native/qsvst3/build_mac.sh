#!/bin/bash
# Builds the VST3 host library for the Mac and puts it where QsoundsXpro looks for it.
# Needs Xcode's command line tools and CMake (brew install cmake). Run once, and again after updates.
set -euo pipefail
cd "$(dirname "$0")"
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --config Release -j 8
dest="$HOME/Library/Application Support/QsoundsXpro"
mkdir -p "$dest"
cp build/libqsvst3.dylib "$dest/"
echo "Installed $dest/libqsvst3.dylib — restart QsoundsXpro and scan for plug-ins in Keys."
