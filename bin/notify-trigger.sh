#!/system/bin/sh
# Triggered by notify-watch on an accepted notification.
# If the watch is disconnected, runs one immediate reconnect attempt (debounced).
MODDIR=$(cd "$(dirname "$0")/.." && pwd)
. "$MODDIR/bin/lib.sh"
ensure_state
pkg=${1:-unknown}
mkdir -p "$TRIGGER_DIR"
echo $$ > "$TRIGGER_DIR/$$.pid"
lock_owned=0
cleanup_trigger() {
  rm -f "$TRIGGER_DIR/$$.pid"
  if [ "$lock_owned" = "1" ]; then
    release_attempt_wake
    restore_location
    release_lock
  fi
}
trap cleanup_trigger EXIT
trap 'exit 0' TERM INT

acquire_lock nowait || exit 0
lock_owned=1

if [ "$(is_connected)" = "1" ]; then
  release_lock
  lock_owned=0
  exit 0
fi

now=$(now_up)
last=$(cat "$STATE/last_notify_trigger_up" 2>/dev/null || echo 0)
if [ "$now" -ge "$last" ] && [ $((now - last)) -lt "${NOTIFY_DEBOUNCE:-20}" ]; then
  release_lock
  lock_owned=0
  exit 0
fi
echo "$now" > "$STATE/last_notify_trigger_up"
log_msg "notify-trigger: pkg=$pkg disconnected -> immediate attempt"
HW_TRIGGER="notification:$pkg" _eval_once force
release_lock
lock_owned=0
wake_daemon
exit 0
