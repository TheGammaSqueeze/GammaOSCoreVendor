#!/bin/bash
CAM=${CAM:-$(cd "$(dirname "$0")" && pwd)}
# regsweep.sh <name> "page reg val stock" ... : for each, writes the TOP panel register, measures the
# native response (overdrive gains 0) and the gray/box ratio, then writes the stock byte back.
N=$1; shift; A="adb -s ${RGDDS_SERIAL:-6d86ffd} shell"; D=$CAM/runs/$N; mkdir -p $D; cd $CAM
run() { ./odrun.sh "$1" "0,0,16,0,2,3,2,0" 5 > /dev/null; mv "$(ls -t runs/*.json | head -1)" $D/$(printf %02d $(ls $D | wc -l))_$1.json; echo "$1 $(python3 ratio.py $(bash shot.sh 2>/dev/null) | grep -o 'gray/brightest box [0-9.]*')"; }
run stock
for c in "$@"; do
  set -- $c
  $A "sh /data/local/tmp/nvreg.sh $1 w $2 $3" > /dev/null; sleep 1
  run p$1_$2=$3
  $A "sh /data/local/tmp/nvreg.sh $1 w $2 $4" > /dev/null
done
run stock_end
python3 chan.py $D/*.json
