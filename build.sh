#!/bin/bash
# This build produces an ad-hoc signed local application.
set -euo pipefail
cd "$(dirname "$0")"
out="${1:?usage: ./build.sh output-directory [release|qa]}"
mode="${2:-release}"
[[ "$mode" == release || "$mode" == qa ]] || exit 2
python="${QF_PYTHON:-python3.12}"
deps="${QF_DEPS:-.build/deps}"
turbo="${QF_TURBOJPEG:-/opt/libjpeg-turbo/lib/libturbojpeg.dylib}"
echo "3ae6ea46dd3628d2c7001a2b97a56c725769de7f5665748563dfe9b8c8513b51  $turbo" | shasum -a 256 -c - || {
    echo 'Expected the upstream macOS universal libturbojpeg 3.0.4. See README.md.' >&2
    exit 1
}
cache="${QF_MODULE_CACHE:-$out/modules}"
mkdir -p "$out" "$cache"
cache=$(cd "$cache" && pwd -P)
stage=$(mktemp -d "$out/stage.XXXXXX")
app="$stage/轻帧.app/Contents"
r="$app/Resources"
mkdir -p "$app/MacOS" "$r/core"
cp App/Info.plist "$app/"
mkdir "$r/ui"
cp App/ui/logo.svg App/ui/presets.json "$r/ui/"
cp core/*.py core/SSIMULACRA2-LICENSE "$r/core/"
bash CoreNative/scorer.sh "$r/core/score.dylib"
bash CoreNative/heic.sh "$r/core/heic.dylib"
bash CoreNative/metal.sh "$r/core/metal.dylib"
lipo "$turbo" -thin arm64 -output "$r/core/libturbojpeg.dylib"
codesign --force --sign - "$r/core/libturbojpeg.dylib"
cp LICENSE NOTICE README.md CONTRIBUTING.md THIRD_PARTY.md requirements-macos-arm64.lock "$r/"
cp -R Licenses "$r/"
base="${QF_RUNTIME:-$stage/base}"
if [ -z "${QF_RUNTIME:-}" ];then
    "$python" -IB Scripts/pack.py "$base"
fi
"$python" -IB Scripts/slim.py "$base" "$r/runtime" "$deps"
"$r/runtime/bin/python3.12" -IB Scripts/cache_runtime.py
swiftc -module-cache-path "$cache" App/Icon.swift -o "$stage/iconbuild"
"$stage/iconbuild" "$stage/AppIcon.iconset"
cp "$stage/AppIcon.icns" "$r/"
if [ "$mode" == qa ];then
    extra=(-D QA Tests/Tests.swift)
    plutil -replace CFBundleIdentifier -string local.qingframe.preview "$app/Info.plist"
else
    extra=(-O)
fi
swiftc -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 -module-cache-path "$cache" App/App.swift App/Drafts.swift App/Worker.swift App/Preflight.swift App/Bands.swift App/Framing.swift App/Model.swift App/LimitSlider.swift App/Interface.swift App/Panels.swift App/Artwork.swift "${extra[@]}" -o "$app/MacOS/QingFrame"
codesign --force --deep --sign - "$stage/轻帧.app"
"$python" -IB Scripts/inventory.py "$r"
codesign --force --sign - "$stage/轻帧.app"
bash Scripts/check_release.sh "$stage/轻帧.app"
if [ -e "$out/轻帧.app" ];then mv "$out/轻帧.app" "$stage/previous.app";fi
mv "$stage/轻帧.app" "$out/"
