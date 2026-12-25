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

# Print seconds as a one-decimal fixed string without spawning awk/printf.
tenths_str() {
  t=${1:-0}
  case "$t" in ''|*[!0-9]*) t=0 ;; esac
  if [ "$t" -ge 1000 ]; then echo "100.0"
  else echo "$((t / 10)).$((t % 10))"; fi
}

web_read_module_meta() {
  module_version=""; module_version_code=""
  while IFS='=' read -r mk mv; do
    case "$mk" in
      version) [ -n "$module_version" ] || module_version=$mv ;;
      versionCode) [ -n "$module_version_code" ] || module_version_code=$mv ;;
    esac
  done 2>/dev/null < "$MODDIR/module.prop"
}

web_status() {
  ensure_state
  # One PackageManager query, one BT dump, one combined awk pass. Package
  # metadata (versionName/activity) is cached and re-read only when the APK
  # changes or the TTL expires.
  probe=$(app_probe_info)
  app_state=${probe%%\|*}
  apk_path=${probe#*\|}; [ "$apk_path" = "$probe" ] && apk_path=""
  APP_PROBE_PATH=$apk_path
  APP_PROBE_STATE=$app_state
  installed=0
  [ "$app_state" = installed ] && installed=1
  [ "$app_state" = unknown ] && app_installed_cached && installed=1
  stamp=$(date '+%s|%Y-%m-%d %H:%M:%S')
  now_epoch=${stamp%%\|*}; updated_at=${stamp#*\|}
  package_meta_load "$probe" "$now_epoch"
  version_name=$PKG_META_VERSION
  activity_state=$PKG_META_ACTIVITY

  btfile=$(mktemp "${TMPDIR:-/data/local/tmp}/hwblekeep-webui.XXXXXX" 2>/dev/null)
  if [ -z "$btfile" ]; then btfile="$STATE/webui.bt.$$"; fi
  trap 'rm -f "$btfile"' EXIT INT TERM
  dumpsys bluetooth_manager > "$btfile" 2>/dev/null
  summary=$(bt_summary_file "$btfile" "$installed")
  rm -f "$btfile"
  trap - EXIT INT TERM
  IFS='	' read -r conn scans scan_state scan_info bt_state last_event_dump <<EOF
$summary
EOF

  clear_stale_app_degraded
  . "$STATS_FILE"
  now=$(now_up)
  connected_sec=${stats_boot_connected_sec:-0}
  if [ "$conn" = 1 ] && [ "${stats_conn_started:-0}" -gt 0 ]; then
    connected_sec=$((connected_sec + now - stats_conn_started))
  fi
  elapsed=$((now - ${stats_boot_start_up:-0})); [ "$elapsed" -gt 0 ] || elapsed=1
  avail_t=$((connected_sec * 1000 / elapsed))
  [ "$avail_t" -ge 0 ] || avail_t=0
  [ "$avail_t" -le 1000 ] || avail_t=1000
  availability=$(tenths_str "$avail_t")
  if [ "${stats_idle_success:-0}" -gt 0 ]; then
    idle_avg=$(tenths_str "$(( ${stats_idle_verify_sec_total:-0} * 10 / stats_idle_success ))")
  else idle_avg=0; fi
  if [ "${stats_ver_idle_success:-0}" -gt 0 ]; then
    ver_idle_avg=$(tenths_str "$(( ${stats_ver_idle_verify_sec_total:-0} * 10 / stats_ver_idle_success ))")
  else ver_idle_avg=0; fi
  stats_incomplete=$(( ${stats_attempts:-0} - ${stats_success:-0} - ${stats_fail:-0} ))
  [ "$stats_incomplete" -ge 0 ] || stats_incomplete=0

  dp=$(daemon_pid); np=$(notify_pid)
  IFS= read -r fsm_state 2>/dev/null < "$STATE/fsm_state" || fsm_state=unknown
  IFS= read -r scr_val 2>/dev/null < "$STATE/screen_on" || scr_val=1
  if [ "$scr_val" = 0 ]; then screen_on=0; else screen_on=1; fi
  IFS= read -r degraded_val 2>/dev/null < "$STATE/degraded" || degraded_val=no
  IFS= read -r loc_owned_val 2>/dev/null < "$STATE/loc_owned" || loc_owned_val=0
  [ "$loc_owned_val" = 1 ] || loc_owned_val=0
  IFS= read -r next_up 2>/dev/null < "$STATE/next_attempt_up" || next_up=""
  next_idle_in="-"
  case "$next_up" in
    ''|*[!0-9]*) ;;
    *) next_idle_in=$((next_up - now)); [ "$next_idle_in" -ge 0 ] || next_idle_in=0 ;;
  esac
  IFS= read -r attempt_no_val 2>/dev/null < "$STATE/attempt_no" || attempt_no_val=0
  IFS= read -r backoff_no_val 2>/dev/null < "$STATE/backoff_no" || backoff_no_val=0
  case "$attempt_no_val" in ''|*[!0-9]*) attempt_no_val=0 ;; esac
  case "$backoff_no_val" in ''|*[!0-9]*) backoff_no_val=0 ;; esac

  web_read_module_meta
  last_success=""; last_nudge=""; last_bt_reset=""; last_failure=""
  if [ -r "$STATS_EVENTS" ]; then
    while IFS='|' read -r ed et ek erest; do
      [ -n "$ek" ] || continue
      case "$ek" in
        success) [ -n "$last_success" ] || last_success="$ed|$et|$ek|$erest" ;;
        nudge) [ -n "$last_nudge" ] || last_nudge="$ed|$et|$ek|$erest" ;;
        bt_reset) [ -n "$last_bt_reset" ] || last_bt_reset="$ed|$et|$ek|$erest" ;;
        failure) [ -n "$last_failure" ] || last_failure="$ed|$et|$ek|$erest" ;;
      esac
    done < "$STATS_EVENTS"
  fi
  [ -n "$scan_info" ] || scan_info="-"
  last_event=${last_event_dump:-$last_event}
  [ -n "$last_event" ] || last_event=""
  watch_name=${WATCH_NAME:-}
  nudge_method=${NUDGE_METHOD:-none}

  printf '{'
  field module_version "$module_version"; printf ','; number module_version_code "${module_version_code:-0}"; printf ','
  field connected "$conn"; printf ','; number daemon_alive "$([ -n "$dp" ] && echo 1 || echo 0)"; printf ','
  number daemon_pid "${dp:-0}"; printf ','; number watcher_alive "$([ -n "$np" ] && echo 1 || echo 0)"; printf ','
  number watcher_pid "${np:-0}"; printf ','; field scan_state "$scan_state"; printf ','
  number scan_count "${scans:-0}"; printf ','; field scan_info "$scan_info"; printf ','
  field watch_filter "${WATCH_ADDR:-auto}"; printf ','; field watch_name "$watch_name"; printf ','
  field app "$APP"; printf ','; number app_installed "$installed"; printf ','; field app_pm_state "$app_state"; printf ','; field app_version "${version_name:-unknown}"; printf ','
  field activity "$ACTIVITY"; printf ','; field activity_state "$activity_state"; printf ','
  field mode "$MODE"; printf ','; number interval "$INTERVAL"; printf ','; field retry_schedule "$RETRY_SCHEDULE"; printf ','
  field eco_state "$fsm_state"; printf ','
  number screen_on "$screen_on"; printf ','; number idle_hold "$IDLE_HOLD"; printf ','; field idle_retry_schedule "$IDLE_RETRY_SCHEDULE"; printf ','
  field next_idle_in "$next_idle_in"; printf ','; number attempt_no "$attempt_no_val"; printf ','; number backoff_no "$backoff_no_val"; printf ','
  number location_enabled "$ENABLE_LOCATION"; printf ','; number bt_reset_enabled "$ENABLE_BT_RESET"; printf ','
  number protect_enabled "$ENABLE_PROTECT"; printf ','; number appop_enabled "$ENABLE_APPOP"; printf ','; number perms_enabled "$ENABLE_PERMS"; printf ','
  field nudge_method "$nudge_method"; printf ','
  field location_mode "$(get_location_mode)"; printf ','; number location_owned "$loc_owned_val"; printf ','
  field bluetooth_state "${bt_state:-unknown}"; printf ','; field degraded "${degraded_val:-no}"; printf ','
  field last_event "$last_event"; printf ','
  field last_reconnect "$last_success"; printf ','; field last_nudge "$last_nudge"; printf ','
  field last_bt_reset "$last_bt_reset"; printf ','; field last_failure "$last_failure"; printf ','
  field stats_since "$stats_since"; printf ','
  number stats_disconnects "${stats_disconnects:-0}"; printf ','; number stats_attempts "${stats_attempts:-0}"; printf ','
  number stats_success "${stats_success:-0}"; printf ','; number stats_fail "${stats_fail:-0}"; printf ','
  number stats_nudges "${stats_nudges:-0}"; printf ','; number stats_bt_resets "${stats_bt_resets:-0}"; printf ','
  number stats_incomplete "$stats_incomplete"; printf ','
  number stats_idle_attempts "${stats_idle_attempts:-0}"; printf ','; number stats_idle_success "${stats_idle_success:-0}"; printf ','
  number stats_idle_fail "${stats_idle_fail:-0}"; printf ','; field idle_avg_sec "$idle_avg"; printf ','
  number stats_manual_attempts "${stats_manual_attempts:-0}"; printf ','; number stats_manual_success "${stats_manual_success:-0}"; printf ','
  number stats_manual_fail "${stats_manual_fail:-0}"; printf ','
  number stats_fail_launch "${stats_fail_launch:-0}"; printf ','; number stats_fail_crash "${stats_fail_crash:-0}"; printf ','
  number stats_fail_no_link "${stats_fail_no_link:-0}"; printf ','; number stats_fail_link_lost "${stats_fail_link_lost:-0}"; printf ','
  number stats_fail_other "${stats_fail_other:-0}"; printf ','
  field stats_ver "${stats_ver:-}"; printf ','; field stats_ver_since "${stats_ver_since:-}"; printf ','
  number stats_ver_idle_attempts "${stats_ver_idle_attempts:-0}"; printf ','; number stats_ver_idle_success "${stats_ver_idle_success:-0}"; printf ','
  number stats_ver_idle_fail "${stats_ver_idle_fail:-0}"; printf ','; field ver_idle_avg_sec "$ver_idle_avg"; printf ','
  number stats_ver_manual_attempts "${stats_ver_manual_attempts:-0}"; printf ','; number stats_ver_manual_success "${stats_ver_manual_success:-0}"; printf ','
  number stats_ver_manual_fail "${stats_ver_manual_fail:-0}"; printf ','; number stats_ver_fail "${stats_ver_fail:-0}"; printf ','
  field availability_boot "$availability"; printf ','; number connected_seconds_boot "$connected_sec"; printf ','
  number uptime "$now"; printf ','; field updated_at "$updated_at"; printf ','
  printf '"events":['
  first=1
  if [ -r "$STATS_EVENTS" ]; then
    while IFS= read -r event; do
      [ -n "$event" ] || continue
      [ "$first" = 1 ] || printf ','; first=0
      json_str "$event"
    done < "$STATS_EVENTS"
  fi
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
