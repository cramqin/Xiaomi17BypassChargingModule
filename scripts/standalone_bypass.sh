#!/system/bin/sh
#
# Standalone Xiaomi Surge MCA Bypass Script
# Can be run directly via Termux, ADB Shell (su), or Shizuku (rish)
# Usage:
#   sh standalone_bypass.sh on      -> Turn bypass ON
#   sh standalone_bypass.sh off     -> Turn bypass OFF (Resume charging)
#   sh standalone_bypass.sh status  -> View status
#

SCRIPT_DIR="$(dirname "$0")"
if [ -f "$SCRIPT_DIR/xm_lib.sh" ]; then
    . "$SCRIPT_DIR/xm_lib.sh"
elif [ -f "/data/adb/modules/xiaomi_mca_bypass/scripts/xm_lib.sh" ]; then
    . "/data/adb/modules/xiaomi_mca_bypass/scripts/xm_lib.sh"
else
    MCA_NODE="/sys/class/xm_power/charger/charge_interface/charge_enable"
    [ ! -f "$MCA_NODE" ] && MCA_NODE="/sys/devices/platform/soc/soc:mca_charge_interface/charge_enable"
    hw_set_bypass_on() {
        echo "bypass all 0" > "$MCA_NODE" 2>/dev/null
        echo "test all 0" > "$MCA_NODE" 2>/dev/null
    }
    hw_set_bypass_off() {
        echo "bypass all 1" > "$MCA_NODE" 2>/dev/null
        echo "test all 1" > "$MCA_NODE" 2>/dev/null
    }
fi

if [ ! -f "$MCA_NODE" ]; then
    echo "[!] Error: Xiaomi MCA charge interface node not found on this device."
    exit 1
fi

case "$1" in
    on|enable)
        hw_set_bypass_on
        echo "[✓] Bypass Charging ACTIVATED."
        echo "    Current: $(cat /sys/class/power_supply/battery/current_now 2>/dev/null) uA"
        ;;
    off|disable)
        hw_set_bypass_off
        echo "[✓] Bypass Charging DEACTIVATED (Charging resumed)."
        echo "    Current: $(cat /sys/class/power_supply/battery/current_now 2>/dev/null) uA"
        ;;
    status|"")
        echo "=== Xiaomi Surge MCA Bypass Status ==="
        echo "Battery: $(cat /sys/class/power_supply/battery/capacity 2>/dev/null)% ($(cat /sys/class/power_supply/battery/status 2>/dev/null))"
        echo "Current: $(cat /sys/class/power_supply/battery/current_now 2>/dev/null) uA"
        echo "Voter State:"
        cat "$MCA_NODE" 2>/dev/null
        ;;
    *)
        echo "Usage: $0 {on|off|status}"
        exit 1
        ;;
esac
