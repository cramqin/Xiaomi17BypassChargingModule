#!/system/bin/sh
#
# Xiaomi Surge MCA Bypass Charging - Shared Core Library
# Common definitions, hardware interface, safe config handling, and helpers.
# Author: cramqin
#

# Sysfs hardware nodes
if [ -f "/sys/class/xm_power/charger/charge_interface/charge_enable" ]; then
    MCA_NODE="/sys/class/xm_power/charger/charge_interface/charge_enable"
elif [ -f "/sys/devices/platform/soc/soc:mca_charge_interface/charge_enable" ]; then
    MCA_NODE="/sys/devices/platform/soc/soc:mca_charge_interface/charge_enable"
else
    MCA_NODE="/sys/class/xm_power/charger/charge_interface/charge_enable"
fi

BATTERY_CURRENT="/sys/class/power_supply/battery/current_now"
BATTERY_CAPACITY="/sys/class/power_supply/battery/capacity"
BATTERY_TEMP="/sys/class/power_supply/battery/temp"
BATTERY_STATUS="/sys/class/power_supply/battery/status"
BATTERY_VOLT="/sys/class/power_supply/battery/voltage_now"
USB_ONLINE="/sys/class/power_supply/usb/online"

CONFIG_DIR="/data/adb/xm_bypass"
CONFIG_FILE="$CONFIG_DIR/xm_bypass.conf"
MODULE_CONFIG="/data/adb/modules/xiaomi_mca_bypass/config/xm_bypass.conf"
MANUAL_OVERRIDE_FILE="$CONFIG_DIR/manual_override"
PID_FILE="$CONFIG_DIR/daemon.pid"
LOG_FILE="$CONFIG_DIR/daemon.log"

# Hardware control helpers
hw_set_bypass_on() {
    if [ -f "$MCA_NODE" ]; then
        echo "bypass all 0" > "$MCA_NODE" 2>/dev/null
        echo "test all 0" > "$MCA_NODE" 2>/dev/null
    fi
}

hw_set_bypass_off() {
    if [ -f "$MCA_NODE" ]; then
        echo "bypass all 1" > "$MCA_NODE" 2>/dev/null
        echo "test all 1" > "$MCA_NODE" 2>/dev/null
    fi
}

hw_is_bypassed() {
    local usb_on=$(cat "$USB_ONLINE" 2>/dev/null || echo 0)
    [ "$usb_on" != "1" ] && return 1

    local voters=$(cat "$MCA_NODE" 2>/dev/null)
    case "$voters" in
        *bypass\ 0*|*test\ 0*)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

# Daemon signaling helper
wake_daemon() {
    if [ -f "$PID_FILE" ]; then
        local pid=$(cat "$PID_FILE" 2>/dev/null)
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            kill -USR1 "$pid" 2>/dev/null
        fi
    fi
}

# Safe key-value config loader (never executes code)
load_config() {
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

    local cfg="$CONFIG_FILE"
    [ ! -f "$cfg" ] && cfg="$MODULE_CONFIG"
    [ ! -f "$cfg" ] && return 0

    while IFS='=' read -r key val || [ -n "$key" ]; do
        key=$(echo "$key" | sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
        [ -z "$key" ] && continue
        val=$(echo "$val" | sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")

        case "$key" in
            AUTO_BYPASS_ENABLED) AUTO_BYPASS_ENABLED="${val:-1}" ;;
            ONLY_SCREEN_ON) ONLY_SCREEN_ON="${val:-1}" ;;
            GAME_BYPASS_ENABLED) GAME_BYPASS_ENABLED="${val:-1}" ;;
            GAME_LIST) GAME_LIST="${val:-}" ;;
            TEMP_TRIGGER_ENABLED) TEMP_TRIGGER_ENABLED="${val:-1}" ;;
            TEMP_LIMIT) TEMP_LIMIT="${val:-420}" ;;
            TEMP_RESUME) TEMP_RESUME="${val:-380}" ;;
            BATTERY_BYPASS_ENABLED) BATTERY_BYPASS_ENABLED="${val:-0}" ;;
            BATTERY_BYPASS_LEVEL) BATTERY_BYPASS_LEVEL="${val:-80}" ;;
            CHECK_INTERVAL_CHARGING) CHECK_INTERVAL_CHARGING="${val:-3}" ;;
            CHECK_INTERVAL_DISCHARGING) CHECK_INTERVAL_DISCHARGING="${val:-30}" ;;
        esac
    done < "$cfg"
}

# Safe key-value config updater (awk-based, no delimiter collision)
set_config_val() {
    local key="$1"
    local val="$2"
    mkdir -p "$CONFIG_DIR"
    local cfg="$CONFIG_FILE"
    if [ ! -f "$cfg" ] && [ -f "$MODULE_CONFIG" ]; then
        cp "$MODULE_CONFIG" "$cfg"
    fi

    awk -v k="$key" -v v="$val" '
        BEGIN { found = 0 }
        $0 ~ "^[[:space:]]*" k "=" {
            print k "=" v
            found = 1
            next
        }
        { print }
        END {
            if (!found) {
                print k "=" v
            }
        }
    ' "$cfg" > "${cfg}.tmp" && mv "${cfg}.tmp" "$cfg"

    echo "[✓] Config updated: ${key}=${val}"

    # Target invalidation check
    if [ "$key" = "BATTERY_BYPASS_LEVEL" ] || [ "$key" = "BATTERY_BYPASS_ENABLED" ]; then
        local cap=$(cat "$BATTERY_CAPACITY" 2>/dev/null || echo 0)
        load_config
        if [ "$BATTERY_BYPASS_ENABLED" = "0" ] || [ "$cap" -lt "$BATTERY_BYPASS_LEVEL" ]; then
            local man_ov=$(cat "$MANUAL_OVERRIDE_FILE" 2>/dev/null || echo "none")
            if [ "$man_ov" != "force_on" ]; then
                hw_set_bypass_off
            fi
        fi
    fi

    wake_daemon
}

# Android telemetry helpers
is_screen_awake() {
    local wake=$(dumpsys power 2>/dev/null | grep -m 1 "mWakefulness=")
    case "$wake" in
        *Awake*|*mWakefulness=1*) echo "true" ;;
        *) echo "false" ;;
    esac
}

get_focused_pkg() {
    local focus=$(dumpsys window 2>/dev/null | grep -m 1 "mCurrentFocus")
    echo "$focus" | awk -F'/' '{print $1}' | awk '{print $NF}'
}

json_escape() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/\\t/g' -e 's/\r/\\r/g'
}
