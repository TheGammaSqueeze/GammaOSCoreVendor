#!/vendor/bin/sh
# GammaOS: bring USB adb up without system_server (debuggable builds).
#
# This vendor uses the USB gadget HAL (sys.usb.configfs=2), so nothing starts adbd
# or binds the gadget until system_server's UsbDeviceManager asks the HAL to, and
# on a first boot that is a minute or more away (odsign/odrefresh compile the boot
# classpath inside post-fs-data). Property triggers ("on property:apexd.status=...")
# are no help: init enables them only after the boot stage. So this runs as a
# service from post-fs and does the work itself: it waits for the adbd APEX to be
# activated, asks init to start adbd (init queues the start until the APEX configs
# are loaded), then binds only the adb function once adbd reports its endpoints
# ready. When system_server comes up the gadget HAL reconfigures the gadget as
# usual: it unlinks every "function*" entry and applies the normal set
# (persist.vendor.usb.config, adb = 18D1:4EE7), so adb drops for a moment and
# returns.

TAG=early_adb
G=/config/usb_gadget/g1
klog() { echo "$TAG: $*" > /dev/kmsg 2>/dev/null; }
up() { cut -d' ' -f1 /proc/uptime; }

# adbd started this early misses the environment init loads later in
# post-fs-data (BOOTCLASSPATH, DEX2OATBOOTCLASSPATH, SYSTEMSERVERCLASSPATH from
# derive_classpath). Its shells inherit that, and every app_process tool (svc,
# am, settings, monkey, uiautomator) aborts with "BOOTCLASSPATH ... must not be
# empty". Zygote is started after those exports, so its environment shows when
# they exist; a service started from then on gets them.
exports_loaded() {
    z=$(pidof zygote64 2>/dev/null || pidof zygote 2>/dev/null)
    [ -n "$z" ] && tr '\0' '\n' < "/proc/${z%% *}/environ" 2>/dev/null | grep -q '^BOOTCLASSPATH='
}
adbd_has_exports() {
    a=$(pidof adbd 2>/dev/null)
    [ -n "$a" ] && tr '\0' '\n' < "/proc/${a%% *}/environ" 2>/dev/null | grep -q '^BOOTCLASSPATH='
}
wait_ffs_ready() {
    i=0
    while [ "$(getprop sys.usb.ffs.ready)" != "1" ] && [ $i -lt 300 ]; do
        sleep 0.1
        i=$((i + 1))
    done
    [ "$(getprop sys.usb.ffs.ready)" = "1" ]
}
# Restart adbd so it carries the exports. adbd clears sys.usb.ffs.ready when it
# closes its endpoints and sets it again once the new instance opened them.
restart_adbd() {
    setprop sys.usb.ffs.ready 0
    setprop ctl.restart adbd
    wait_ffs_ready
}

[ "$(getprop ro.debuggable)" = "1" ] || exit 0
setprop vendor.gammaos.early_adb armed

# init.qcom.usb.rc builds the gadget and mounts the adb FunctionFS in its own
# post-fs block, which runs next to this service; make sure the pieces adbd needs
# exist either way. A second mkdir or mount of the same thing fails harmlessly.
grep -q ' /config ' /proc/mounts || mount -t configfs none /config
mkdir -p "$G/strings/0x409" "$G/configs/b.1/strings/0x409" "$G/functions/ffs.adb"
echo 0x0200 > "$G/bcdUSB"
echo "$(getprop ro.serialno)" > "$G/strings/0x409/serialnumber"
echo "$(getprop ro.product.manufacturer)" > "$G/strings/0x409/manufacturer"
echo "$(getprop ro.product.model)" > "$G/strings/0x409/product"
echo 900 > "$G/configs/b.1/MaxPower"
mkdir -p /dev/usb-ffs/adb
chown shell:system /dev/usb-ffs /dev/usb-ffs/adb 2>/dev/null
chmod 0770 /dev/usb-ffs/adb
grep -q ' /dev/usb-ffs/adb ' /proc/mounts || mount -t functionfs -o uid=2000,gid=1000,rmode=0770,fmode=0660 adb /dev/usb-ffs/adb

