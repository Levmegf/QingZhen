#!/bin/bash
set -eu
cd "$(dirname "$0")"
out="$1"
mode="${2:-release}"
app="$out/轻帧.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources" "$out/modules20"
cp App/Info.plist "$app/"
cp -R App/ui core "$app/Resources/"
bash CoreNative/scorer.sh "$app/Resources/core/score.dylib"
bash CoreNative/metal.sh "$app/Resources/core/metal.dylib"
cp README.md THIRD_PARTY.md "$app/Resources/"
base="${QF_RUNTIME:-../build/runtime}"
if [ ! -d "$base" ];then
    base="$out/baseline-runtime"
    python3.12 Scripts/pack.py "$base"
fi
stage=$(mktemp -d "$out/stage.XXXXXX")
python3 Scripts/slim.py "$base" "$stage/runtime" ../heif12
if [ -e "$app/Resources/runtime" ];then mv "$app/Resources/runtime" "$stage/previous";fi
mv "$stage/runtime" "$app/Resources/"
"$app/Resources/runtime/bin/python3.12" -IB Scripts/cache_runtime.py
if [ ! -e "$out/AppIcon.icns" ];then
    swiftc -module-cache-path "$out/modules20" App/Icon.swift -o "$out/iconbuild"
    "$out/iconbuild" "$out/AppIcon.iconset"
fi
cp "$out/AppIcon.icns" "$app/Resources/"
if [ "$mode" == "qa" ];then
    extra=(-D QA Tests/Tests.swift)
    plutil -replace CFBundleIdentifier -string local.qingframe.preview "$app/Info.plist"
else
    extra=(-O)
fi
swiftc -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 -module-cache-path "$out/modules20" App/App.swift App/Drafts.swift App/Worker.swift App/Preflight.swift App/Bands.swift App/Framing.swift App/Model.swift App/LimitSlider.swift App/Interface.swift App/Panels.swift App/Artwork.swift "${extra[@]}" -o "$app/MacOS/QingFrame"
codesign --force --deep --sign - "$out/轻帧.app"
python3 Scripts/inventory.py "$app/Resources"
codesign --force --sign - "$out/轻帧.app"
bash Scripts/check_release.sh "$out/轻帧.app"
