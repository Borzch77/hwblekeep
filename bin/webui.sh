#!/system/bin/sh
# Strict KSU WebUI backend. No eval, no arbitrary command/log access.
MODDIR=$(cd "$(dirname "$0")/.." && pwd)
. "$MODDIR/bin/lib.sh"

json_str() {
  escaped=$1
  escaped=${escaped//\\/\\\\}
  escaped=${escaped//\"/\\\"}
  escaped=${escaped//$'\r'/}
  escaped=${escaped//$'\t'/\\t}
  escaped=${escaped//$'\n'/\\n}
  printf '"%s"' "$escaped"
}

mask_text() {
  sed 's/[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:\([0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]\)/xx:xx:xx:xx:\1/g'
}

field() { printf '"%s":' "$1"; json_str "$2"; }
number() { printf '"%s":%s' "$1" "${2:-0}"; }
last_kind() { awk -F'|' -v k="$1" '$3==k{print;exit}' "$STATS_EVENTS" 2>/dev/null; }

web_status() {
  ensure_state
  # One read-only snapshot per backend call; all parsers below reuse it.
  APP_PROBE_STATE=$(app_probe)
  BT_SNAPSHOT=$(dumpsys bluetooth_manager 2>/dev/null); BT_SNAPSHOT_SET=1
  PKG_SNAPSHOT=$(dumpsys package "$APP" 2>/dev/null); PKG_SNAPSHOT_SET=1
  clear_stale_app_degraded
  conn=$(connection_state)
  . "$STATS_FILE"
  now=$(now_up)
  connected_sec=$stats_boot_connected_sec
  if [ "$conn" = 1 ] && [ "$stats_conn_started" -gt 0 ]; then connected_sec=$((connected_sec + now - stats_conn_started)); fi
  elapsed=$((now - stats_boot_start_up)); [ "$elapsed" -gt 0 ] || elapsed=1
  availability=$(awk -v c="$connected_sec" -v e="$elapsed" 'BEGIN{printf "%.1f", (c<0?0:(c>e?100:c*100/e))}')
  dp=$(daemon_pid); np=$(notify_pid)
  snap=$(scan_snapshot); set -- $snap; scans=${1:-0}; scan_state=${2:-unsupported}
  scan_info=$(scan_info)
  app_state=$APP_PROBE_STATE; installed=0
  [ "$app_state" = installed ] && installed=1
  [ "$app_state" = unknown ] && app_installed_cached && installed=1
  version_name=$(package_dump | awk -F= '/versionName=/{print $2;exit}')
  if [ "$ACTIVITY" = auto ] || [ -z "$ACTIVITY" ]; then
    activity_state=launcher
  elif package_dump | grep -F "$ACTIVITY" >/dev/null 2>&1; then
    activity_state=available
  else
    activity_state=unknown
  fi
  bt_state=$(bluetooth_dump | awk -F': ' '/ConnectionState:/{print $2;exit}')
  degraded=$(cat "$STATE/degraded" 2>/dev/null)
  version=$(sed -n 's/^version=//p' "$MODDIR/module.prop" | head -n1)
  version_code=$(sed -n 's/^versionCode=//p' "$MODDIR/module.prop" | head -n1)
  printf '{'
  field module_version "$version"; printf ','; number module_version_code "$version_code"; printf ','
  field connected "$conn"; printf ','; number daemon_alive "$([ -n "$dp" ] && echo 1 || echo 0)"; printf ','
  number daemon_pid "${dp:-0}"; printf ','; number watcher_alive "$([ -n "$np" ] && echo 1 || echo 0)"; printf ','
  number watcher_pid "${np:-0}"; printf ','; field scan_state "$scan_state"; printf ','
  number scan_count "$scans"; printf ','; field scan_info "$scan_info"; printf ','
  field watch_filter "${WATCH_ADDR:-auto}"; printf ','; field watch_name "$WATCH_NAME"; printf ','
  field app "$APP"; printf ','; number app_installed "$installed"; printf ','; field app_pm_state "$app_state"; printf ','; field app_version "${version_name:-unknown}"; printf ','
  field activity "$ACTIVITY"; printf ','; field activity_state "$activity_state"; printf ','
  field mode "$MODE"; printf ','; number interval "$INTERVAL"; printf ','; field retry_schedule "$RETRY_SCHEDULE"; printf ','
  field eco_state "$(cat "$STATE/fsm_state" 2>/dev/null || echo unknown)"; printf ','
  number screen_on "$([ "$(cat "$STATE/screen_on" 2>/dev/null)" = 0 ] && echo 0 || echo 1)"; printf ','
  number idle_hold "$IDLE_HOLD"; printf ','; field idle_retry_schedule "$IDLE_RETRY_SCHEDULE"; printf ','
  number location_enabled "$ENABLE_LOCATION"; printf ','; number bt_reset_enabled "$ENABLE_BT_RESET"; printf ','
  field location_mode "$(get_location_mode)"; printf ','; number location_owned "$([ "$(cat "$STATE/loc_owned" 2>/dev/null)" = 1 ] && echo 1 || echo 0)"; printf ','
  field bluetooth_state "${bt_state:-unknown}"; printf ','; field degraded "${degraded:-no}"; printf ','
  field last_reconnect "$(last_kind success)"; printf ','; field last_nudge "$(last_kind nudge)"; printf ','
  field last_bt_reset "$(last_kind bt_reset)"; printf ','; field stats_since "$stats_since"; printf ','
  number stats_disconnects "$stats_disconnects"; printf ','; number stats_attempts "$stats_attempts"; printf ','
  number stats_success "$stats_success"; printf ','; number stats_fail "$stats_fail"; printf ','
  number stats_nudges "$stats_nudges"; printf ','; number stats_bt_resets "$stats_bt_resets"; printf ','
  field availability_boot "$availability"; printf ','; number connected_seconds_boot "$connected_sec"; printf ','
  number uptime "$now"; printf ','; field updated_at "$(date '+%Y-%m-%d %H:%M:%S')"; printf ','
  printf '"events":['
  first=1
  while IFS= read -r event; do
    [ -n "$event" ] || continue
    [ "$first" = 1 ] || printf ','; first=0
    json_str "$event"
  done < "$STATS_EVENTS"
  printf ']}'
  echo
}

web_result() {
  rc=$1; shift
  text=$(printf '%s' "$*" | tail -n 30 | cut -c1-5000)
  printf '{'; number ok "$([ "$rc" = 0 ] && echo 1 || echo 0)"; printf ','
  number exit_code "$rc"; printf ','; field message "$text"; echo '}'
  return "$rc"
}

web_action() {
  action=$1; arg=$2
  ensure_state
  case "$action" in
    start|stop|restart)
      out=$(timeout 20 sh "$MODDIR/bin/hwblekeep" "$action" 2>&1); rc=$?; web_result "$rc" "$out" ;;
    selftest)
      out=$(timeout 25 sh "$MODDIR/bin/hwblekeep" test 2>&1); rc=$?; web_result "$rc" "$out" ;;
    reconnect)
      out=$(HW_MANUAL=1 HW_ENABLE_LOCATION=0 HW_ENABLE_BT_RESET=0 HW_NUDGE_WAIT=20 timeout 30 sh -c 'MODDIR=$1; . "$1/bin/lib.sh"; ensure_state; eval_once force nowait' sh "$MODDIR" 2>&1)
      rc=$?; web_result "$rc" "Manual safe reconnect (location/BT reset disabled).\n$out" ;;
    mode)
      case "$arg" in eco|minimal|balanced|aggressive) ;; *) return 64 ;; esac
      out=$(timeout 20 sh "$MODDIR/bin/hwblekeep" mode "$arg" 2>&1); rc=$?; web_result "$rc" "$out" ;;
    stats_reset)
      out=$(stats_reset 2>&1); rc=$?; web_result "$rc" "Statistics reset at $(date '+%Y-%m-%d %H:%M:%S')" ;;
    *) return 64 ;;
  esac
}

case "${1:-status}" in
  status) [ "$#" = 1 ] || exit 64; web_status | mask_text ;;
  start|stop|restart|selftest|reconnect|stats_reset) [ "$#" = 1 ] || exit 64; web_action "$1" ;;
  mode) [ "$#" = 2 ] || exit 64; web_action mode "$2" ;;
  *) exit 64 ;;
esac
