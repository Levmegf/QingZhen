#!/bin/bash
# Local checks are offline. --distribution requires a previously notarized build.
set -eu
app="$1"
r="$app/Contents/Resources"
codesign --verify --deep --strict "$app"
test -s "$r/runtime/Python-LICENSE.txt"
test -s "$r/ThirdPartyInventory.tsv"
test -s "$r/core/SSIMULACRA2-LICENSE"
for pkg in pillow pillow_heif pyjpegli turbojpeg; do
  test -n "$(find "$r/runtime/Licenses" -maxdepth 1 -name "$pkg-*" -type d -print -quit)"
done
if [[ "${2:-}" == --distribution ]];then
    codesign -dv --verbose=4 "$app" 2>&1 | grep 'Authority=Developer ID Application:'
    xcrun stapler validate "$app"
    spctl --assess --type execute -v "$app"
fi
