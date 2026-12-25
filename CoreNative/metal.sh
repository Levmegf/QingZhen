#!/bin/bash
set -eu
clang++ -std=c++17 -O3 -fobjc-arc -dynamiclib -target arm64-apple-macosx14.0 -install_name @rpath/metal.dylib -framework Metal -framework Foundation "$(dirname "$0")/metal.mm" -o "$1"
