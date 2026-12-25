#!/system/bin/sh
MODDIR=${0%/*}
chmod 755 "$MODDIR/action.sh" "$MODDIR/bin/"* 2>/dev/null || true
# Reset per-boot timer/event state; location ownership is recovered by first tick/stop.
rm -f /data/adb/hwblekeep/attempt_pid /data/adb/hwblekeep/attempt_boot \
      /data/adb/hwblekeep/disc_since_up /data/adb/hwblekeep/dead_since_up \
      /data/adb/hwblekeep/arm_since_up /data/adb/hwblekeep/next_attempt_up \
      /data/adb/hwblekeep/attempt_no /data/adb/hwblekeep/backoff_no \
      /data/adb/hwblekeep/fsm_state /data/adb/hwblekeep/verify_until \
      /data/adb/hwblekeep/screen_on /data/adb/hwblekeep/trim_next_up \
      /data/adb/hwblekeep/sleep.pid /data/adb/hwblekeep/notify.pid \
      /data/adb/hwblekeep/.ev_died /data/adb/hwblekeep/.ev_started \
      /data/adb/hwblekeep/.ev_crash /data/adb/hwblekeep/.ev_screen \
      /data/adb/hwblekeep/last_bt_reset_up
sh "$MODDIR/bin/hwblekeep" start >/dev/null 2>&1
