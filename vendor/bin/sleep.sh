#!/system/bin/sh
# GammaOS Anbernic RG DDS (Qualcomm pineapple) ultra low power sleep: forced suspend while
# the screen is off. init starts this from init.gammaos_power.rc (force_sleep, 5 s after
# screen off) when persist.gammaos.ultra_low_power_saving_mode=1, no USB data link
# (sys.gammaos.usb.connected=0), no charger (debug.tracing.plug_type=0) and boot completed.
# Screen on, USB or a charger stop it and run wake.sh; the script also reads the charger
# itself, so a plug is noticed even while the framework is still catching up after a wake.
#
# 1. Radios off. With Wi-Fi connected the SoC woke within a second of every suspend
#    (WLAN_CE_2), even with the WCN6750 wakeup flag off. Wi-Fi (if the user's wifi_on toggle
#    is on) and Bluetooth (only bluetooth_on=1; 2 means airplane mode already has it off)
#    are switched off here and back on by wake.sh. The restore flags are persistent so a
#    reboot mid-sleep still gets the radios back. Anything that turns Wi-Fi back on during
#    the sleep is caught by the WLAN interrupts reappearing.
# 2. Wakeup sources trimmed to the power key, both volume keys, the lid and the charger
#    (sleep_common.sh has both lists and why), re-checked every attempt.
# 3. Every attempt does the wakeup_count handshake, so a key press or a driver that is mid-
#    event still counts; a source that keeps refusing for HS_GRACE seconds is overridden
#    with a plain write to /sys/power/state, which also ignores framework wakelocks. Only
#    two of nano's kernel wakelocks are honoured: nano_ota (an update must not be frozen
#    mid-write) and, for up to 12 s, nano_wake (nano bringing the screen back). nano_music
#    (screen-off playback) is not: ultra low power sleep means the SoC sleeps even if music
#    was playing.
# 4. Every attempt is checked against the kernel's suspend counter and logged with its
#    length, the SoC sleep residency and the wake reason in /data/vendor/gammaos/sleep.log;
#    aborts are retried after 1 s and logged at the start of a streak and every 60th.
#    vendor.gammaos.sleep.stats has the running totals and wake.sh logs the session summary.
#
# Suspend mode: s2idle. The kernel also offers deep, but deep could not be proven to resume
# the panels, touch, USB and Wi-Fi on this board, so it is not used. From s2idle the AOSS
# still takes the whole SoC to its deep sleep: qcom_stats/aosd (SoC sleep, XO off) and
# qcom_stats/cxsd (CX rail collapse) count it, and both advanced in a 30 s test suspend.
. /vendor/bin/sleep_common.sh
STATE=/sys/power/state
WCOUNT=/sys/power/wakeup_count
STATS=/sys/power/suspend_stats
REASON=/sys/kernel/wakeup_reasons/last_resume_reason
DBG=/sys/kernel/debug
WS=$DBG/wakeup_sources
USB_PSY=/sys/class/power_supply/usb
LOG_MAX=262144
HS_GRACE=10          # s a refusing wakeup source may hold the sleep off before it is overridden
WAKE_HOLD_MAX=12     # 1 s polls nano_wake is honoured for

mkdir -p "$LOGDIR"
if [ "$(stat -c %s "$LOG" 2>/dev/null || echo 0)" -gt "$LOG_MAX" ]; then mv -f "$LOG" "$LOG.1"; fi
nlog=0
log() {
  nlog=$((nlog + 1))
  if [ $((nlog % 100)) -eq 0 ] && [ "$(stat -c %s "$LOG" 2>/dev/null || echo 0)" -gt "$LOG_MAX" ]; then
    mv -f "$LOG" "$LOG.1"
  fi
  echo "$(date '+%m-%d %H:%M:%S') sleep: $*" >> "$LOG"
}

# The charger's usb supply (pmic_glink): online is 1 with any cable carrying power, a PC
# port included, and is read straight from the charger firmware, so a cable stops the sleep
# without waiting for the framework to publish it. voltage_now (VBUS) is only logged.
ext_power() {
  [ "$(cat $USB_PSY/online 2>/dev/null)" = 1 ]
}
power_state() {
  echo "screen=$(getprop sys.screen.state) usb=$(getprop sys.gammaos.usb.connected) plug=$(getprop debug.tracing.plug_type) online=$(cat $USB_PSY/online 2>/dev/null) vbus=$(cat $USB_PSY/voltage_now 2>/dev/null)"
}
still_wanted() {
  [ "$(getprop sys.screen.state)" != "on" ] &&
  [ "$(getprop sys.gammaos.usb.connected)" != "1" ] &&
  case "$(getprop debug.tracing.plug_type)" in ""|0) true ;; *) false ;; esac &&
  ! ext_power &&
  [ "$(getprop persist.gammaos.ultra_low_power_saving_mode)" = "1" ]
}

