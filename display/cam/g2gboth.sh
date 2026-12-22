#!/bin/bash
# g2gboth.sh "<name> <od knobs>" ...: each setting on both gray level sets (A: 0 64 128 192 255,
# B: 16 48 96 160 224), about 4.5 minutes a setting. Prints the TRAIL line of each matrix; the
# json files land in runs/g2g/A_<name>.json and B_<name>.json. Run from a Windows folder
# (cd /mnt/c) when adb is the Windows one.
CAM=$(cd "$(dirname "$0")" && pwd)
for c in "$@"; do set -- $c
  G2G_LEVELS="0 64 128 192 255" bash $CAM/g2gmatrix.sh A_$1 $2 | grep -E "TRAIL"
  G2G_LEVELS="16 48 96 160 224" bash $CAM/g2gmatrix.sh B_$1 $2 | grep -E "TRAIL"
done
