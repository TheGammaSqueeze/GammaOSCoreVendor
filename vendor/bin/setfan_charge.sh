#!/system/bin/sh
# GammaOS RP Duo Lite Plus fan while the console is plugged in: it runs at the Cool speed at least,
# with the screen on or off and whatever the fan mode is. init starts this whenever the plug
# state or the screen changes; it stays for as long as the console is plugged in and ends by
# itself when it is not.
#
# Who drives the fan while plugged in:
#   screen off, or the Off mode     this script, at the Cool speed
#   screen on, Cool, Max or Auto    that mode's own script (fan_set never goes below the Cool
#                                   speed while plugged in, see setfan_common.sh)
#   a speed preview in the settings setfan_preview.sh
# Pulling the cable stops the fan here at once if this script had it running.
#
# With the screen off the SoC would suspend and nothing could watch the cable, so a wake lock
# is held then. It is a timed one, renewed on every pass: it runs out if this script dies.
. /vendor/bin/setfan_common.sh
LOCK=gammaos_fan_charge
LOCK_NS=5000000000
mine=0
locked=0
unlock() {
  [ "$locked" = 1 ] || return 0
  echo "$LOCK" > /sys/power/wake_unlock 2>/dev/null
  locked=0
}

while true; do
  screen="$(getprop sys.screen.state 2>/dev/null)"
  if fan_plugged; then
    if [ "$screen" = off ]; then
      echo "$LOCK $LOCK_NS" > /sys/power/wake_lock 2>/dev/null
      locked=1
      want=1
    else
      unlock
      want=0
      if [ "$(getprop persist.gammaos.fan_mode 2>/dev/null)" = off ]; then
        case "$(getprop sys.gammaos.fan_preview 2>/dev/null)" in cool|max) ;; *) want=1 ;; esac
      fi
    fi
    [ "$want" = 1 ] && fan_set 0
    mine=$want
  else
    # the cable is out: only the Cool, Max and Auto scripts may keep the fan, with the screen on
    if [ "$mine" = 1 ] || [ "$screen" = off ]; then
      if [ "$screen" = off ] || [ "$(getprop persist.gammaos.fan_mode 2>/dev/null)" = off ]; then
        fan_write 0
      fi
      mine=0
    fi
    unlock
    # A charger can drop out for a moment while it negotiates, which the framework may never
    # report: leave only once the framework has seen the cable go too.
    case "$(getprop debug.tracing.plug_type 2>/dev/null)" in ''|0) exit 0 ;; esac
  fi
  sleep 1
done
