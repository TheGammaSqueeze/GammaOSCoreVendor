#!/system/bin/sh
# GammaOS RP Duo Lite fan, Auto profile: a continuous curve from the hottest CPU or GPU
# zone to the fan speed, with hysteresis at the bottom and a rate limit so the fan never
# jumps. See setfan_common.sh for the fan itself and the two speeds.
#
# Curve (degrees C on the smoothed hottest zone):
#   below T_ON            fan off
#   T_ON .. T_FULL        speed rises linearly from the Cool speed to the Max speed
#   above T_FULL          the Max speed
# Both temperatures are properties, in whole degrees:
#   persist.gammaos.fan_auto_cool_temp   T_ON, where the fan starts at the Cool speed   (default 68)
#   persist.gammaos.fan_auto_max_temp    T_FULL, where it reaches the Max speed         (default 85)
# The fan starts once the temperature reaches T_ON and stops only when it has fallen
# HYST degrees below it (hysteresis). The temperature is a moving average over
# AVG_SAMPLES ticks and the speed moves at most STEP_PCT per tick towards its target, so
# a brief load spike raises the fan slowly and a drop lets it wind down slowly. With the
# thermal caps lifted the SoC sits at 55 to 62 C just navigating a menu (the GPU clocks
# up for the UI) and 65 to 75 C in play, so with the defaults the fan stays off for
# menus and climbs through play.
# While the console is plugged in the speed is the Cool speed at least; the temperature still
# raises it above that, and pulling the cable gives the fan back to the temperature alone.
. /vendor/bin/setfan_common.sh
HYST=${HYST:-5}
# The two temperatures and the two speeds, read again on every tick so a change in the
# settings is taken up by the running script.
read_settings() {
  T_ON="$(fan_int persist.gammaos.fan_auto_cool_temp 68 30 110)"
  T_FULL="$(fan_int persist.gammaos.fan_auto_max_temp 85 30 120)"
  [ "$T_FULL" -gt "$T_ON" ] || T_FULL=$((T_ON + 1))
  T_OFF=$((T_ON - HYST))
  MIN_PCT="$(fan_cool_pct)"
  MAX_PCT="$(fan_max_pct)"
  [ "$MAX_PCT" -ge "$MIN_PCT" ] || MAX_PCT=$MIN_PCT
}
read_settings
STEP_PCT=${STEP_PCT:-2}
AVG_SAMPLES=${AVG_SAMPLES:-5}
SLEEP_SECS=${SLEEP_SECS:-2}
PROP_NAME="persist.gammaos.fan_mode_auto"
MONITOR_ONLY="${MONITOR_ONLY:-0}"
THERM_BASE="/sys/class/thermal"

on_exit() { exit 0; }
trap on_exit INT TERM

raw_to_c() {
  raw="$1"
  case "$raw" in ''|*[!0-9-]*) return 1 ;; esac
  [ "$raw" -gt 0 ] || return 1
  if [ "$raw" -ge 1000 ]; then c=$(( (raw + 500) / 1000 )); else c="$raw"; fi
  [ "$c" -ge 1 ] && [ "$c" -le 125 ] || return 1
  echo "$c"
}

# Zones: the CPU cluster and core sensors plus the GPU sensor, nothing else (the
# board thermistors, modem, camera and video zones all sit on the same die but
# lag; the quiet-therm skin zone is what the throttling used to key on).
TEMP_FILES=""
for z in "$THERM_BASE"/thermal_zone*; do
  [ -f "$z/type" ] || continue
  IFS= read -r t < "$z/type" 2>/dev/null || continue
  case "$t" in
    cpuss-*|cpu-*|apss*|gpu|*gpuss*|*adreno*|*kgsl*) TEMP_FILES="$TEMP_FILES $z/temp" ;;
  esac
done
echo "zones:$TEMP_FILES"

hottest_c() {
  max=""
  for f in $TEMP_FILES; do
    IFS= read -r raw < "$f" 2>/dev/null || continue
    t="$(raw_to_c "$raw")" || continue
    if [ -z "$max" ] || [ "$t" -gt "$max" ]; then max="$t"; fi
  done
  [ -n "$max" ] || return 1
  echo "$max"
}

