#!/bin/zsh
# Renders the device in Blender and packs the layers into Resources as HEIC.
#   script/render.sh [finish …]        all of them by default, about a minute each
#   ONLY=body,glint-2 renders just those layers
#   WORK=<folder> keeps the PNGs and a .blend of every finish there
set -e
ROOT=${0:A:h:h}
WORK=${WORK:-$(mktemp -d)}; mkdir -p $WORK
[[ $# -gt 0 ]] || set -- black silver red blue gold green
for f in $@; do
  blender -b -P $ROOT/blender/ipod.py -- --finish $f --out $WORK --save $WORK/$f.blend ${ONLY:+--only} ${ONLY} 2>/dev/null | grep -E "Error|Saved"
  for png in $WORK/$f-*.png; do
    sips -s format heic -s formatOptions 92 $png --out $ROOT/Resources/${png:t:r}.heic >/dev/null
  done
done
cp $WORK/layout.json $ROOT/Resources/
