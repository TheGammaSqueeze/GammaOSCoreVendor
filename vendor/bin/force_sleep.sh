#!/vendor/bin/sh
# GammaOS TrimUI Brick Hammer Pro U: the forced-sleep launcher (init.gammaos_power.rc force_sleep).
# Waits 5 s after the screen goes off, then starts the sleep script (cpu_screen_off). The
# wait is on the wall clock, one short step at a time: the framework may already
# autosuspend the SoC as the screen goes off, and a monotonic sleep does not advance
# through a suspend, so a plain "sleep 5" could leave sleep.sh never started.
t=$(date +%s)
while [ $(( $(date +%s) - t )) -lt 5 ]; do
    [ "$(getprop sys.screen.state)" = "on" ] && exit 0
    sleep 1
done
start cpu_screen_off