boottime() { awk '{print $1}' /proc/uptime; }
up_s() { read -r u _ < /proc/uptime; echo "${u%.*}"; }
# debugfs wakeup_sources: fields split by runs of tabs, the name padded (and blank for some)
active_ws() {
  awk -F '\t+' 'NR > 1 && $6 + 0 > 0 { n = $1; gsub(/ +$/, "", n); printf "%s ", (n == "" ? "(unnamed)" : n) }' "$WS" 2>/dev/null
}

wake_polls=0
nano_hold() {
  case " $(cat /sys/power/wake_lock 2>/dev/null) " in
    *" nano_ota "*) return 0 ;;
    *" nano_wake "*)
      wake_polls=$((wake_polls + 1))
      [ $wake_polls -le $WAKE_HOLD_MAX ] && return 0
      return 1 ;;
  esac
  wake_polls=0
  return 1
}

wifi_wanted() {
  case "$(timeout 5 settings get global wifi_on 2>/dev/null)" in 1|2) return 0 ;; esac
  return 1
}

radios_off() {
  # wifi_on is the user's persisted toggle (1 on, 2 on in airplane mode); unlike the live
  # status it also reads on while Wi-Fi is still enabling.
  if wifi_wanted; then
    setprop "$WIFI_FLAG" 1             # before the switch, so a kill midway still restores
    timeout 10 cmd wifi set-wifi-enabled disabled >/dev/null 2>&1
    # the driver frees its copy-engine interrupts once it is really down
    i=0
    while [ $i -lt 40 ] && grep -q WLAN_CE /proc/interrupts; do sleep 0.25; i=$((i + 1)); done
    log "wifi off (WLAN_CE irqs left: $(grep -c WLAN_CE /proc/interrupts))"
  fi
  if [ "$(timeout 5 settings get global bluetooth_on 2>/dev/null)" = "1" ]; then
    # Inside an airplane-mode session the shell toggle is recorded as a user choice; keep
    # the two airplane preferences so wake.sh can put them back.
    if [ "$(timeout 5 settings get global airplane_mode_on 2>/dev/null)" = "1" ]; then
      setprop "$BT_APM" "$(timeout 5 settings get secure bluetooth_apm_state 2>/dev/null) $(timeout 5 settings get secure apm_user_toggled_bluetooth 2>/dev/null)"
    fi
    setprop "$BT_FLAG" 1
    timeout 10 cmd bluetooth_manager disable >/dev/null 2>&1
    timeout 5 cmd bluetooth_manager wait-for-state:STATE_OFF >/dev/null 2>&1
    log "bluetooth off (bluetooth_on=$(timeout 5 settings get global bluetooth_on 2>/dev/null))"
  fi
}

trim_wakeups() {
  set_wakeup disabled $SLEEP_OFF_WAKEUPS
  set_wakeup enabled $SLEEP_ON_WAKEUPS
}

# A wake by the power key, a volume key or the lid is the user: give the framework time to
# turn the screen on (init then stops this script) instead of suspending again underneath.
user_wake() {
  case "$1" in
    *pwrkey*|*resin*|*volume*|*hall*|*gpio*key*) return 0 ;;
  esac
  return 1
}

# The wakeup_count handshake makes kernel wakeup sources (a key event still queued, a
# driver mid-event) abort the attempt; a source still refusing after HS_GRACE seconds is
# overridden.
hs_since=
suspend_now() {
  if [ -z "$hs_since" ] || [ $(( $(up_s) - hs_since )) -lt $HS_GRACE ]; then
    c=$(timeout 2 cat "$WCOUNT" 2>/dev/null)
    if [ -z "$c" ] || ! echo "$c" > "$WCOUNT" 2>/dev/null; then
      [ -n "$hs_since" ] || hs_since=$(up_s)
      return 1
    fi
  fi
  echo mem > "$STATE" 2>/dev/null
  return 0
}

