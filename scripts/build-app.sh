#!/bin/zsh
# Builds build/CATuse.app for this Mac, or with --universal for Apple Silicon and Intel.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -f Sources/CatCore/Resources/cat.glb ]] || { echo "Sources/CatCore/Resources/cat.glb is missing"; exit 1; }
APP=build/CATuse.app
if [[ "${1:-}" == --universal ]]; then
  swift build -c release --arch arm64 --arch x86_64
  BIN=.build/apple/Products/Release
else
  swift build -c release
  BIN=.build/release
fi
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/CATuse" "$APP/Contents/MacOS/"
strip -S -x "$APP/Contents/MacOS/CATuse"          # no paths of this Mac in the program
cp Sources/CatCore/Resources/cat.glb "$APP/Contents/Resources/"
cp -R Sources/CatSound/Resources/sounds "$APP/Contents/Resources/"
if [[ ! -f build/CATuse.icns ]]; then
  SET=build/CATuse.iconset; mkdir -p "$SET"
  "$BIN/catsheet" icon build/icon.png
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon.png --out "$SET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) build/icon.png --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$SET" -o build/CATuse.icns
fi
cp build/CATuse.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.catuse.CATuse</string>
<key>CFBundleName</key><string>CATuse</string>
<key>CFBundleExecutable</key><string>CATuse</string>
<key>CFBundleIconFile</key><string>CATuse</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>uk</string></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "$APP"
