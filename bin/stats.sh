#!/system/bin/sh
# Persistent, transition-only statistics. Requires STATE, now_up and boot_id from lib.sh.
STATS_FILE=$STATE/stats.conf
STATS_EVENTS=$STATE/events
STATS_LOCK=$STATE/stats.lock

stats_atomic_write() {
  tmp="$STATS_FILE.tmp.$$"
  cat > "$tmp" && mv "$tmp" "$STATS_FILE"
}

stats_lock() {
  i=0
  while ! mkdir "$STATS_LOCK" 2>/dev/null; do
    i=$((i + 1)); [ "$i" -lt 50 ] || return 1
    sleep 0.1 2>/dev/null || sleep 1
  done
  return 0
}

stats_unlock() { rmdir "$STATS_LOCK" 2>/dev/null || rm -rf "$STATS_LOCK"; }

stats_defaults() {
  stats_since=$(date '+%Y-%m-%d %H:%M:%S')
  stats_boot=$(boot_id)
  stats_boot_start_up=$(now_up)
  stats_disconnects=0; stats_attempts=0; stats_success=0; stats_fail=0
  stats_nudges=0; stats_bt_resets=0; stats_boot_connected_sec=0
  stats_conn_started=0; stats_last_conn=unknown; stats_last_key=""
}

stats_write() {
  stats_atomic_write <<EOF
stats_since='$stats_since'
stats_boot='$stats_boot'
stats_boot_start_up='$stats_boot_start_up'
stats_disconnects='$stats_disconnects'
stats_attempts='$stats_attempts'
stats_success='$stats_success'
stats_fail='$stats_fail'
stats_nudges='$stats_nudges'
stats_bt_resets='$stats_bt_resets'
stats_boot_connected_sec='$stats_boot_connected_sec'
stats_conn_started='$stats_conn_started'
stats_last_conn='$stats_last_conn'
stats_last_key='$stats_last_key'
EOF
}

stats_init() {
  [ -f "$STATS_FILE" ] || {
    stats_lock || return 0
    if [ ! -f "$STATS_FILE" ]; then
      stats_defaults; stats_write; : > "$STATS_EVENTS"
    fi
    stats_unlock
    return 0
  }
  . "$STATS_FILE"
  [ "$stats_boot" = "$(boot_id)" ] && return 0
  stats_lock || return 0
  . "$STATS_FILE"
  stats_boot=$(boot_id); stats_boot_start_up=$(now_up)
  stats_boot_connected_sec=0; stats_conn_started=0; stats_last_conn=unknown; stats_last_key=""
  stats_write; stats_unlock
}

stats_event() {
  kind=$1; detail=$2
  stats_init
  stats_lock || return 0
  stats_defaults_loaded=0
  . "$STATS_FILE"
  now=$(now_up)
  key="$kind|$detail"
  case "$kind" in
    connected)
      [ "$stats_last_conn" = 1 ] && { stats_unlock; return 0; }
      [ "$stats_last_conn" = 0 ] || stats_conn_started=$now
      [ "$stats_conn_started" -gt 0 ] || stats_conn_started=$now
      stats_last_conn=1 ;;
    disconnected)
      [ "$stats_last_conn" = 0 ] && { stats_unlock; return 0; }
      if [ "$stats_last_conn" = 1 ]; then
        stats_disconnects=$((stats_disconnects + 1))
        [ "$stats_conn_started" -gt 0 ] && stats_boot_connected_sec=$((stats_boot_connected_sec + now - stats_conn_started))
      fi
      stats_conn_started=0; stats_last_conn=0 ;;
    attempt) stats_attempts=$((stats_attempts + 1)) ;;
    success) stats_success=$((stats_success + 1)) ;;
    failure) stats_fail=$((stats_fail + 1)) ;;
    nudge) stats_nudges=$((stats_nudges + 1)) ;;
    bt_reset) stats_bt_resets=$((stats_bt_resets + 1)) ;;
    degraded) [ "$stats_last_key" = "$key" ] && { stats_unlock; return 0; } ;;
  esac
  stats_last_key=$key
  stats_write
  clean=$(printf '%s' "$detail" | tr '|\r\n' '   ' | cut -c1-160)
  event="$(date '+%m-%d %H:%M:%S')|$now|$kind|$clean"
  tmp="$STATS_EVENTS.tmp.$$"
  { echo "$event"; tail -n 19 "$STATS_EVENTS" 2>/dev/null; } > "$tmp" && mv "$tmp" "$STATS_EVENTS"
  stats_unlock
}

stats_reset() {
  stats_lock || return 1
  stats_defaults; stats_write; : > "$STATS_EVENTS"; stats_unlock
}

stats_observe() {
  # Steady connected background ticks must not lock/read/rewrite statistics.
  [ "${stats_last_conn:-unknown}" = "$1" ] && return 0
  case "$1" in 1) stats_event connected "link available" ;; 0) stats_event disconnected "link unavailable" ;; esac
}
