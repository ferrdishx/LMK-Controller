#!/system/bin/sh
# A compact response for WebViews that limit command output size.
if [ "$1" = ram ]; then
    total= available=
    while read -r key value unit; do
        case "$key" in
            MemTotal:) total=$value ;;
            MemAvailable:) available=$value ;;
        esac
        [ -n "$total" ] && [ -n "$available" ] && break
    done < /proc/meminfo
    case "$total:$available" in
        *[!0-9:]*|:*|*:) echo 'RAM counters unavailable' >&2; exit 1 ;;
    esac
    printf '%s %s\n' "$total" "$available"
    exit 0
fi
# Read-only diagnostics; keep each response compact for the WebUI bridge.
if [ "$1" = diagnostics ]; then
    case "$2" in
        psi)
            if [ -r /proc/pressure/memory ]; then
                awk '/^some / { split($2,a,"="); split($5,b,"="); some=a[2]; some_total=b[2] } /^full / { split($2,a,"="); split($5,b,"="); full=a[2]; full_total=b[2] } END { printf "psi_some=%s|psi_full=%s|psi_some_total=%s|psi_full_total=%s\n",some,full,some_total,full_total }' /proc/pressure/memory
            else echo 'psi_supported=0'; fi ;;
        zram)
            for z in /sys/block/zram*; do
                [ -r "$z/mm_stat" ] || continue
                read -r original compressed physical rest < "$z/mm_stat"
                algo=$(sed -n 's/.*\[\([^]]*\)\].*/\1/p' "$z/comp_algorithm" 2>/dev/null)
                printf 'zram_device=%s|zram_data=%s|zram_compressed=%s|zram_physical=%s|zram_algorithm=%s\n' "${z##*/}" "$original" "$compressed" "$physical" "$algo"
                exit 0
            done
            echo 'zram_available=0' ;;
        lmkd)
            result=
            for prop in ro.lmk.use_psi ro.lmk.low ro.lmk.medium ro.lmk.critical ro.lmk.thrashing_limit ro.lmk.swap_util_max ro.lmk.kill_heaviest_task ro.lmk.psi_partial_stall_ms ro.lmk.psi_complete_stall_ms; do
                val=$(getprop "$prop" 2>/dev/null)
                [ -n "$val" ] && result="${result}${prop}=${val}|"
            done
            printf '%s\n' "${result%|}" ;;
        *) echo 'Unknown diagnostics group' >&2; exit 2 ;;
    esac
    exit 0
fi
if [ "$1" = snapshot ]; then
    file=/data/adb/lmk_controller/baseline.txt
    case "$2" in
        save)
            mkdir -p /data/adb/lmk_controller
            { date '+captured=%Y-%m-%dT%H:%M:%S%z';
              printf 'profile='; cat /data/adb/modules/lmk_controller_feerd/lmk_mode 2>/dev/null || echo none
              "$0" ram | awk '{print "ram_total=" $1; print "ram_available=" $2}'
              "$0" diagnostics psi
              "$0" diagnostics zram
            } > "$file" || exit 1
            chmod 600 "$file"; echo 'Snapshot saved' ;;
        read) if [ -r "$file" ]; then tr '\n' '|' < "$file"; printf '\n'; else echo 'No snapshot saved'; fi ;;
        *) exit 2 ;;
    esac
    exit 0
fi
if [ "$1" = whitelist-read ]; then
    file=/data/adb/modules/lmk_controller_feerd/whitelist
    if [ -r "$file" ]; then
        while IFS= read -r package; do
            case "$package" in ''|*'|'*) continue ;; esac
            printf '%s|' "$package"
        done < "$file"
    fi
    printf '\n'
    exit 0
