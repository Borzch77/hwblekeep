#!/system/bin/sh
# Persistent, transition-only statistics. Requires STATE, now_up and boot_id from lib.sh.
STATS_FILE=$STATE/stats.conf
STATS_EVENTS=$STATE/events
STATS_LOCK=$STATE/stats.lock
STATS_EVENT_KEEP=100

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

stats_module_version() {
  STATS_MOD_VER=""
  [ -n "${MODDIR:-}" ] && [ -f "$MODDIR/module.prop" ] || return 0
  while IFS='=' read -r k v; do
    [ "$k" = version ] && { STATS_MOD_VER=$v; break; }
  done < "$MODDIR/module.prop"
  return 0
}

stats_defaults() {
  stats_since=$(date '+%Y-%m-%d %H:%M:%S')
  stats_boot=$(boot_id)
  stats_boot_start_up=$(now_up)
  stats_disconnects=0; stats_attempts=0; stats_success=0; stats_fail=0
  stats_nudges=0; stats_bt_resets=0; stats_boot_connected_sec=0
  stats_conn_started=0; stats_last_conn=unknown; stats_last_key=""
  stats_idle_attempts=0; stats_idle_success=0; stats_idle_fail=0
  stats_idle_verify_sec_total=0
  stats_manual_attempts=0; stats_manual_success=0; stats_manual_fail=0
  stats_fail_launch=0; stats_fail_crash=0; stats_fail_no_link=0
  stats_fail_link_lost=0; stats_fail_other=0
  stats_version_sync
}

stats_num_default() {
  eval "stats_num_v=\${$1:-}"
  case "$stats_num_v" in
    ''|*[!0-9]*) eval "$1=0"; stats_changed=1 ;;
  esac
}

stats_fill_defaults() {
  for stats_num_key in stats_disconnects stats_attempts stats_success stats_fail \
    stats_nudges stats_bt_resets stats_boot_connected_sec stats_conn_started \
    stats_idle_attempts stats_idle_success stats_idle_fail stats_idle_verify_sec_total \
    stats_manual_attempts stats_manual_success stats_manual_fail \
    stats_fail_launch stats_fail_crash stats_fail_no_link stats_fail_link_lost stats_fail_other \
    stats_ver_attempts stats_ver_success stats_ver_fail \
    stats_ver_idle_attempts stats_ver_idle_success stats_ver_idle_fail \
    stats_ver_idle_verify_sec_total \
    stats_ver_manual_attempts stats_ver_manual_success stats_ver_manual_fail; do
    stats_num_default "$stats_num_key"
  done
  [ -n "${stats_since:-}" ] || { stats_since=$(date '+%Y-%m-%d %H:%M:%S'); stats_changed=1; }
  [ -n "${stats_boot:-}" ] || { stats_boot=$(boot_id); stats_changed=1; }
  case "${stats_boot_start_up:-}" in ''|*[!0-9]*) stats_boot_start_up=0; stats_changed=1 ;; esac
  [ -n "${stats_last_conn:-}" ] || { stats_last_conn=unknown; stats_changed=1; }
  [ -n "${stats_last_key:-}" ] || { stats_last_key=""; stats_changed=1; }
}

stats_version_sync() {
  stats_module_version
  [ -n "$STATS_MOD_VER" ] || return 0
  if [ "${stats_ver:-}" != "$STATS_MOD_VER" ]; then
    stats_ver=$STATS_MOD_VER
    stats_ver_since=$(date '+%Y-%m-%d %H:%M:%S')
    stats_ver_attempts=0; stats_ver_success=0; stats_ver_fail=0
    stats_ver_idle_attempts=0; stats_ver_idle_success=0; stats_ver_idle_fail=0
    stats_ver_idle_verify_sec_total=0
    stats_ver_manual_attempts=0; stats_ver_manual_success=0; stats_ver_manual_fail=0
    stats_changed=1
  fi
  [ -n "${stats_ver_since:-}" ] || { stats_ver_since=$(date '+%Y-%m-%d %H:%M:%S'); stats_changed=1; }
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
stats_idle_attempts='$stats_idle_attempts'
stats_idle_success='$stats_idle_success'
stats_idle_fail='$stats_idle_fail'
stats_idle_verify_sec_total='$stats_idle_verify_sec_total'
stats_manual_attempts='$stats_manual_attempts'
stats_manual_success='$stats_manual_success'
stats_manual_fail='$stats_manual_fail'
stats_fail_launch='$stats_fail_launch'
stats_fail_crash='$stats_fail_crash'
stats_fail_no_link='$stats_fail_no_link'
stats_fail_link_lost='$stats_fail_link_lost'
stats_fail_other='$stats_fail_other'
stats_ver='$stats_ver'
stats_ver_since='$stats_ver_since'
stats_ver_attempts='$stats_ver_attempts'
stats_ver_success='$stats_ver_success'
stats_ver_fail='$stats_ver_fail'
stats_ver_idle_attempts='$stats_ver_idle_attempts'
stats_ver_idle_success='$stats_ver_idle_success'
stats_ver_idle_fail='$stats_ver_idle_fail'
stats_ver_idle_verify_sec_total='$stats_ver_idle_verify_sec_total'
stats_ver_manual_attempts='$stats_ver_manual_attempts'
stats_ver_manual_success='$stats_ver_manual_success'
stats_ver_manual_fail='$stats_ver_manual_fail'
EOF
}


