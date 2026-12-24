#!/system/bin/sh
MODDIR=${0%/*}
chmod 755 "$MODDIR/action.sh" "$MODDIR/bin/"* 2>/dev/null || true
# Reset per-boot timer state; location ownership is recovered by first tick.
rm -f /data/adb/hwblekeep/attempt_pid /data/adb/hwblekeep/attempt_boot \
      /data/adb/hwblekeep/disc_since_up /data/adb/hwblekeep/next_attempt_up \
      /data/adb/hwblekeep/last_bt_reset_up
sh "$MODDIR/bin/hwblekeep" start >/dev/null 2>&1