fi
MODDIR=/data/adb/modules/lmk_controller_feerd
DATA_DIR=/data/adb/lmk_controller
LOGFILE="$DATA_DIR/service.log"
CONFIG_FILE="$MODDIR/lmk_mode"
SNAPSHOT="$DATA_DIR/original_state.conf"
mkdir -p "$DATA_DIR"
. "$MODDIR/common/psi_lmk.sh" || exit 1
svc_log() { echo "$(date '+%H:%M:%S') [CTRL] $*" >> "$LOGFILE"; }
update_module_description() {
    case "$1" in gamer) profile=Performance ;; stable) profile=Balanced ;; normal) profile=Multitasking ;; *) profile=Restored ;; esac
    case "$2" in psi_lmkd) backend='PSI LMKD' ;; classic_lmk) backend='Classic LMK' ;; legacy_lmkd) backend='Legacy LMKD' ;; *) backend=System ;; esac
    swap=$(cat /proc/sys/vm/swappiness 2>/dev/null)
    case "$swap" in ''|*[!0-9]*) swap=unknown ;; esac
    zram=$(sed -n 's/.*\[\([^]]*\)\].*/\1/p' /sys/block/zram0/comp_algorithm 2>/dev/null)
    [ -n "$zram" ] || zram=unavailable
    [ -f "$MODDIR/module.prop" ] && sed -i "s/^description=.*/description=Profile: $profile | Backend: $backend | Swappiness: $swap | ZRAM: $zram/" "$MODDIR/module.prop"
}
stop_monitors() {
    stop_psi_swappiness_monitor
    for pf in "$DATA_DIR/whitelist_monitor.pid"; do
        if [ -f "$pf" ]; then
            pid=$(cat "$pf")
            case "$pid" in *[!0-9]*|'') ;; *) kill "$pid" 2>/dev/null ;; esac
            rm -f "$pf"
        fi
    done
}
apply_profile() {
    MODE="$1"
    case "$MODE" in gamer|stable|normal) ;; *) echo 'Invalid profile'; return 2 ;; esac
    detect_kernel_type
    command -v resetprop >/dev/null 2>&1 || [ "$KERNEL_TYPE" = classic_lmk ] || { echo "resetprop missing"; return 1; }
    stop_monitors
    svc_log "Applying $MODE to $KERNEL_TYPE"
    RAM_MB=$(get_total_ram_mb)
    RAM_GB=$(get_total_ram_gb)
case "$KERNEL_TYPE" in
    psi_lmkd)
        svc_log "Activating PSI mode for lmkd"

        case "$MODE" in
            gamer)  apply_psi_props_gamer  ;;
            stable) apply_psi_props_stable ;;
            normal) apply_psi_props_normal ;;
        esac

        if [ "$MODE" = "gamer" ]; then
            configure_zram_compression "lz4"
        else
            configure_zram_compression "zstd" || configure_zram_compression "lz4"
        fi

        apply_zram_swappiness "$MODE"

        PSI_NOW=$(read_psi_pressure)
        svc_log "Initial PSI pressure (avg10): ${PSI_NOW}%"

        if [ "$MODE" != "gamer" ]; then
            case "$MODE" in
                stable) PSI_BASE_SWAP=100 ;;
                normal) PSI_BASE_SWAP=130 ;;
                *)      PSI_BASE_SWAP=100 ;;
            esac
            start_psi_swappiness_monitor "$PSI_BASE_SWAP" 60
        else
            svc_log "PSI monitor disabled in gamer mode"
        fi
        ;;

    legacy_lmkd)
        svc_log "FALLBACK: lmkd without PSI - applying legacy props"

        resetprop ro.lmk.use_psi false 2>/dev/null

        case "$MODE" in
            gamer)
                resetprop ro.lmk.low                 0
                resetprop ro.lmk.medium              200
                resetprop ro.lmk.critical            100
                resetprop ro.lmk.kill_heaviest_task  true
                resetprop ro.lmk.thrashing_limit     30
                resetprop ro.lmk.use_minfree_levels  false
                ;;
            stable)
                resetprop ro.lmk.low                 1001
                resetprop ro.lmk.medium              900
                resetprop ro.lmk.critical            800
                resetprop ro.lmk.kill_heaviest_task  false
                resetprop ro.lmk.thrashing_limit     100
                resetprop ro.lmk.use_minfree_levels  false
                ;;
            normal)
                resetprop ro.lmk.low                 1001
                resetprop ro.lmk.medium              800
                resetprop ro.lmk.critical            0
                resetprop ro.lmk.kill_heaviest_task  true
                resetprop ro.lmk.thrashing_limit     100
                resetprop ro.lmk.use_minfree_levels  false
                ;;
        esac

        _reinit_lmkd
        apply_zram_swappiness "$MODE"
        configure_zram_compression "lz4"
        ;;

    classic_lmk)
        svc_log "FALLBACK: classic LMK driver - applying adaptive minfree"
        apply_legacy_minfree "$MODE"
        apply_zram_swappiness "$MODE"
        configure_zram_compression "lz4"
        ;;

    *)
        svc_log "ERROR: unknown kernel type ($KERNEL_TYPE). No action taken."
        ;;
