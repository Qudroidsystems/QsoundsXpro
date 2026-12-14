#!/bin/bash
# Builds the live synth engine for the Mac and puts it where QsoundsXpro looks for it.
# Needs Xcode's command line tools and CMake (brew install cmake). Run once, and again after updates.
set -euo pipefail
cd "$(dirname "$0")"
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --config Release -j 8
dest="$HOME/Library/Application Support/QsoundsXpro"
mkdir -p "$dest"
cp build/libqssynth.dylib "$dest/"
echo "Installed $dest/libqssynth.dylib — restart QsoundsXpro; synth patches can then use the live engine."
