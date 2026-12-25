#!/bin/bash
set -eu
clang++ -std=c++17 -O3 -fobjc-arc -dynamiclib -target arm64-apple-macosx14.0 \
  -install_name @rpath/heic.dylib "$(dirname "$0")/heic.mm" "$(dirname "$0")/hevc.mm" \
  -framework VideoToolbox -framework CoreMedia -framework CoreVideo -framework Foundation -framework ImageIO -framework CoreGraphics -o "$1"