# the adbd APEX (apexd activates them in post-fs-data; init queues the start
# until the APEX configs are loaded)
i=0
while [ $i -lt 600 ]; do
    st=$(getprop apexd.status)
    if [ "$st" = "activated" ] || [ "$st" = "ready" ]; then
        break
    fi
    sleep 0.1
    i=$((i + 1))
done
if [ $i -ge 600 ]; then
    klog "gave up at $(up)s: apexd.status=$(getprop apexd.status)"
    exit 0
fi

# Never the dummy_udc.0 the GSI lists in sys.usb.all_controllers
ctrl=$(getprop vendor.usb.controller)
[ -n "$ctrl" ] || ctrl=$(getprop ro.boot.usbcontroller)
[ -n "$ctrl" ] || ctrl=a600000.dwc3

# Start adbd as soon as it can be started right: once the classpath exports
# exist (so its shells can run app_process tools), or once the UDC is there to
# bind to, whichever comes first. A normal boot loads the exports (zygote
# ~8.5 s) before the dwc3 core registers its UDC (~10 s), so adbd starts once
# with the full environment. A first boot reaches the UDC long before the
# exports (post-fs-data waits on odsign), so adbd starts without them, adb comes
# up early anyway and adbd is restarted once the exports exist (below).
i=0
while ! exports_loaded && [ ! -e "/sys/class/udc/$ctrl" ] && [ $i -lt 600 ]; do
    sleep 0.1
    i=$((i + 1))
done

klog "starting adbd at $(up)s (exports $(exports_loaded && echo loaded || echo pending))"
setprop ctl.start adbd

if ! wait_ffs_ready; then
    klog "adbd did not open its endpoints within 30 s (init.svc.adbd=$(getprop init.svc.adbd)); gadget left alone"
    exit 0
fi

# On this board the dwc3 core registers its UDC late (about 10 s, after the
# Type-C/PHY bring-up); binding before /sys/class/udc/<ctrl> exists fails.
i=0
while [ ! -e "/sys/class/udc/$ctrl" ] && [ $i -lt 300 ]; do
    sleep 0.1
    i=$((i + 1))
done
if [ ! -e "/sys/class/udc/$ctrl" ]; then
    klog "UDC $ctrl did not appear within 30 s; gadget left alone"
    exit 0
fi
echo none > "$G/UDC" 2>/dev/null
echo 0x18d1 > "$G/idVendor"
echo 0x4ee7 > "$G/idProduct"
echo adb > "$G/configs/b.1/strings/0x409/configuration"
# "function0": the gadget HAL only unlinks entries whose name contains "function"
# before applying its own set; any other name survives and breaks its own link.
# Plain ln -s: toybox's ln -f renames the old entry first and configfs refuses
# renames, so the link was never made and the UDC bind failed with no function.
rm -f "$G/configs/b.1/function0"
if ! err=$(ln -s "$G/functions/ffs.adb" "$G/configs/b.1/function0" 2>&1); then
    klog "function link failed: $err"
    exit 0
fi
if ! err=$(echo "$ctrl" > "$G/UDC" 2>&1); then
    klog "UDC bind failed: $err"
    exit 0
fi
# The gadget may have been built here as root. The gadget HAL runs as system and
# must be able to pull the UDC down and relink functions when it takes over,
# otherwise it fails ("Gadget cannot be pulled down") and adb stays off until a
# reboot.
chown -R system:usb "$G" 2>/dev/null
klog "adb bound to $ctrl at $(up)s"

# adbd started before the exports existed (first boot): restart it once as soon
# as they do; adb drops for a moment and comes back with working Java tools.
if ! adbd_has_exports; then
    i=0
    while ! exports_loaded && [ $i -lt 6000 ]; do
        sleep 0.1
        i=$((i + 1))
    done
    if exports_loaded; then
        klog "exports loaded after bind, restarting adbd at $(up)s"
        restart_adbd || klog "adbd did not come back after restart"
    else
        klog "classpath exports never appeared; adb shells cannot run app_process tools"
    fi
fi
setprop vendor.gammaos.early_adb done
