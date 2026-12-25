#!/bin/bash
set -euo pipefail
app="${1:?provide an app bundle}"
r="$app/Contents/Resources"
codesign --verify --deep --strict "$app"
for notice in LICENSE NOTICE THIRD_PARTY.md Licenses/libjxl/LICENSE Licenses/libjxl/PATENTS Licenses/libjpeg-turbo/LICENSE.md Licenses/libjpeg-turbo/ARM-NEON-NOTICE.txt Licenses/libjpeg-turbo/README.ijg Licenses/python-standalone/LICENSE.openssl-3.txt Licenses/pillow/zlib-ng.txt core/SSIMULACRA2-LICENSE runtime/Python-LICENSE.txt runtime/Licenses/pillow-13.0.0/licenses/LICENSE runtime/Licenses/pillow-13.0.0/sboms/pillow-13.0.0.cdx.json runtime/Licenses/pyjpegli-0.3.2/licenses/LICENSE;do
    test -s "$r/$notice" || { echo "Missing $notice" >&2;exit 1; }
done
test -f "$r/core/libturbojpeg.dylib"
test -f "$r/core/heic.dylib"
"${QF_PYTHON:-python3.12}" -IB "$(dirname "$0")/inventory.py" "$r" --check
case "${2:-}" in
  '') ;;
  --preview)
    "${QF_PYTHON:-python3.12}" -IB "$(dirname "$0")/check_bundle.py" "$app" ;;
  --distribution|--notarization)
    "${QF_PYTHON:-python3.12}" -IB "$(dirname "$0")/check_bundle.py" "$app"
    codesign -dv --verbose=4 "$app" 2>&1 | grep 'Authority=Developer ID Application:'
    xcrun stapler validate "$app"
    spctl --assess --type execute -v "$app" ;;
  *) exit 2 ;;
esac