set_duty_pct() {
  if [ "$MONITOR_ONLY" = "1" ]; then return 0; fi
  fan_set "$1"
}

# Target speed for a temperature, given whether the fan is currently running.
target_pct() {
  t="$1"; running="$2"
  if [ "$running" = "1" ]; then
    [ "$t" -le "$T_OFF" ] && { echo 0; return; }
  else
    [ "$t" -lt "$T_ON" ] && { echo 0; return; }
  fi
  if [ "$MAX_PCT" -le 0 ]; then echo 0; return; fi
  if [ "$t" -ge "$T_FULL" ]; then echo "$MAX_PCT"; return; fi
  if [ "$t" -le "$T_ON" ]; then echo "$MIN_PCT"; return; fi
  echo $(( MIN_PCT + (MAX_PCT - MIN_PCT) * (t - T_ON) / (T_FULL - T_ON) ))
}

cur_pct=0
hot=0          # 1 while the temperature by itself wants the fan
prop_state=""
samples=""
nsamples=0
# Plugged in, the fan is or will be at the Cool speed: count it as running from the start, so
# that pulling the cable at once still stops it.
if fan_plugged; then cur_pct=$MIN_PCT; fi
set_duty_pct "$cur_pct"

while true; do
  if [ "$(getprop sys.screen.state 2>/dev/null)" = "off" ]; then
    if [ "$cur_pct" -ne 0 ]; then set_duty_pct 0; cur_pct=0; fi
    if [ "$prop_state" != "off" ]; then setprop "$PROP_NAME" off; prop_state=off; fi
    samples=""; nsamples=0; hot=0
    sleep "$SLEEP_SECS"
    continue
  fi
  read_settings
  if t="$(hottest_c)"; then
    samples="${samples:+$samples }$t"
    nsamples=$((nsamples + 1))
    if [ "$nsamples" -gt "$AVG_SAMPLES" ]; then
      samples="${samples#* }"
      nsamples=$AVG_SAMPLES
    fi
    sum=0
    for s in $samples; do sum=$((sum + s)); done
    avg=$(( (sum + nsamples / 2) / nsamples ))
    want="$(target_pct "$avg" "$hot")"
    hot=0; [ "$want" -gt 0 ] && hot=1
    if [ "$want" -lt "$MIN_PCT" ] && fan_plugged; then want=$MIN_PCT; fi
    # Rate limit: at most STEP_PCT per tick, except the start (straight to the Cool
    # speed, or to the target when the Cool speed is 0) and the stop.
    if [ "$want" -eq 0 ]; then
      new=0
    elif [ "$cur_pct" -eq 0 ]; then
      new=$MIN_PCT; [ "$new" -gt 0 ] || new=$want
    elif [ "$want" -gt "$cur_pct" ]; then
      new=$((cur_pct + STEP_PCT)); [ "$new" -gt "$want" ] && new=$want
    elif [ "$want" -lt "$cur_pct" ]; then
      new=$((cur_pct - STEP_PCT)); [ "$new" -lt "$want" ] && new=$want
      [ "$new" -lt "$MIN_PCT" ] && new=$MIN_PCT
    else
      new=$cur_pct
    fi
    [ "$new" -gt "$MAX_PCT" ] && new=$MAX_PCT
    if [ "$new" -ne "$cur_pct" ]; then
      set_duty_pct "$new"
      cur_pct=$new
    fi
    if [ "$cur_pct" -eq 0 ]; then st=off; elif [ "$cur_pct" -ge "$MAX_PCT" ]; then st=max; else st=cool; fi
    if [ "$st" != "$prop_state" ]; then setprop "$PROP_NAME" "$st"; prop_state=$st; fi
    [ "$MONITOR_ONLY" = "1" ] && echo "t=$t avg=$avg want=$want duty=$cur_pct"
  fi
  sleep "$SLEEP_SECS"
done
