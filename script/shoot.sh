#!/bin/zsh
# Runs a --demo script and saves a picture of the window at every mark.
#   script/shoot.sh <output folder> "select,mark:music,quit" [extra app arguments]
OUT=$1; SCRIPT=$2; shift 2; mkdir -p $OUT
"${APP:-${0:A:h}/../build/Clickwheel.app}/Contents/MacOS/Clickwheel" --sandbox --script "$SCRIPT" "$@" 2>/dev/null | while read -r kind name id rest; do
  if [[ $kind == MARK ]]; then sleep ${DELAY:-0.35}; screencapture -x -o -l$id "$OUT/$name.png"; else echo "$kind $name $id $rest"; fi
done
