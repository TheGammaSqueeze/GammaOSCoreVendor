#!/vendor/bin/sh
# GammaOS RP Duo Lite Plus: the forced-sleep launcher (init.gammaos_power.rc force_sleep), 5 s after
# the screen went off. The SoC can suspend on its own in that time and a plain "sleep 5" does
# not advance through a suspend, so it waits on the wall clock, one short step at a time.
t=$(date +%s)
while [ $(( $(date +%s) - t )) -lt 5 ]; do
    [ "$(getprop sys.screen.state)" = "on" ] && exit 0
    sleep 1
done
start cpu_screen_off
