#!/system/bin/sh
#
# Xiaomi Surge MCA Intelligent Bypass Charging Daemon
# Full intelligent bypass automation:
# - Thermal cutoff and cooldown recovery
# - Automatic foreground game detection
# - Screen-on only bypass (resumes fast charging when phone is locked)
# - Configurable battery percentage limits
# Author: cramqin
#

MCA_NODE="/sys/class/xm_power/charger/charge_interface/charge_enable"
if [ ! -f "$MCA_NODE" ]; then
    MCA_NODE="/sys/devices/platform/soc/soc:mca_charge_interface/charge_enable"
fi

BATTERY_CURRENT="/sys/class/power_supply/battery/current_now"
BATTERY_CAPACITY="/sys/class/power_supply/battery/capacity"
BATTERY_TEMP="/sys/class/power_supply/battery/temp"
BATTERY_STATUS="/sys/class/power_supply/battery/status"
USB_ONLINE="/sys/class/power_supply/usb/online"

CONFIG_FILE="/data/adb/xm_bypass/xm_bypass.conf"
MODULE_CONFIG="/data/adb/modules/xiaomi_mca_bypass/config/xm_bypass.conf"

cleanup() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Caught signal, restoring normal charging..."
    if [ -f "$MCA_NODE" ]; then
        echo "bypass all 1" > "$MCA_NODE" 2>/dev/null
        echo "test all 1" > "$MCA_NODE" 2>/dev/null
    fi
    exit 0
}

trap cleanup INT TERM HUP

echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Xiaomi Surge MCA Smart Bypass Daemon starting..."

# State tracking: 1 = bypass active (0 mA), 0 = normal charging active
CURRENT_BYPASS_STATE=-1
LAST_REASON=""

is_screen_on() {
    local wake=$(dumpsys power 2>/dev/null | grep -m 1 "mWakefulness=")
    case "$wake" in
        *Awake*|*mWakefulness=1*)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

get_focused_pkg() {
    local focus=$(dumpsys window 2>/dev/null | grep -m 1 "mCurrentFocus")
    echo "$focus" | awk -F'/' '{print $1}' | awk '{print $NF}'
}

is_game_active() {
    local cur_pkg="$1"
    [ -z "$cur_pkg" ] && return 1

    # 1. Check custom user whitelist first
    local old_ifs="$IFS"
    IFS=","
    for game in $GAME_LIST; do
        game=$(echo "$game" | tr -d ' ')
        if [ "$cur_pkg" = "$game" ]; then
            IFS="$old_ifs"
            return 0
        fi
    done
    IFS="$old_ifs"

    # 2. Automatic Android GameManager analysis (zero configuration needed)
    if cmd game list-modes "$cur_pkg" >/dev/null 2>&1; then
        return 0
    fi

    # 3. Automatic Xiaomi HyperOS Game Turbo list check
    local miui_games=$(settings get system perf_proc_game_List 2>/dev/null)
    case "$miui_games" in
        *"$cur_pkg"*)
            return 0
            ;;
    esac

    return 1
}