[ -d "$QSTATS" ] || mount -t debugfs debugfs "$DBG" 2>/dev/null
still_wanted || { log "not started ($(power_state))"; exit 0; }
if nano_hold; then
  log "waiting: nano holds $(cat /sys/power/wake_lock 2>/dev/null)"
  while still_wanted && nano_hold; do sleep 1; done
  still_wanted || { log "not started after the nano hold ($(power_state))"; exit 0; }
fi
log "start ($(power_state))"
# The kernel's own counters at the start, for wake.sh's session summary: init kills this
# script on screen on, often while the SoC has spent the whole session in one suspend that
# never got its "slept" line, so the summary is worked out from these and not from ours.
set -- $(qstat aosd) $(qstat cxsd)
setprop vendor.gammaos.sleep.session "1 $(cat $STATS/success) $(cat $STATS/fail) $(date +%s) $2 $4"
setprop vendor.gammaos.sleep.stats "sleeps=0 aborts=0 streak=0 slept=0s aosd=0s"
radios_off
# LEDs off for the sleep (screen off and no charger: the LED script sets both off and exits).
/vendor/bin/gammaos_led.sh
if [ -w /sys/power/mem_sleep ] && grep -q s2idle /sys/power/mem_sleep 2>/dev/null; then
  echo s2idle > /sys/power/mem_sleep 2>/dev/null
fi

ok=0; fail=0; aborts=0; slept_total=0; aosd_total=0; reason=""
while still_wanted; do
  if nano_hold; then sleep 1; continue; fi
  if grep -q WLAN_CE /proc/interrupts && wifi_wanted; then
    log "wifi back on during the sleep (last wake: $reason), switching it off again"
    radios_off
  fi
  trim_wakeups
  s0=$(cat $STATS/success); t0=$(boottime)
  set -- $(qstat aosd) $(qstat cxsd); ac0=$1; as0=$2; cc0=$3; cs0=$4
  refused=0; suspend_now || refused=1
  s1=$(cat $STATS/success); t1=$(boottime)
  set -- $(qstat aosd) $(qstat cxsd); ac1=$1; as1=$2; cc1=$3; cs1=$4
  reason="$(cat $REASON 2>/dev/null)"
  [ $refused -eq 1 ] && reason="refused, wakeup source active: $(active_ws)"
  if [ "$s1" -gt "$s0" ]; then
    ok=$((ok + 1)); hs_since=
    set -- $(awk -v a="$t0" -v b="$t1" -v c="$as0" -v d="$as1" -v e="$cs0" -v f="$cs1" \
      -v s="$slept_total" -v v="$aosd_total" \
      'BEGIN{printf "%.1f %.1f %.1f %.1f %.1f\n", b-a, d-c, f-e, s+(b-a), v+(d-c)}')
    slept_total=$4; aosd_total=$5
    log "slept ${1}s, SoC sleep (aosd) ${2}s in $((ac1 - ac0)) entries, cx collapse ${3}s in $((cc1 - cc0))$([ $aborts -gt 0 ] && echo ", after $aborts aborts"), woke: $reason"
    aborts=0
  else
    fail=$((fail + 1)); aborts=$((aborts + 1))
    if [ $aborts -eq 1 ] || [ $((aborts % 60)) -eq 0 ]; then
      log "aborted ($aborts in a row): $reason (dev $(cat $STATS/last_failed_dev 2>/dev/null | head -n 1))"
    fi
  fi
  setprop vendor.gammaos.sleep.stats "sleeps=$ok aborts=$fail streak=$aborts slept=${slept_total}s aosd=${aosd_total}s"
  ext_power && break                 # a plug woke us: stop now, not after the next suspend
  # A user key or the lid (as the wake reason, or as the wakeup source that aborted the
  # attempt) gets up to 6 s for the screen to come on; anything else is retried after 1 s.
  if user_wake "$reason"; then
    i=0
    while [ $i -lt 12 ] && still_wanted; do sleep 0.5; i=$((i + 1)); done
  else
    sleep 1
  fi
done
# vendor.gammaos.sleep.session is left for wake.sh, which writes the session summary.
log "stop ($(power_state)) sleeps=$ok aborts=$fail streak=$aborts slept=${slept_total}s aosd=${aosd_total}s"
# A charger or cable ended the sleep with the screen still off: put the radios and the
# stock wakeup sources back here (synchronously: init kills this oneshot's process group
# on exit).
if ext_power && [ "$(getprop sys.screen.state)" != "on" ]; then
  log "external power, undoing the forced sleep"
  /vendor/bin/wake.sh
fi
