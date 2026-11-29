#!/system/bin/sh
#
# Xiaomi Surge MCA Intelligent Bypass Charging Daemon
# Full intelligent bypass automation:
# - Thermal cutoff and cooldown recovery
# - Automatic foreground game detection
# - Screen-on only bypass (resumes fast charging when phone is locked)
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
trap ':' USR1

echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Xiaomi Surge MCA Smart Bypass Daemon starting..."

# State tracking: 1 = bypass active (0 mA), 0 = normal charging active
CURRENT_BYPASS_STATE=-1
LAST_REASON=""
THERMAL_CUTOFF_ACTIVE=0
BATTERY_TARGET_ACTIVE=0
LAST_BATTERY_LEVEL_CONFIG=-1
PREV_USB_ON=-1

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
    TEMP_TRIGGER_ENABLED=1
    TEMP_LIMIT=420
    TEMP_RESUME=380
    BATTERY_BYPASS_ENABLED=0
    BATTERY_BYPASS_LEVEL=80
    CHECK_INTERVAL_CHARGING=3
    CHECK_INTERVAL_DISCHARGING=30

    # Load user config dynamically
    if [ -f "$CONFIG_FILE" ]; then
        . "$CONFIG_FILE"
    elif [ -f "$MODULE_CONFIG" ]; then
        . "$MODULE_CONFIG"
    fi

    if [ "$AUTO_BYPASS_ENABLED" != "1" ]; then
        sleep "$CHECK_INTERVAL_DISCHARGING" & wait $! 2>/dev/null
        continue
    fi

    USB_ON=$(cat "$USB_ONLINE" 2>/dev/null || echo 0)

    # 1. USB disconnected check
    if [ "$USB_ON" != "1" ]; then
        rm -f /data/adb/xm_bypass/manual_override 2>/dev/null
        BATTERY_TARGET_ACTIVE=0
        THERMAL_CUTOFF_ACTIVE=0
        if [ "$CURRENT_BYPASS_STATE" != "0" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Charger disconnected. Resetting bypass vote."
            echo "bypass all 1" > "$MCA_NODE" 2>/dev/null
            echo "test all 1" > "$MCA_NODE" 2>/dev/null
            CURRENT_BYPASS_STATE=0
            LAST_REASON=""
        fi
        PREV_USB_ON=0
        sleep "$CHECK_INTERVAL_DISCHARGING" & wait $! 2>/dev/null
        continue
    fi

    # USB connected transition
    if [ "$PREV_USB_ON" != "1" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Charger connected. Initializing hardware voter."
        echo "bypass all 1" > "$MCA_NODE" 2>/dev/null
        echo "test all 1" > "$MCA_NODE" 2>/dev/null
        CURRENT_BYPASS_STATE=0
        PREV_USB_ON=1
    fi

    CAP=$(cat "$BATTERY_CAPACITY" 2>/dev/null || echo 0)
    TEMP=$(cat "$BATTERY_TEMP" 2>/dev/null || echo 0)

    # 1.8 Battery Pass-Through Target state calculation
    if [ "$BATTERY_BYPASS_ENABLED" = "1" ]; then
        # If user changed target percentage and new target is higher than current battery level,
        # immediately disengage target active state to allow charging up to the new target.
        if [ "$BATTERY_BYPASS_LEVEL" != "$LAST_BATTERY_LEVEL_CONFIG" ]; then
            if [ "$CAP" -lt "$BATTERY_BYPASS_LEVEL" ]; then
                BATTERY_TARGET_ACTIVE=0
            fi
            LAST_BATTERY_LEVEL_CONFIG="$BATTERY_BYPASS_LEVEL"
        fi

        if [ "$CAP" -ge "$BATTERY_BYPASS_LEVEL" ]; then
            BATTERY_TARGET_ACTIVE=1
        elif [ "$BATTERY_TARGET_ACTIVE" -eq 1 ] && [ "$CAP" -ge "$(( BATTERY_BYPASS_LEVEL - 2 ))" ]; then
            # Hysteresis: retain pass-through if capacity is within 2% below target
            BATTERY_TARGET_ACTIVE=1
        else
            BATTERY_TARGET_ACTIVE=0
        fi
    else
        BATTERY_TARGET_ACTIVE=0
        LAST_BATTERY_LEVEL_CONFIG="$BATTERY_BYPASS_LEVEL"
    fi

    # 1.9 Thermal Cutoff & Cooldown Recovery state calculation
    if [ "$TEMP_TRIGGER_ENABLED" = "1" ]; then
        if [ "$TEMP" -ge "$TEMP_LIMIT" ]; then
            THERMAL_CUTOFF_ACTIVE=1
        elif [ "$THERMAL_CUTOFF_ACTIVE" -eq 1 ] && [ "$TEMP" -le "$TEMP_RESUME" ]; then
            THERMAL_CUTOFF_ACTIVE=0
        fi
    else
        THERMAL_CUTOFF_ACTIVE=0
    fi

    # 2. Screen state check (when ONLY_SCREEN_ON is enabled)
    # If battery pass-through target is reached, bypass MUST stay active even with screen OFF!
    if [ "$ONLY_SCREEN_ON" = "1" ] && [ "$BATTERY_TARGET_ACTIVE" -eq 0 ]; then
        if ! is_screen_on; then
            # Screen is OFF: allow full charging while phone is asleep/locked
            if [ "$CURRENT_BYPASS_STATE" != "0" ]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Screen is OFF. Resuming fast charging while screen is locked."
                echo "bypass all 1" > "$MCA_NODE" 2>/dev/null
                echo "test all 1" > "$MCA_NODE" 2>/dev/null
                CURRENT_BYPASS_STATE=0
                LAST_REASON=""
            fi
            sleep 3 & wait $! 2>/dev/null
            continue
        fi
    fi

    # 3. Manual Override Check (respect user's manual ON/OFF toggle when screen is awake)
    MANUAL_OVERRIDE=$(cat /data/adb/xm_bypass/manual_override 2>/dev/null || echo "none")
    if [ "$MANUAL_OVERRIDE" = "force_on" ]; then
        if [ "$CURRENT_BYPASS_STATE" != "1" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Manual override active: Holding bypass ON."
            echo "bypass all 0" > "$MCA_NODE" 2>/dev/null
            echo "test all 0" > "$MCA_NODE" 2>/dev/null
            CURRENT_BYPASS_STATE=1
            LAST_REASON="Manual Override ON"
        fi
        sleep "$CHECK_INTERVAL_CHARGING" & wait $! 2>/dev/null
        continue
    fi

    FOCUSED_PKG=$(get_focused_pkg)

    SHOULD_BYPASS=0
    REASON=""

    # 4. Check Battery Pass-Through Target (highest priority automation)
    if [ "$BATTERY_TARGET_ACTIVE" -eq 1 ]; then
        SHOULD_BYPASS=1
        REASON="Battery target reached (${CAP}% >= ${BATTERY_BYPASS_LEVEL}%)"
    fi

    # 5. Check Thermal Trigger & Cooldown
    if [ "$SHOULD_BYPASS" -eq 0 ] && [ "$THERMAL_CUTOFF_ACTIVE" -eq 1 ]; then
        SHOULD_BYPASS=1
        if [ "$TEMP" -ge "$TEMP_LIMIT" ]; then
            REASON="Thermal cutoff triggered ($((TEMP / 10)).$((TEMP % 10))°C >= $((TEMP_LIMIT / 10)).$((TEMP_LIMIT % 10))°C)"
        else
            REASON="Thermal cooldown in progress ($((TEMP / 10)).$((TEMP % 10))°C > $((TEMP_RESUME / 10)).$((TEMP_RESUME % 10))°C)"
        fi
    fi

    # 6. Check Game Detection
    if [ "$SHOULD_BYPASS" -eq 0 ] && [ "$GAME_BYPASS_ENABLED" = "1" ] && is_game_active "$FOCUSED_PKG"; then
        SHOULD_BYPASS=1
        REASON="Gaming detected (Active: $FOCUSED_PKG)"
    fi

    # 7. Apply Decision
    if [ "$SHOULD_BYPASS" -eq 1 ]; then
        if [ "$CURRENT_BYPASS_STATE" != "1" ] || [ "$LAST_REASON" != "$REASON" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Activating bypass: $REASON"
            echo "bypass all 0" > "$MCA_NODE" 2>/dev/null
            echo "test all 0" > "$MCA_NODE" 2>/dev/null
            CURRENT_BYPASS_STATE=1
            LAST_REASON="$REASON"
        fi
    else
        if [ "$CURRENT_BYPASS_STATE" != "0" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Conditions cleared. Resuming fast charging (Battery: ${CAP}%, Temp: $((TEMP / 10)).$((TEMP % 10))°C)"
            echo "bypass all 1" > "$MCA_NODE" 2>/dev/null
            echo "test all 1" > "$MCA_NODE" 2>/dev/null
            CURRENT_BYPASS_STATE=0
            LAST_REASON=""
        fi
    fi

    sleep "$CHECK_INTERVAL_CHARGING" & wait $! 2>/dev/null
done
