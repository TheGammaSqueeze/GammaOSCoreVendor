#!/vendor/bin/sh
# GammaOS: a Wi-Fi address of the console's own.
#
# The console carries no Wi-Fi address: the driver's wlan_mac.bin points to
# /mnt/vendor/persist/wlan_mac.bin, which is not there, and the driver then makes up a new
# address (00:03:7f:12:xx:xx) at every boot, so a router gives the console another IP address
# each time.
#
# Once, before the driver asks for it, this writes that file with addresses made from the
# console's serial number: the first six bytes of its SHA-256 as a locally administered unicast
# address (first byte xxxxxx10), and the three that follow it for the driver's other interfaces
# (Wi-Fi Direct among them). A file that is there already is left alone.
F=/mnt/vendor/persist/wlan_mac.bin
[ -s $F ] && exit 0
S=$(getprop ro.serialno)
[ -n "$S" ] || S=$(getprop ro.boot.serialno)
[ -n "$S" ] || { log -t gammaos_wifi_mac "no serial number, the driver's own address stays"; exit 0; }
H=$(echo -n "$S" | sha256sum | cut -c1-12)
[ ${#H} = 12 ] || { log -t gammaos_wifi_mac "no hash of the serial, the driver's own address stays"; exit 0; }
B0=$(( (0x$(echo $H | cut -c1-2) & 0xfc) | 0x02 ))
MID=$(echo $H | cut -c3-10 | tr a-f A-F)
B5=$((0x$(echo $H | cut -c11-12)))
{
    i=0
    while [ $i -lt 4 ]; do
        printf 'Intf%dMacAddress=%02X%s%02X\n' $i $B0 "$MID" $(( (B5 + i) & 0xff ))
        i=$((i + 1))
    done
    echo END
} > $F.new && chmod 0644 $F.new && sync $F.new && mv $F.new $F || { rm -f $F.new; exit 1; }
log -t gammaos_wifi_mac "wrote $F: $(head -1 $F)"
