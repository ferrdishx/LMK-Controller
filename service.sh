#!/system/bin/sh
MODDIR=/data/adb/modules/lmk_controller_feerd
CONFIG="$MODDIR/lmk_mode"
i=0
while [ "$(getprop sys.boot_completed)" != 1 ] && [ "$i" -lt 30 ]; do sleep 2; i=$((i+1)); done
[ -r "$CONFIG" ] || exit 0
MODE=$(cat "$CONFIG")
case "$MODE" in gamer|stable|normal) "$MODDIR/controller.sh" apply "$MODE" >> /data/adb/lmk_controller/service.log 2>&1 ;; esac
