#!/bin/bash
CAM=${CAM:-$(cd "$(dirname "$0")" && pwd)}
# sweep.sh <name> "label knobs" ... : runs odrun per condition, saves json in runs/<name>/, prints ghost table
N=$1; shift; mkdir -p $CAM/runs/$N; cd $CAM
for c in "$@"; do
  set -- $c
  ./odrun.sh "$1" "$2" 5 > /dev/null || ./odrun.sh "$1" "$2" 5 > /dev/null || { echo "abort at $1"; break; }
  mv "$(ls -t runs/*.json | head -1)" runs/$N/$(printf %02d $(ls runs/$N | wc -l))_$1.json
done
python3 ghost.py runs/$N/*.json
