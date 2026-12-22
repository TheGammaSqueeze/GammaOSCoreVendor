#!/bin/bash
# Keeps the RG DDS home awake: R3 (BTN_THUMBR 318) on the Xbox pad every 40 s, the input node found
# by name each time (event numbers change between boots). Stop: kill $(cat /tmp/rgdds_keepawake.pid)
echo $$ > /tmp/rgdds_keepawake.pid
while true; do
  adb -s ${RGDDS_SERIAL:-6d86ffd} shell 'sh /data/local/tmp/key.sh "Xbox Wireless Controller" 318' >/dev/null 2>&1
  sleep 40
done
