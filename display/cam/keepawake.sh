#!/bin/bash
# Keeps the RG DDS home awake: R3 (BTN_THUMBR 318) on the pad node every 40 s. Stop: kill $(cat /tmp/rgdds_keepawake.pid)
echo $$ > /tmp/rgdds_keepawake.pid
while true; do
  adb -s ${RGDDS_SERIAL:-6d86ffd} shell 'sendevent /dev/input/event10 1 318 1; sendevent /dev/input/event10 0 0 0; sendevent /dev/input/event10 1 318 0; sendevent /dev/input/event10 0 0 0' >/dev/null 2>&1
  sleep 40
done
