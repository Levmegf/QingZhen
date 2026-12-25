#!/bin/bash
set -euo pipefail
app="${1:?provide an app bundle}"
r="$app/Contents/Resources"
codesign --verify --deep --strict "$app"
for notice in LICENSE NOTICE THIRD_PARTY.md Licenses/libjxl/LICENSE Licenses/libjxl/PATENTS Licenses/libjpeg-turbo/LICENSE.md Licenses/libjpeg-turbo/ARM-NEON-NOTICE.txt Licenses/libjpeg-turbo/README.ijg Licenses/GPL-2.0-only.txt Licenses/LGPL-3.0-only.txt core/SSIMULACRA2-LICENSE runtime/Python-LICENSE.txt runtime/Licenses/pillow-13.0.0/licenses/LICENSE runtime/Licenses/pillow-13.0.0/sboms/pillow-13.0.0.cdx.json runtime/Licenses/pillow_heif-1.9.0/licenses/LICENSES_bundled.txt runtime/Licenses/pillow_heif-1.9.0/licenses/LICENSE.txt runtime/Licenses/pyjpegli-0.3.2/licenses/LICENSE;do
    test -s "$r/$notice" || { echo "Missing $notice" >&2;exit 1; }
done
test -f "$r/core/libturbojpeg.dylib"
"${QF_PYTHON:-python3.12}" -IB "$(dirname "$0")/inventory.py" "$r" --check
case "${2:-}" in
  '') ;;
  --distribution)
    echo 'Source-only release. Binary redistribution requires a separate license and corresponding-source review.' >&2
    exit 1 ;;
  --notarization)
    codesign -dv --verbose=4 "$app" 2>&1 | grep 'Authority=Developer ID Application:'
    xcrun stapler validate "$app"
    spctl --assess --type execute -v "$app" ;;
  *) exit 2 ;;
esac