stats_unset_all() {
  unset stats_since stats_boot stats_boot_start_up stats_disconnects stats_attempts     stats_success stats_fail stats_nudges stats_bt_resets stats_boot_connected_sec     stats_conn_started stats_last_conn stats_last_key     stats_idle_attempts stats_idle_success stats_idle_fail stats_idle_verify_sec_total     stats_manual_attempts stats_manual_success stats_manual_fail     stats_fail_launch stats_fail_crash stats_fail_no_link stats_fail_link_lost stats_fail_other     stats_ver stats_ver_since stats_ver_attempts stats_ver_success stats_ver_fail     stats_ver_idle_attempts stats_ver_idle_success stats_ver_idle_fail     stats_ver_idle_verify_sec_total stats_ver_manual_attempts stats_ver_manual_success     stats_ver_manual_fail stats_num_v stats_num_key
}

stats_init() {
  if [ ! -f "$STATS_FILE" ]; then
    stats_lock || return 0
    if [ ! -f "$STATS_FILE" ]; then
      stats_defaults; stats_write; : > "$STATS_EVENTS"
    fi
    stats_unlock
    return 0
  fi
  stats_unset_all
  . "$STATS_FILE"
  stats_changed=0
  stats_fill_defaults
  stats_version_sync
  boot_now=$(boot_id)
  if [ "$stats_boot" != "$boot_now" ]; then
    stats_lock || return 0
    stats_unset_all
    . "$STATS_FILE"
    stats_changed=0
    stats_fill_defaults
    stats_version_sync
    stats_boot=$boot_now; stats_boot_start_up=$(now_up)
    stats_boot_connected_sec=0; stats_conn_started=0
    stats_last_conn=unknown; stats_last_key=""
    stats_write; stats_unlock
    return 0
  fi
  if [ "$stats_changed" = 1 ]; then
    stats_lock || return 0
    stats_unset_all
    . "$STATS_FILE"
    stats_changed=0
    stats_fill_defaults
    stats_version_sync
    [ "$stats_changed" = 1 ] && stats_write
    stats_unlock
  fi
  return 0
}

stats_event() {
  kind=$1; detail=$2
  stats_init
  stats_lock || return 0
  stats_unset_all
  . "$STATS_FILE"
  stats_changed=0
  stats_fill_defaults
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
    attempt)
      stats_attempts=$((stats_attempts + 1))
      stats_ver_attempts=$((stats_ver_attempts + 1))
      case "$detail" in
        eco#*) stats_idle_attempts=$((stats_idle_attempts + 1))
               stats_ver_idle_attempts=$((stats_ver_idle_attempts + 1)) ;;
        *) stats_manual_attempts=$((stats_manual_attempts + 1))
           stats_ver_manual_attempts=$((stats_ver_manual_attempts + 1)) ;;
      esac ;;
    success)
      stats_success=$((stats_success + 1))
      stats_ver_success=$((stats_ver_success + 1))
      case "$detail" in
        "eco idle revive"*)
          stats_idle_success=$((stats_idle_success + 1))
          stats_ver_idle_success=$((stats_ver_idle_success + 1))
          case "$detail" in
            *verify=*) vs=${detail#*verify=}; vs=${vs%%s*} ;;
            *) vs=0 ;;
          esac
          case "$vs" in ''|*[!0-9]*) vs=0 ;; esac
          stats_idle_verify_sec_total=$((stats_idle_verify_sec_total + vs))
          stats_ver_idle_verify_sec_total=$((stats_ver_idle_verify_sec_total + vs)) ;;
        *) stats_manual_success=$((stats_manual_success + 1))
           stats_ver_manual_success=$((stats_ver_manual_success + 1)) ;;
      esac
      # A successful reconnect means the link is connected now; keep the
      # connected-seconds accounting correct even if no separate connected
      # event is emitted by the eco revive path.
      if [ "$stats_last_conn" != 1 ]; then
        [ "$stats_conn_started" -gt 0 ] || stats_conn_started=$now
        stats_last_conn=1
      fi ;;
    failure)
      stats_fail=$((stats_fail + 1))
      stats_ver_fail=$((stats_ver_fail + 1))
      case "$detail" in
        eco#*crashed*) stats_idle_fail=$((stats_idle_fail + 1)); stats_ver_idle_fail=$((stats_ver_idle_fail + 1)); stats_fail_crash=$((stats_fail_crash + 1)) ;;
        eco#*failed*) stats_idle_fail=$((stats_idle_fail + 1)); stats_ver_idle_fail=$((stats_ver_idle_fail + 1)); stats_fail_launch=$((stats_fail_launch + 1)) ;;
        eco#*) stats_idle_fail=$((stats_idle_fail + 1)); stats_ver_idle_fail=$((stats_ver_idle_fail + 1)); stats_fail_other=$((stats_fail_other + 1)) ;;
        *) stats_manual_fail=$((stats_manual_fail + 1)); stats_ver_manual_fail=$((stats_ver_manual_fail + 1))
           case "$detail" in
             *"link lost"*) stats_fail_link_lost=$((stats_fail_link_lost + 1)) ;;
             *"reconnect attempt failed"*) stats_fail_no_link=$((stats_fail_no_link + 1)) ;;
             *) stats_fail_other=$((stats_fail_other + 1)) ;;
           esac ;;
      esac ;;
    nudge) stats_nudges=$((stats_nudges + 1)) ;;
    bt_reset) stats_bt_resets=$((stats_bt_resets + 1)) ;;
    degraded) [ "$stats_last_key" = "$key" ] && { stats_unlock; return 0; } ;;
  esac
  stats_last_key=$key
  stats_write
  clean=$(printf '%s' "$detail" | tr '|\r\n' '   ' | cut -c1-160)
  event="$(date '+%m-%d %H:%M:%S')|$now|$kind|$clean"
  tmp="$STATS_EVENTS.tmp.$$"
  keep=$((STATS_EVENT_KEEP - 1))
  { echo "$event"; tail -n "$keep" "$STATS_EVENTS" 2>/dev/null; } > "$tmp" && mv "$tmp" "$STATS_EVENTS"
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
