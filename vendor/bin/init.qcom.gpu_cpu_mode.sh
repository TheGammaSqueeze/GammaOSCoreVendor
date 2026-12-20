#! /vendor/bin/sh
#
# CPU/GPU mode control (Cliffs / pineapple)
# persist.sys.cpu.mode / persist.vendor.cpu.mode:
#   0 - balanced
#   1 - performance
#   2 - high performance
#
# Topology 3_4_1: cpu0-2(policy0) cpu3-6(policy3) cpu7(policy7)
# Freq/GPU from device adb probe (SG6275P cliffs).

export PATH=/vendor/bin

if [ -n "$1" ]; then
	PARAM="$1"
else
	PARAM=`getprop persist.vendor.cpu.mode`
fi

case "$PARAM" in
	0|1|2)
		;;
	*)
		echo "Invalid cpu mode '$PARAM', expected 0-2"
		exit 1
		;;
esac

case $PARAM in
	0)
		echo "Applying balanced mode..."
		echo 0 > /proc/sys/walt/sched_boost
		echo walt > /sys/devices/system/cpu/cpufreq/policy0/scaling_governor
		echo walt > /sys/devices/system/cpu/cpufreq/policy3/scaling_governor
		echo walt > /sys/devices/system/cpu/cpufreq/policy7/scaling_governor
		echo 1017600 > /sys/devices/system/cpu/cpu0/cpufreq/scaling_min_freq
		echo 1497600 > /sys/devices/system/cpu/cpu3/cpufreq/scaling_min_freq
		echo 1651200 > /sys/devices/system/cpu/cpu7/cpufreq/scaling_min_freq
		echo 1900800 > /sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq
		echo 2611200 > /sys/devices/system/cpu/cpufreq/policy3/scaling_max_freq
		echo 2803200 > /sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq
		echo 6 > /sys/class/kgsl/kgsl-3d0/min_pwrlevel
		echo 0 > /sys/class/kgsl/kgsl-3d0/max_pwrlevel
		echo 255000000 > /sys/class/kgsl/kgsl-3d0/devfreq/min_freq
		echo 950000000 > /sys/class/kgsl/kgsl-3d0/devfreq/max_freq
		echo 768000 > /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:gold/min_freq
		;;
	1)
		echo "Applying performance mode..."
		echo 0 > /proc/sys/walt/sched_boost
		echo 1228800 > /sys/devices/system/cpu/cpu0/cpufreq/scaling_min_freq
		echo 1497600 > /sys/devices/system/cpu/cpu3/cpufreq/scaling_min_freq
		echo 1651200 > /sys/devices/system/cpu/cpu7/cpufreq/scaling_min_freq
		echo 1900800 > /sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq
		echo 2611200 > /sys/devices/system/cpu/cpufreq/policy3/scaling_max_freq
		echo 2803200 > /sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq
		echo 3 > /sys/class/kgsl/kgsl-3d0/min_pwrlevel
		echo 0 > /sys/class/kgsl/kgsl-3d0/max_pwrlevel
		echo 255000000 > /sys/class/kgsl/kgsl-3d0/devfreq/min_freq
		echo 950000000 > /sys/class/kgsl/kgsl-3d0/devfreq/max_freq
		echo 768000 > /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:gold/min_freq
		echo walt > /sys/devices/system/cpu/cpufreq/policy0/scaling_governor
		echo walt > /sys/devices/system/cpu/cpufreq/policy3/scaling_governor
		echo walt > /sys/devices/system/cpu/cpufreq/policy7/scaling_governor
		;;
	2)
		echo "Applying high performance mode..."
		echo 0 > /proc/sys/walt/sched_boost
		echo 1708800 > /sys/devices/system/cpu/cpu0/cpufreq/scaling_min_freq
		echo 2611200 > /sys/devices/system/cpu/cpu3/cpufreq/scaling_min_freq
		echo 2803200 > /sys/devices/system/cpu/cpu7/cpufreq/scaling_min_freq
		echo 1900800 > /sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq
		echo 2611200 > /sys/devices/system/cpu/cpufreq/policy3/scaling_max_freq
		echo 2803200 > /sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq
		echo 1 > /sys/class/kgsl/kgsl-3d0/min_pwrlevel
		echo 0 > /sys/class/kgsl/kgsl-3d0/max_pwrlevel
		echo 255000000 > /sys/class/kgsl/kgsl-3d0/devfreq/min_freq
		echo 950000000 > /sys/class/kgsl/kgsl-3d0/devfreq/max_freq
		echo 2092000 > /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:gold/min_freq
		echo walt > /sys/devices/system/cpu/cpufreq/policy0/scaling_governor
		echo walt > /sys/devices/system/cpu/cpufreq/policy3/scaling_governor
		echo walt > /sys/devices/system/cpu/cpufreq/policy7/scaling_governor
		;;
esac

echo "CPU/GPU mode configuration completed: $PARAM"
