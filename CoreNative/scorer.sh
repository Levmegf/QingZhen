#!/bin/bash
set -eu
clang++ -std=c++17 -O3 -ffp-contract=fast -dynamiclib -target arm64-apple-macosx14.0 -install_name @rpath/score.dylib "$(dirname "$0")/scorer.cpp" -o "$1"
