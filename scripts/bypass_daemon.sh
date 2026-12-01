#!/system/bin/sh
#
# Xiaomi Surge MCA Intelligent Bypass Charging Daemon
# Full intelligent bypass automation:
# - Isolated thermal cutoff and cooldown recovery state machine
# - Event-cached foreground game detection (zero polling overhead)
# - Battery target pass-through (operates even with screen OFF)
# - Screen-on only bypass with full charging while locked
# Author: cramqin
#

SCRIPT_DIR="$(dirname "$0")"
if [ -f "$SCRIPT_DIR/xm_lib.sh" ]; then
    . "$SCRIPT_DIR/xm_lib.sh"
elif [ -f "/data/adb/modules/xiaomi_mca_bypass/scripts/xm_lib.sh" ]; then
    . "/data/adb/modules/xiaomi_mca_bypass/scripts/xm_lib.sh"
else
    echo "[!] Error: xm_lib.sh not found."
    exit 1
fi

cleanup() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Caught signal, restoring normal charging..."
    hw_set_bypass_off
    exit 0
}

trap cleanup INT TERM HUP
trap ':' USR1

echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Xiaomi Surge MCA Smart Bypass Daemon starting..."

# State tracking initialized from live hardware state (prevents false logs on restart)
if hw_is_bypassed; then
    CURRENT_BYPASS_STATE=1
    LAST_REASON="Already active in hardware"
else
    CURRENT_BYPASS_STATE=0
    LAST_REASON=""
fi

THERMAL_CUTOFF_ACTIVE=0
BATTERY_TARGET_ACTIVE=0
LAST_BATTERY_LEVEL_CONFIG=-1
PREV_USB_ON=-1

# Cache focused package to prevent repeated cmd game list-modes spawns
CACHED_FOCUSED_PKG=""
CACHED_IS_GAME=1

is_game_cached() {
    local cur_pkg="$1"
    [ -z "$cur_pkg" ] && return 1

    if [ "$cur_pkg" = "$CACHED_FOCUSED_PKG" ]; then
        return "$CACHED_IS_GAME"
    fi

    local is_game=1
    # 1. Check custom user whitelist first
    local old_ifs="$IFS"
    IFS=","
    for game in $GAME_LIST; do
        game=$(echo "$game" | tr -d ' ')
        if [ "$cur_pkg" = "$game" ]; then
            is_game=0
            break
        fi
    done
    IFS="$old_ifs"

    # 2. Android GameManager mode analysis (zero configuration needed)
    if [ "$is_game" -ne 0 ] && cmd game list-modes "$cur_pkg" >/dev/null 2>&1; then
        is_game=0
    fi

    # 3. Xiaomi HyperOS Game Turbo list check
    if [ "$is_game" -ne 0 ]; then
        local miui_games=$(settings get system perf_proc_game_List 2>/dev/null)
        case "$miui_games" in
            *"$cur_pkg"*)
                is_game=0
                ;;
        esac
    fi

    CACHED_FOCUSED_PKG="$cur_pkg"
    CACHED_IS_GAME="$is_game"
    return "$is_game"
}

