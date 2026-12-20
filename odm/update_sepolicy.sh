#!/usr/bin/env bash
# Regenerate odm/selinux/: the precompiled SELinux policy for the GammaOS
# system image booted on the Brick Pro U, compiled on the console with init's
# exact secilc arguments (system/core/init/selinux.cpp), plus the three hash
# files init compares against the system's own.
#
# Why: first-stage init loads /odm/etc/selinux/precompiled_sepolicy only when
# its plat/system_ext/product hashes match the booted system; TrimUI's were for
# their stock system, so init compiled the whole policy on every boot (0.86 s).
#
# Rerun after a system build that changes the platform policy, AND after any
# change to this vendor's policy (vendor_sepolicy.cil): init only checks the
# platform hashes, so a stale vendor part would load without a warning.
# Then: bash odm/build_odm.sh, flash out/odm.img (fastbootd: flash odm).
# Usage: bash odm/update_sepolicy.sh [adb serial]
set -euo pipefail
cd "$(dirname "$0")"
SER="${1:-59ff74ac}"
ADB="adb -s $SER"
# init's compile-time SEPOLICY_VERSION (system/core/init/Android.bp)
VER=30
V=$($ADB shell cat /vendor/etc/selinux/plat_sepolicy_vers.txt | tr -d '\r')
$ADB shell "set -e; cd /data/local/tmp && rm -rf sepol_out && mkdir sepol_out && args='' &&
  for f in /system/etc/selinux/mapping/$V.compat.cil /system_ext/etc/selinux/system_ext_sepolicy.cil \
           /system_ext/etc/selinux/mapping/$V.cil /system_ext/etc/selinux/mapping/$V.compat.cil \
           /product/etc/selinux/product_sepolicy.cil /product/etc/selinux/mapping/$V.cil \
           /vendor/etc/selinux/plat_pub_versioned.cil /vendor/etc/selinux/vendor_sepolicy.cil \
           /odm/etc/selinux/odm_sepolicy.cil; do if [ -e \$f ]; then args=\"\$args \$f\"; fi; done &&
  secilc /system/etc/selinux/plat_sepolicy.cil -m -M true -G -N -c $VER /system/etc/selinux/mapping/$V.cil \
         -o sepol_out/precompiled_sepolicy -f /dev/null \$args &&
  for h in plat:system system_ext:system_ext product:product; do
    n=\${h%%:*}; p=\${h#*:}
    src=/\$p/etc/selinux/\${n}_sepolicy_and_mapping.sha256
    [ -e \$src ] || src=/system/\$p/etc/selinux/\${n}_sepolicy_and_mapping.sha256
    if [ -e \$src ]; then cp \$src sepol_out/precompiled_sepolicy.\${n}_sepolicy_and_mapping.sha256; fi
  done"
for f in precompiled_sepolicy precompiled_sepolicy.plat_sepolicy_and_mapping.sha256 \
         precompiled_sepolicy.system_ext_sepolicy_and_mapping.sha256 \
         precompiled_sepolicy.product_sepolicy_and_mapping.sha256; do
  rm -f "selinux/$f"
  $ADB shell "[ -e /data/local/tmp/sepol_out/$f ]" && $ADB exec-out cat "/data/local/tmp/sepol_out/$f" > "selinux/$f"
done
ls -l selinux/
