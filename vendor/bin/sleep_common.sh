#!/system/bin/sh
# GammaOS Anbernic RG DDS ultra low power sleep, shared by sleep.sh and wake.sh (sourced,
# not run): the wakeup sources the forced sleep switches off, the ones it keeps, and the
# log. Keeping both lists here means wake.sh always puts back exactly what sleep.sh took.
SOC=/sys/devices/platform/soc
SPMI0=$SOC/c42d000.qcom,spmi/spmi-0/0-00
PON=$SPMI0/c42d000.qcom,spmi:qcom,pmk8550@0:pon_hlos@1300
RTC=$SPMI0/c42d000.qcom,spmi:qcom,pmk8550@0:rtc@6100
CHG=$SOC/soc:qcom,pmic_glink/soc:qcom,pmic_glink:qcom,battery_charger
LOGDIR=/data/vendor/gammaos
LOG=$LOGDIR/sleep.log
WIFI_FLAG=persist.vendor.gammaos.sleep.wifi_restore
BT_FLAG=persist.vendor.gammaos.sleep.bt_restore
BT_APM=persist.vendor.gammaos.sleep.bt_apm

# Switched off for the sleep (all of them are enabled by the stock firmware):
#   WCN6750 Wi-Fi and its WPSS processor (a connected Wi-Fi woke the SoC within a second
#   of every suspend in testing, WLAN_CE_2; the radio is also switched off, see sleep.sh),
#   the USB controller and the debug USB (the script only runs with no cable, and a
#   plug is still seen through the charger below), the modem and compute DSP links (the
#   DDS has no modem), the audio codec's i2c and soundwire wakes, the type-C source
#   supply, the wireless and battery supplies (the battery one fires on every charge level
#   change) and the PMIC RTC with its alarm timer (no alarm wakes an ultra low power sleep).
SLEEP_OFF_WAKEUPS="
$SOC/17110040.qcom,wcn6750
$SOC/9bb00000.remoteproc-wpss
$SOC/a600000.ssusb
$SOC/88e0000.qcom,msm-eud
$SOC/soc:qcom,smp2p-modem
$SOC/soc:qcom,smp2p-cdsp
$SOC/soc:spf_core_platform/soc:spf_core_platform:lpass-cdc/va-macro/va_swr_ctrl
$SOC/ac0000.qcom,qupv3_0_geni_se/a80000.i2c/i2c-0/0-000e
$SOC/soc:qcom,pmic_glink_log
$SOC/soc:qcom,pmic_glink/soc:qcom,pmic_glink:qcom,ucsi/power_supply/ucsi-source-psy-soc:qcom,pmic_glink:qcom,ucsi1
$CHG/power_supply/wireless
$CHG/power_supply/battery
$RTC
$RTC/rtc/rtc0/alarmtimer.1.auto
"
# Kept on: the power key and volume down (pmk8550 pon pwrkey and resin), soc:gpio_key
# (volume up and the lid hall switch), and the charger path (pmic_glink and its battery
# charger with the usb supply, reached through the ADSP's glink and smp2p links), so a
# plug wakes the SoC and stops the sleep.
SLEEP_ON_WAKEUPS="
$PON/c42d000.qcom,spmi:qcom,pmk8550@0:pon_hlos@1300:pwrkey
$PON/c42d000.qcom,spmi:qcom,pmk8550@0:pon_hlos@1300:resin
$SOC/soc:gpio_key
$SOC/soc:qcom,pmic_glink
$CHG
$CHG/power_supply/usb
$SOC/soc:qcom,smp2p-adsp
$SOC/3000000.remoteproc-adsp
"

# set_wakeup <enabled|disabled> <device dirs...>: writes only on a change.
set_wakeup() {
  v=$1; shift
  for d in "$@"; do
    f="$d/power/wakeup"
    [ -e "$f" ] || continue
    [ "$(cat "$f" 2>/dev/null)" = "$v" ] || echo "$v" > "$f"
  done
}

# qstat <name>: a qcom_stats entry as "<count> <seconds>" (Accumulated Duration in 19.2 MHz
# ticks, 64-bit, so awk and not $(( ))). aosd is the SoC's deep sleep (XO off), cxsd the
# CX rail collapse.
QSTATS=/sys/kernel/debug/qcom_stats
qstat() {
  [ -d "$QSTATS" ] || mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null
  [ -r "$QSTATS/$1" ] || { echo "0 0"; return; }
  awk '/^Count/{c=$2} /^Accumulated Duration/{d=$3} END{printf "%d %.3f\n", c, d/19200000}' "$QSTATS/$1"
}