while true; do
    load_config

    if [ "$AUTO_BYPASS_ENABLED" != "1" ]; then
        sleep "$CHECK_INTERVAL_DISCHARGING" & wait $! 2>/dev/null
        continue
    fi

    USB_ON=$(cat "$USB_ONLINE" 2>/dev/null || echo 0)

    # 1. USB disconnected handling
    if [ "$USB_ON" != "1" ]; then
        rm -f "$MANUAL_OVERRIDE_FILE" 2>/dev/null
        BATTERY_TARGET_ACTIVE=0
        THERMAL_CUTOFF_ACTIVE=0
        if [ "$CURRENT_BYPASS_STATE" != "0" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Charger disconnected. Resetting bypass vote."
            hw_set_bypass_off
            CURRENT_BYPASS_STATE=0
            LAST_REASON=""
        fi
        PREV_USB_ON=0
        sleep "$CHECK_INTERVAL_DISCHARGING" & wait $! 2>/dev/null
        continue
    fi

    # USB connected transition: ensure voters are clean for fresh charging session
    if [ "$PREV_USB_ON" != "1" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Charger connected. Initializing hardware voter."
        hw_set_bypass_off
        CURRENT_BYPASS_STATE=0
        PREV_USB_ON=1
    fi

    CAP=$(cat "$BATTERY_CAPACITY" 2>/dev/null || echo 0)
    TEMP=$(cat "$BATTERY_TEMP" 2>/dev/null || echo 0)

    # 1.8 Battery Pass-Through Target state calculation
    if [ "$BATTERY_BYPASS_ENABLED" = "1" ]; then
        # If target percentage was changed higher than current capacity, exit pass-through immediately
        if [ "$BATTERY_BYPASS_LEVEL" != "$LAST_BATTERY_LEVEL_CONFIG" ]; then
            if [ "$CAP" -lt "$BATTERY_BYPASS_LEVEL" ]; then
                BATTERY_TARGET_ACTIVE=0
            fi
            LAST_BATTERY_LEVEL_CONFIG="$BATTERY_BYPASS_LEVEL"
        fi

        if [ "$CAP" -ge "$BATTERY_BYPASS_LEVEL" ]; then
            BATTERY_TARGET_ACTIVE=1
        elif [ "$BATTERY_TARGET_ACTIVE" -eq 1 ] && [ "$CAP" -ge "$(( BATTERY_BYPASS_LEVEL - 2 ))" ]; then
            # Hysteresis: prevent toggle cycling if capacity fluctuates within 2% below target
            BATTERY_TARGET_ACTIVE=1
        else
            BATTERY_TARGET_ACTIVE=0
        fi
    else
        BATTERY_TARGET_ACTIVE=0
        LAST_BATTERY_LEVEL_CONFIG="$BATTERY_BYPASS_LEVEL"
    fi

    # 1.9 Isolated Thermal Cutoff & Cooldown Recovery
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
    # If battery target pass-through or thermal cooldown is active, it stays active even when screen is locked!
    if [ "$ONLY_SCREEN_ON" = "1" ] && [ "$BATTERY_TARGET_ACTIVE" -eq 0 ] && [ "$THERMAL_CUTOFF_ACTIVE" -eq 0 ]; then
        if [ "$(is_screen_awake)" != "true" ]; then
            # Screen is OFF: disengage bypass to charge at full speed while asleep
            if [ "$CURRENT_BYPASS_STATE" != "0" ]; then
                echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Screen is OFF. Resuming fast charging while screen is locked."
                hw_set_bypass_off
                CURRENT_BYPASS_STATE=0
                LAST_REASON=""
            fi
            sleep 3 & wait $! 2>/dev/null
            continue
        fi
    fi

    # 3. Manual Override Check (respect user's manual ON/OFF toggle when screen is awake)
    MANUAL_OVERRIDE=$(cat "$MANUAL_OVERRIDE_FILE" 2>/dev/null || echo "none")
    if [ "$MANUAL_OVERRIDE" = "force_on" ]; then
        if [ "$CURRENT_BYPASS_STATE" != "1" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Manual override active: Holding bypass ON."
            hw_set_bypass_on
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

    # 6. Check Game Detection (cached evaluation)
    if [ "$SHOULD_BYPASS" -eq 0 ] && [ "$GAME_BYPASS_ENABLED" = "1" ] && is_game_cached "$FOCUSED_PKG"; then
        SHOULD_BYPASS=1
        REASON="Gaming detected (Active: $FOCUSED_PKG)"
    fi

    # 7. Apply Decision
    if [ "$SHOULD_BYPASS" -eq 1 ]; then
        if [ "$CURRENT_BYPASS_STATE" != "1" ] || [ "$LAST_REASON" != "$REASON" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Activating bypass: $REASON"
            hw_set_bypass_on
            CURRENT_BYPASS_STATE=1
            LAST_REASON="$REASON"
        fi
    else
        if [ "$CURRENT_BYPASS_STATE" != "0" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Conditions cleared. Resuming fast charging (Battery: ${CAP}%, Temp: $((TEMP / 10)).$((TEMP % 10))°C)"
            hw_set_bypass_off
            CURRENT_BYPASS_STATE=0
            LAST_REASON=""
        fi
    fi

    sleep "$CHECK_INTERVAL_CHARGING" & wait $! 2>/dev/null
done
