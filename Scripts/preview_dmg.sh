#!/bin/bash
# Local preview. Public distribution needs the separate Developer ID/notarization check.
set -euo pipefail
app="${1:?provide app path}"
dest="${2:?provide new dmg path}"
[[ "$dest" == *.dmg && ! -e "$dest" ]] || exit 2
bash "$(dirname "$0")/check_release.sh" "$app" --preview
id=$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")
[[ "$id" == local.qingframe.photo.v20 ]] || { echo 'Refusing a QA build' >&2;exit 1; }
ver=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
mkdir -p "$(dirname "$dest")"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto --norsrc "$app" "$stage/轻帧.app"
ln -s /Applications "$stage/Applications"
cat > "$stage/安装说明.txt" <<TXT
轻帧 $ver · 本机预览版
适用 Apple Silicon Mac，macOS 14 及以上。

将「轻帧」拖入 Applications（应用程序），完成后推出磁盘映像。
应用内置所需运行环境，使用系统原生 HEIC 编解码。无需安装 Python。

此构建只有本机临时签名，未经 Apple 公证。macOS 可能阻止启动。
请核对来源及随附的 SHA-256 校验值。若系统阻止运行，请使用正式签名、公证后的版本。
请勿关闭系统安全保护。此预览版仅供本地验证，请勿公开分发。

应用在本机处理图片。导出副本可能保留定位信息及相机预览图。
在「帮助」中点击「开源许可」可查看相关声明。
TXT
codesign --verify --deep --strict "$stage/轻帧.app"
hdiutil create -quiet -volname "轻帧 $ver" -fs HFS+ -format UDZO -srcfolder "$stage" "$dest"
hdiutil verify "$dest"
(cd "$(dirname "$dest")" && shasum -a 256 "$(basename "$dest")" > "$(basename "$dest").sha256")
