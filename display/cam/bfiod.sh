#!/bin/bash
# bfiod.sh <field> <box> "<label> <od knobs>" ...: under the running BFI settings, the strobe's
# error across the width for each overdrive setting.
HERE=$(cd "$(dirname "$0")" && pwd); S=${RGDDS_SERIAL:-6d86ffd}; F=$1; B=$2; shift 2
for c in "$@"; do set -- $c
  adb -s $S shell "setprop sys.gammaos.overdrive.od '$2'"; sleep 1
  bash $HERE/bfipos.sh $1 $F $B ${BT:-30} /tmp/bfi_$1.json | grep -E "strip [1-4] \||MEAN"
done
echo OD_DONE
