#!/bin/zsh
# Builds build/CATuse.dmg, for Apple Silicon and Intel: open it, drag the cat onto Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build-app.sh --universal
OUT=build/CATuse.dmg WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/disk"; cp -R build/CATuse.app "$WORK/disk/"; ln -s /Applications "$WORK/disk/Applications"
cp docs/how-to-open.txt "$WORK/disk/Як відкрити – How to open.txt"
rm -f "$OUT"
hdiutil create -quiet -volname "CATuse" -srcfolder "$WORK/disk" -fs HFS+ -format ULFO "$OUT"
shasum -a 256 "$OUT"
