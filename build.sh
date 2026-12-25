#!/bin/bash
set -eu
cd "$(dirname "$0")"
out="$1"
mode="${2:-release}"
app="$out/轻帧.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources" "$out/modules20"
cp Info.plist "$app/"
cp -R ui core "$app/Resources/"
bash scorer.sh "$app/Resources/core/score.dylib"
bash metal.sh "$app/Resources/core/metal.dylib"
cp README.md "$app/Resources/"
base="${QF_RUNTIME:-../build/runtime}"
if [ ! -d "$base" ];then
    base="$out/baseline-runtime"
    python3.12 pack.py "$base"
fi
stage=$(mktemp -d "$out/stage.XXXXXX")
python3 slim.py "$base" "$stage/runtime" ../heif12
if [ -e "$app/Resources/runtime" ];then mv "$app/Resources/runtime" "$stage/previous";fi
mv "$stage/runtime" "$app/Resources/"
"$app/Resources/runtime/bin/python3.12" -IB cache_runtime.py
if [ ! -e "$out/AppIcon.icns" ];then
    swiftc -module-cache-path "$out/modules20" Icon.swift -o "$out/iconbuild"
    "$out/iconbuild" "$out/AppIcon.iconset"
fi
cp "$out/AppIcon.icns" "$app/Resources/"
if [ "$mode" == "qa" ];then
    extra=(-D QA Tests.swift)
    plutil -replace CFBundleIdentifier -string local.qingframe.preview "$app/Info.plist"
else
    extra=(-O)
fi
swiftc -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 -module-cache-path "$out/modules20" App.swift Drafts.swift Worker.swift Preflight.swift Bands.swift Framing.swift Model.swift LimitSlider.swift Interface.swift Panels.swift Artwork.swift "${extra[@]}" -o "$app/MacOS/QingFrame"
codesign --force --deep --sign - "$out/轻帧.app"
codesign --verify --deep --strict "$out/轻帧.app"
