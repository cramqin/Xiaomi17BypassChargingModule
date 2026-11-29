#!/system/bin/sh
#
# Xiaomi Surge MCA Intelligent Bypass Charging Daemon
# Watches battery capacity and thermal state.
# Automatically shifts device to hardware bypass pass-through power at target threshold.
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
        echo "bypass all 1" > "$MCA_NODE"
        echo "test all 1" > "$MCA_NODE"
    fi
    exit 0
}

trap cleanup INT TERM HUP

echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Xiaomi Surge MCA Bypass Daemon starting..."

CURRENT_BYPASS_STATE=-1

while true; do
    # Reload config dynamically
    CHARGE_LIMIT=80
    RESUME_LIMIT=75
    TEMP_LIMIT=420
    TEMP_RESUME=380
    AUTO_BYPASS_ENABLED=1
    CHECK_INTERVAL_CHARGING=5
    CHECK_INTERVAL_DISCHARGING=30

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

    if [ "$USB_ON" != "1" ]; then
        # Charger disconnected: reset bypass state so phone charges immediately when re-plugged
        if [ "$CURRENT_BYPASS_STATE" -eq 1 ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Charger disconnected. Resetting bypass vote."
            echo "bypass all 1" > "$MCA_NODE" 2>/dev/null
            echo "test all 1" > "$MCA_NODE" 2>/dev/null
            CURRENT_BYPASS_STATE=0
        fi
        sleep "$CHECK_INTERVAL_DISCHARGING"
        continue
    fi

    # Charger connected
    CAP=$(cat "$BATTERY_CAPACITY" 2>/dev/null || echo 0)
    TEMP=$(cat "$BATTERY_TEMP" 2>/dev/null || echo 0)

    # Evaluate activation conditions (Battery >= limit OR Temp >= limit)
    if [ "$CAP" -ge "$CHARGE_LIMIT" ] || [ "$TEMP" -ge "$TEMP_LIMIT" ]; then
        if [ "$CURRENT_BYPASS_STATE" != "1" ]; then
            REASON="Battery reached ${CAP}% (limit: ${CHARGE_LIMIT}%)"
            if [ "$TEMP" -ge "$TEMP_LIMIT" ]; then
                REASON="Thermal protection triggered (temp: $((TEMP / 10)).$((TEMP % 10))°C)"
            fi
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Activating bypass: $REASON"
            echo "bypass all 0" > "$MCA_NODE" 2>/dev/null
            echo "test all 0" > "$MCA_NODE" 2>/dev/null
            CURRENT_BYPASS_STATE=1
        fi
    # Evaluate deactivation/resume conditions
    elif [ "$CAP" -le "$RESUME_LIMIT" ] && [ "$TEMP" -le "$TEMP_RESUME" ]; then
        if [ "$CURRENT_BYPASS_STATE" != "0" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [DAEMON] Resuming charging: Battery at ${CAP}% (resume: ${RESUME_LIMIT}%), Temp at $((TEMP / 10)).$((TEMP % 10))°C"
            echo "bypass all 1" > "$MCA_NODE" 2>/dev/null
            echo "test all 1" > "$MCA_NODE" 2>/dev/null
            CURRENT_BYPASS_STATE=0
        fi
    fi

    sleep "$CHECK_INTERVAL_CHARGING"
done
