#!/bin/zsh
# Builds "iHerk Tether.app" (macOS receiver for iHerk Cam) without an Xcode project.
#   ./build.sh            → build/iHerk Tether.app
#   ./build.sh --install  → also copy to /Applications and launch
set -euo pipefail
cd "${0:A:h}"

APP="build/iHerk Tether.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos15.0 \
  Sources/*.swift -o "$APP/Contents/MacOS/iHerkTether"
cp Info.plist "$APP/Contents/Info.plist"

# App icon from the iOS app's 1024px icon.
ICON=../iherk-cam/Assets.xcassets/AppIcon.appiconset/AppIcon.png
if [[ -f $ICON ]]; then
  SET=build/AppIcon.iconset; rm -rf $SET; mkdir -p $SET
  for s in 16 32 128 256 512; do
    sips -z $s $s $ICON --out $SET/icon_${s}x${s}.png >/dev/null
    sips -z $((s*2)) $((s*2)) $ICON --out $SET/icon_${s}x${s}@2x.png >/dev/null
  done
  iconutil -c icns $SET -o "$APP/Contents/Resources/AppIcon.icns"
fi

# A stable signature keeps the Local Network / firewall permission across rebuilds.
IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development: Pakornpong Suknak/{print $2; exit}')
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "built $APP (signed: ${IDENTITY:-ad-hoc})"

if [[ ${1:-} == --install ]]; then
  pkill -x iHerkTether || true
  rm -rf "/Applications/iHerk Tether.app"
  cp -R "$APP" /Applications/
  open "/Applications/iHerk Tether.app"
  echo "installed to /Applications"
fi
