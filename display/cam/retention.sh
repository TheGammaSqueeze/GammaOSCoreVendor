#!/bin/bash
CAM=${CAM:-$(cd "$(dirname "$0")" && pwd)}
# retention.sh <label> : home UI static 60 s, then flat gray; compares against a gray reference.
A="adb -s ${RGDDS_SERIAL:-6d86ffd} shell"; cd $CAM; L=$1
$A 'setprop sys.gammaos.overdrive.pattern gray:128'; sleep 20; R=$(bash shot.sh 2>/dev/null)
$A 'setprop sys.gammaos.overdrive.pattern 0'; sleep 5; U=$(bash shot.sh 2>/dev/null); sleep 52
$A 'setprop sys.gammaos.overdrive.pattern gray:128'; G1=$(bash shot.sh 2>/dev/null); sleep 8; G2=$(bash shot.sh 2>/dev/null)
python3 retcmp.py "$L" $R $U $G1 $G2
adb -s ${RGDDS_SERIAL:-6d86ffd} shell setprop sys.gammaos.overdrive.pattern gray:128,m
