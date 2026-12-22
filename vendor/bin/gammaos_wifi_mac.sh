#!/vendor/bin/sh
# GammaOS: a Wi-Fi address of the console's own.
#
# The RG DDS carries no Wi-Fi address of its own: /vendor/firmware/wlan/qca_cld/qca6750/wlan_mac.bin
# points to /mnt/vendor/persist/qca6750/wlan_mac.bin, which is not there, and the driver then
# takes the chip maker's placeholder (00:03:7f:12:34:56). Every console had the same address:
# two of them on one network, or in one Wi-Fi Direct session (local multiplayer), collide.
#
# Once, before the driver starts, this writes that file with addresses made from the console's
# serial number: the first six bytes of its SHA-256, as a locally administered unicast address
# (first byte xxxxxx10), and the three that follow it for the driver's other interfaces (Wi-Fi
# Direct among them). A file that is there already is left alone, so a console that was given a
# real address keeps it, and the address never changes between boots.
D=/mnt/vendor/persist/qca6750
F=$D/wlan_mac.bin
[ -s $F ] && exit 0
S=$(getprop ro.serialno)
[ -n "$S" ] || S=$(getprop ro.boot.serialno)
[ -n "$S" ] || { log -t gammaos_wifi_mac "no serial number, the driver's own address stays"; exit 0; }
H=$(echo -n "$S" | sha256sum | cut -c1-12)
[ ${#H} = 12 ] || { log -t gammaos_wifi_mac "no hash of the serial, the driver's own address stays"; exit 0; }
B0=$(( (0x$(echo $H | cut -c1-2) & 0xfc) | 0x02 ))
MID=$(echo $H | cut -c3-10)
B5=$((0x$(echo $H | cut -c11-12)))
mkdir -p $D || exit 0
{
    i=0
    while [ $i -lt 4 ]; do
        printf 'Intf%dMacAddress=%02X%s%02X\n' $i $B0 "$(echo $MID | tr a-f A-F)" $(( (B5 + i) & 0xff ))
        i=$((i + 1))
    done
    echo END
} > $F.new && mv $F.new $F
chmod 0755 $D
chmod 0644 $F
log -t gammaos_wifi_mac "wrote $F for serial $S: $(head -1 $F)"
