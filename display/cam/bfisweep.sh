#!/bin/bash
# bfisweep.sh "<label> <offset_us> <lit_us> [level]" ...: the strobe's error across the width for
# each timing of the top panel (the vendor daemon's file, read again when it changes).
HERE=$(cd "$(dirname "$0")" && pwd); S=${RGDDS_SERIAL:-6d86ffd}; C=/data/vendor/gammaos/bfid.conf
for c in "$@"; do set -- $c
  adb -s $S shell "sed -i 's/^top_offset_us=.*/top_offset_us=$2/; s/^top_lit_us=.*/top_lit_us=$3/' $C; ${4:+sed -i 's/^level=.*/level=$4/' $C;} sleep 2; tr '\n' ' ' < $C; echo"
  bash $HERE/bfipos.sh $1 40 FF 20 /tmp/bfi_$1.json | grep -E "strip|MEAN"
done
echo SWEEP_DONE
