SKIPUNZIP=0

ui_print "***************************************************"
ui_print "       Xiaomi Surge MCA Bypass Charging Module      "
ui_print "                  Author: cramqin                  "
ui_print "***************************************************"

# Verify hardware compatibility
MCA_NODE="/sys/class/xm_power/charger/charge_interface/charge_enable"
if [ ! -f "$MCA_NODE" ]; then
    MCA_NODE="/sys/devices/platform/soc/soc:mca_charge_interface/charge_enable"
fi

if [ -f "$MCA_NODE" ]; then
    ui_print "[✓] Compatible Xiaomi Surge MCA hardware detected!"
else
    ui_print "[!] Warning: Xiaomi Surge MCA sysfs interface not detected."
    ui_print "    This device might not have the MCA driver active or may"
    ui_print "    use a different charging subsystem."
fi

ui_print "- Installing CLI utilities and background daemon..."

# Create config directory
mkdir -p /data/adb/xm_bypass
if [ ! -f /data/adb/xm_bypass/xm_bypass.conf ]; then
    cp -f "$MODPATH/config/xm_bypass.conf" /data/adb/xm_bypass/xm_bypass.conf
    ui_print "- Default configuration initialized at /data/adb/xm_bypass/xm_bypass.conf"
else
    ui_print "- Existing configuration preserved at /data/adb/xm_bypass/xm_bypass.conf"
fi

# Mark skip_mount so KernelSU does not require a meta-module (magic_mount_rs)
touch "$MODPATH/skip_mount"

# Symlink CLI binary into KernelSU and APatch binary paths so xm-bypass works immediately
# Link to the INSTALLED module path, not $MODPATH: during install $MODPATH points at
# modules_update, which is wiped after reboot, leaving dangling symlinks (v1.8.0 bug).
mkdir -p /data/adb/ksu/bin /data/adb/ap/bin 2>/dev/null
ln -sf /data/adb/modules/xiaomi_mca_bypass/system/bin/xm-bypass /data/adb/ksu/bin/xm-bypass 2>/dev/null
ln -sf /data/adb/modules/xiaomi_mca_bypass/system/bin/xm-bypass /data/adb/ap/bin/xm-bypass 2>/dev/null

# Set permissions
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm_recursive "$MODPATH/system/bin" 0 0 0755 0755
set_perm_recursive "$MODPATH/scripts" 0 0 0755 0755
set_perm_recursive "$MODPATH/webroot" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755

ui_print "***************************************************"
ui_print " Installation Complete!"
ui_print " Usage in terminal (as root):"
ui_print "   xm-bypass on       -> Force bypass charging"
ui_print "   xm-bypass off      -> Resume normal charging"
ui_print "   xm-bypass status   -> View charging & voter status"
ui_print "   xm-bypass temp 42 38 -> Thermal cutoff & recovery"
ui_print "   xm-bypass target 80  -> Pass-through at 80% (screen-off)"
ui_print "***************************************************"