esac


    case "$KERNEL_TYPE" in
        classic_lmk)
            [ -r "$LMK_CLASSIC_NODE" ] && [ "$(cat "$LMK_CLASSIC_NODE")" != "" ] || { echo 'minfree readback failed'; return 1; } ;;
        psi_lmkd|legacy_lmkd)
            case "$MODE" in gamer) expected=0 ;; *) expected=1001 ;; esac
            [ "$(getprop ro.lmk.low)" = "$expected" ] || { echo 'LMKD property readback failed'; return 1; } ;;
        *) return 1 ;;
    esac
    [ -n "$(cat /proc/sys/vm/swappiness 2>/dev/null)" ] || { echo 'VM readback failed'; return 1; }
    printf '%s\n' "$MODE" > "$CONFIG_FILE" || return 1
    update_module_description "$MODE" "$KERNEL_TYPE"
    start_whitelist_monitor 20
    svc_log "Applied $MODE"
    echo "Applied $MODE ($KERNEL_TYPE)"
}
restore_original() {
    [ -r "$SNAPSHOT" ] || { echo 'Original snapshot missing'; return 1; }
    # Snapshot is generated at installation; only accepted numeric and kernel values are written.
    . "$SNAPSHOT"
    for entry in "swappiness:$ORIG_SWAPPINESS" "dirty_ratio:$ORIG_DIRTY_RATIO" "dirty_background_ratio:$ORIG_DIRTY_BG_RATIO" "vfs_cache_pressure:$ORIG_VFS_CACHE_PRESSURE"; do
        key=${entry%%:*}; val=${entry#*:}
        case "$val" in ''|*[!0-9]*) continue ;; esac
        [ -w "/proc/sys/vm/$key" ] && printf '%s\n' "$val" > "/proc/sys/vm/$key"
    done
    case "$ORIG_MINFREE" in ''|*[!0-9,]*) ;; *) [ -w "$LMK_CLASSIC_NODE" ] && printf '%s\n' "$ORIG_MINFREE" > "$LMK_CLASSIC_NODE" ;; esac
    for p in ro.lmk.low ro.lmk.medium ro.lmk.critical ro.lmk.use_psi ro.lmk.use_minfree_levels ro.lmk.kill_heaviest_task ro.lmk.thrashing_limit ro.lmk.thrashing_limit_decay ro.lmk.swap_util_max ro.lmk.psi_partial_stall_ms ro.lmk.psi_complete_stall_ms; do
        varname="ORIG_$(echo "$p" | tr '.' '_' | tr '[:lower:]' '[:upper:]')"
        eval "val=\${$varname}"
        if [ "$val" = '__unset__' ]; then resetprop --delete "$p" 2>/dev/null
        elif [ -n "$val" ]; then resetprop "$p" "$val" 2>/dev/null; fi
    done
    case "$ORIG_ZRAM_COMP" in lz4|zstd|lzo|lzo-rle|zlib|deflate|842) [ -w /sys/block/zram0/comp_algorithm ] && printf '%s\n' "$ORIG_ZRAM_COMP" > /sys/block/zram0/comp_algorithm 2>/dev/null ;; esac
    if pidof lmkd >/dev/null 2>&1; then _reinit_lmkd; fi
    rm -f "$CONFIG_FILE"
    detect_kernel_type
    update_module_description restored "$KERNEL_TYPE"
    svc_log 'Original state restored; boot profile disabled'
    echo 'Original state restored'
}
case "$1" in
    apply) apply_profile "$2" ;;
    restore) stop_monitors; restore_original ;;
    *) echo 'Usage: controller.sh apply gamer|stable|normal OR restore'; exit 2 ;;
esac
