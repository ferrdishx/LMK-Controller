#!/system/bin/sh
MODDIR=/data/adb/modules/lmk_controller_feerd
"$MODDIR/controller.sh" restore >> /data/adb/lmk_controller/uninstall.log 2>&1
rm -f /data/adb/service.d/lmk_controller.sh
