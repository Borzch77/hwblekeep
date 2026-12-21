#!/system/bin/sh
# hwblekeep daemon: event-driven connection guard with dynamic retry schedule.
MODDIR=$(cd "$(dirname "$0")/.." && pwd)
. "$MODDIR/bin/lib.sh"
ensure_state

echo $$ > "$PIDFILE"
log_msg "daemon started pid=$$ mode=$MODE interval=${INTERVAL}s retry='${RETRY_SCHEDULE}' notify_watch=${ENABLE_NOTIFY_WATCH}"
cleanup_legacy_exemptions

shutdown_daemon() {
  trap - TERM INT
  sp=$(cat "$STATE/sleep.pid" 2>/dev/null)
  if [ -n "$sp" ] && [ -r "/proc/$sp/cmdline" ] && tr '\0' ' ' < "/proc/$sp/cmdline" 2>/dev/null | grep -q "sleep"; then
    kill -TERM "$sp" 2>/dev/null || true
  fi
  release_attempt_wake
  restore_location
  [ "$(cat "$LOCKDIR/pid" 2>/dev/null)" = "$$" ] && release_lock
  [ "$(cat "$PIDFILE" 2>/dev/null)" = "$$" ] && rm -f "$PIDFILE"
  [ "$(cat "$STATE/sleep.pid" 2>/dev/null)" = "$sp" ] && rm -f "$STATE/sleep.pid"
  log_msg "daemon stopped pid=$$"
  exit 0
}
trap shutdown_daemon TERM INT

while :; do
  eval_once
  w=$(next_wait)
  sleep "${w:-600}" &
  sp=$!
  echo "$sp" > "$STATE/sleep.pid"
  wait "$sp"
  rm -f "$STATE/sleep.pid"
done
