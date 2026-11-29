#!/system/bin/sh
#
# Module service.sh
# Executed late in the boot process (after boot completed)
#

MODDIR=${0%/*}

# Wait for boot completion
until [ "$(getprop sys.boot_completed)" = "1" ]; do
    sleep 2
done

# Initialize config directory in /data/adb/xm_bypass if not present
mkdir -p /data/adb/xm_bypass
if [ ! -f /data/adb/xm_bypass/xm_bypass.conf ]; then
    cp "$MODDIR/config/xm_bypass.conf" /data/adb/xm_bypass/xm_bypass.conf
fi

# Ensure executable permissions
chmod 0755 "$MODDIR/system/bin/xm-bypass"
chmod 0755 "$MODDIR/scripts/bypass_daemon.sh"

# Start background monitoring daemon
if [ -f "$MODDIR/scripts/bypass_daemon.sh" ]; then
    if [ -f /data/adb/xm_bypass/daemon.pid ]; then
        old_pid=$(cat /data/adb/xm_bypass/daemon.pid 2>/dev/null)
        [ -n "$old_pid" ] && kill -9 "$old_pid" 2>/dev/null
    fi
    for p in $(pgrep -f "scripts/bypass_daemon\.sh" 2>/dev/null); do
        [ "$p" != "$$" ] && kill -9 "$p" 2>/dev/null
    done
    nohup sh "$MODDIR/scripts/bypass_daemon.sh" > /data/adb/xm_bypass/daemon.log 2>&1 &
    echo $! > /data/adb/xm_bypass/daemon.pid
fi
