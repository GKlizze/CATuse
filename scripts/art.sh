#!/bin/zsh
# scripts/art.sh [--fast] [--swift]: rebuild cat.glb (and the Swift code), ready for catsheet.
# --fast leaves out the Motion Matching clips. At most three of these run on one Mac at a time.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z ${CATUSE_SLOT:-} ]]; then
  LOCKS=${CATUSE_LOCKS:-${TMPDIR:-/tmp}}; mkdir -p "$LOCKS"
  while :; do for k in 1 2 3; do
    code=0; CATUSE_SLOT=$k lockf -k -s -t 0 "$LOCKS/catuse-$k.lock" "$PWD/scripts/art.sh" "$@" || code=$?
    [[ $code != 75 ]] && exit $code            # 75: another build holds this slot
  done; sleep 0.5; done
fi
FAST=(); SWIFT=0
for a in "$@"; do [[ $a == --fast ]] && FAST=(--fast); [[ $a == --swift ]] && SWIFT=1; done
mkdir -p Sources/CatCore/Resources
/Applications/Blender.app/Contents/MacOS/Blender -b --python-exit-code 3 --python Art/build_cat.py -- $FAST 2>&1 | grep -E "mesh:|clips:|Error|error|line " || true
if [[ $SWIFT == 1 || ! -x .build/release/catsheet ]]; then swift build -c release 2>&1 | grep -E "error|Build" || true; fi
for d in .build/release/CATuse_CatCore.bundle .build/release/CATuse_CatCore.bundle/Contents/Resources; do
  if [[ -f $d/cat.glb ]]; then cp Sources/CatCore/Resources/cat.glb $d/cat.glb; fi
done
echo ready
