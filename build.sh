#!/bin/bash
set -eu
cd "$(dirname "$0")"
out="$1"
mode="${2:-release}"
app="$out/轻帧.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources" "$out/modules19"
cp Info.plist "$app/"
cp -R ui core "$app/Resources/"
bash scorer.sh "$app/Resources/core/score.dylib"
bash metal.sh "$app/Resources/core/metal.dylib"
cp README.md "$app/Resources/"
if [ ! -d "$app/Resources/runtime" ];then
    if [ -d ../build/runtime ];then
        cp -R ../build/runtime "$app/Resources/"
    else
        python3.12 pack.py "$app/Resources/runtime"
    fi
fi
if [ -d ../heif12 ];then
    cp -R ../heif12/. "$app/Resources/runtime/lib/python3.12/site-packages/"
fi
"$app/Resources/runtime/bin/python3.12" -IB cache_runtime.py
if [ ! -e "$out/AppIcon.icns" ];then
    swiftc -module-cache-path "$out/modules19" Icon.swift -o "$out/iconbuild"
    "$out/iconbuild" "$out/AppIcon.iconset"
fi
cp "$out/AppIcon.icns" "$app/Resources/"
if [ "$mode" == "qa" ];then
    extra=(-D QA Tests.swift)
    plutil -replace CFBundleIdentifier -string local.qingframe.preview "$app/Info.plist"
else
    extra=(-O)
fi
swiftc -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 -module-cache-path "$out/modules19" App.swift Bands.swift Framing.swift Model.swift LimitSlider.swift Interface.swift Panels.swift Artwork.swift "${extra[@]}" -o "$app/MacOS/QingFrame"
codesign --force --deep --sign - "$out/轻帧.app"
codesign --verify --deep --strict "$out/轻帧.app"