while true; do
    # Defaults
    AUTO_BYPASS_ENABLED=1
    ONLY_SCREEN_ON=1
    GAME_BYPASS_ENABLED=1
    GAME_LIST="com.miHoYo.GenshinImpact,com.miHoYo.hkrpg,com.HoYoverse.Nap,com.mobile.legends,com.dts.freefireth,com.tencent.tmgp.pubgmhd,com.riotgames.league.wildrift,com.kurogame.wutheringwaves.global"
    CHARGE_LIMIT_ENABLED=1
    CHARGE_LIMIT=80
    RESUME_LIMIT=75
    TEMP_TRIGGER_ENABLED=1
    TEMP_LIMIT=420
    TEMP_RESUME=380
    CHECK_INTERVAL_CHARGING=3
    CHECK_INTERVAL_DISCHARGING=30

    # Load user config dynamically
    if [ -f "$CONFIG_FILE" ]; then
        . "$CONFIG_FILE"
    elif [ -f "$MODULE_CONFIG" ]; then
        . "$MODULE_CONFIG"
    fi

    if [ "$AUTO_BYPASS_ENABLED" != "1" ]; then
        sleep "$CHECK_INTERVAL_DISCHARGING"
        continue
    fi

    USB_ON=$(cat "$USB_ONLINE" 2>/dev/null || echo 0)

    # 1. USB disconnected check
    if [ "$USB_ON" != "1" ]; then
        rm -f /data/adb/xm_bypass/manual_override 2>/dev/null
        if [ "$CURRENT_BYPASS_STATE" -eq 1 ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Charger disconnected. Resetting bypass vote."
            echo "bypass all 1" > "$MCA_NODE" 2>/dev/null
            echo "test all 1" > "$MCA_NODE" 2>/dev/null
            CURRENT_BYPASS_STATE=0
            LAST_REASON=""
        fi
        sleep "$CHECK_INTERVAL_DISCHARGING"
        continue
    fi

    # 1.5 Manual Override Check (respect user's manual ON/OFF toggle)
    MANUAL_OVERRIDE=$(cat /data/adb/xm_bypass/manual_override 2>/dev/null || echo "none")
    if [ "$MANUAL_OVERRIDE" = "force_on" ]; then
        if [ "$CURRENT_BYPASS_STATE" != "1" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Manual override active: Holding bypass ON."
            echo "bypass all 0" > "$MCA_NODE" 2>/dev/null
            echo "test all 0" > "$MCA_NODE" 2>/dev/null
            CURRENT_BYPASS_STATE=1
            LAST_REASON="Manual Override ON"
        fi
        sleep "$CHECK_INTERVAL_CHARGING"
        continue
    fi

    if [ "$MANUAL_OVERRIDE" = "force_off" ]; then
        if [ "$CURRENT_BYPASS_STATE" != "0" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Manual override active: Holding normal charging."
            echo "bypass all 1" > "$MCA_NODE" 2>/dev/null
            echo "test all 1" > "$MCA_NODE" 2>/dev/null
            CURRENT_BYPASS_STATE=0
            LAST_REASON="Manual Override OFF"
        fi
        sleep "$CHECK_INTERVAL_CHARGING"
        continue
    fi

    # 2. Screen state check
    if [ "$ONLY_SCREEN_ON" = "1" ]; then
        if ! is_screen_on; then
            # Screen is OFF: allow full charging while phone is asleep/locked
            if [ "$CURRENT_BYPASS_STATE" -eq 1 ]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Screen is OFF. Resuming fast charging for screen-off charging."
                echo "bypass all 1" > "$MCA_NODE" 2>/dev/null
                echo "test all 1" > "$MCA_NODE" 2>/dev/null
                CURRENT_BYPASS_STATE=0
                LAST_REASON=""
            fi
            sleep 5
            continue
        fi
    fi

    CAP=$(cat "$BATTERY_CAPACITY" 2>/dev/null || echo 0)
    TEMP=$(cat "$BATTERY_TEMP" 2>/dev/null || echo 0)
    FOCUSED_PKG=$(get_focused_pkg)

    SHOULD_BYPASS=0
    REASON=""

    # 3. Check Game Detection
    if [ "$GAME_BYPASS_ENABLED" = "1" ] && is_game_active "$FOCUSED_PKG"; then
        SHOULD_BYPASS=1
        REASON="Gaming detected (Active: $FOCUSED_PKG)"
    fi

    # 4. Check Thermal Trigger
    if [ "$SHOULD_BYPASS" -eq 0 ] && [ "$TEMP_TRIGGER_ENABLED" = "1" ]; then
        if [ "$TEMP" -ge "$TEMP_LIMIT" ]; then
            SHOULD_BYPASS=1
            REASON="Thermal cutoff triggered ($((TEMP / 10)).$((TEMP % 10))°C >= $((TEMP_LIMIT / 10)).$((TEMP_LIMIT % 10))°C)"
        fi
    fi

    # 5. Check Battery Percentage Limit
    if [ "$SHOULD_BYPASS" -eq 0 ] && [ "$CHARGE_LIMIT_ENABLED" = "1" ]; then
        if [ "$CAP" -ge "$CHARGE_LIMIT" ]; then
            SHOULD_BYPASS=1
            REASON="Battery limit reached (${CAP}% >= ${CHARGE_LIMIT}%)"
        fi
    fi

    # 6. Apply Decision
    if [ "$SHOULD_BYPASS" -eq 1 ]; then
        if [ "$CURRENT_BYPASS_STATE" != "1" ] || [ "$LAST_REASON" != "$REASON" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Activating bypass: $REASON"
            echo "bypass all 0" > "$MCA_NODE" 2>/dev/null
            echo "test all 0" > "$MCA_NODE" 2>/dev/null
            CURRENT_BYPASS_STATE=1
            LAST_REASON="$REASON"
        fi
    else
        # Conditions for resuming normal charging
        CAN_RESUME=1

        # If temperature is still above recovery threshold, stay in bypass
        if [ "$TEMP_TRIGGER_ENABLED" = "1" ] && [ "$TEMP" -gt "$TEMP_RESUME" ] && [ "$CURRENT_BYPASS_STATE" -eq 1 ]; then
            CAN_RESUME=0
        fi

        # If capacity is still between resume_limit and charge_limit while bypass was active, stay in bypass
        if [ "$CHARGE_LIMIT_ENABLED" = "1" ] && [ "$CAP" -gt "$RESUME_LIMIT" ] && [ "$CURRENT_BYPASS_STATE" -eq 1 ]; then
            CAN_RESUME=0
        fi

        if [ "$CAN_RESUME" -eq 1 ] && [ "$CURRENT_BYPASS_STATE" != "0" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Conditions cleared. Resuming fast charging (Battery: ${CAP}%, Temp: $((TEMP / 10)).$((TEMP % 10))°C)"
            echo "bypass all 1" > "$MCA_NODE" 2>/dev/null
            echo "test all 1" > "$MCA_NODE" 2>/dev/null
            CURRENT_BYPASS_STATE=0
            LAST_REASON=""
        fi
    fi

    sleep "$CHECK_INTERVAL_CHARGING"
done
