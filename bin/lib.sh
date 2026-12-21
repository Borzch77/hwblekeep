#!/system/bin/sh
# Shared helpers for hwblekeep (MODDIR must be set by caller)

STATE=${HW_STATE:-/data/adb/hwblekeep}
LOG=$STATE/log
LOGFILE=$STATE/log
PIDFILE=$STATE/daemon.pid
NOTIFY_PIDFILE=$STATE/notify.pid
TRIGGER_DIR=$STATE/triggers
LOCKDIR=$STATE/eval.lock

# defaults (overridden by /data/adb/hwblekeep/config.conf)
MODE=balanced
INTERVAL=600
OOM_ADJ=0
ENABLE_PROTECT=0
ENABLE_APPOP=0
ENABLE_PERMS=0
ENABLE_LOCATION=1
LOCATION_MODE=2
LOCATION_GRACE=5
LOCATION_WAIT=45
NUDGE_WAIT=90
NUDGE_METHOD=activity
ENABLE_NOTIFY_WATCH=1
NOTIFY_DEBOUNCE=20
NOTIFY_IGNORE_PKGS="com.huawei.health com.nb4a llc.itdev.incy anddea.youtube"
RETRY_SCHEDULE="60 300 900 1800 3600"
ENABLE_REVIVE=1
ENABLE_NUDGE=1
ENABLE_BT_RESET=0
BT_RESET_AFTER=1200
BT_RESET_COOLDOWN=1800
APP=com.huawei.health
ACTIVITY=com.huawei.health/.MainActivity
WATCH_ADDR=ba:56
LOG=1

ensure_state() {
  mkdir -p "$STATE" "$TRIGGER_DIR"
  if [ ! -f "$STATE/config.conf" ]; then
    cp "$MODDIR/config.conf" "$STATE/config.conf"
  else
    # add new keys introduced by updates, keep user's values
    tmp="$STATE/config.conf.tmp"
    cp "$STATE/config.conf" "$tmp"
    while IFS= read -r line; do
      case "$line" in ''|'#'*) continue ;; esac
      k=${line%%=*}
      grep -q "^$k=" "$tmp" 2>/dev/null || printf '%s\n' "$line" >> "$tmp"
    done < "$MODDIR/config.conf"
    mv "$tmp" "$STATE/config.conf"
  fi
  if [ ! -f "$STATE/.migrated_v12" ]; then
    # One-time v1.2.0 migration: drop legacy battery-hostile defaults.
    sed -i \
      -e 's|^INTERVAL=.*|INTERVAL=600|' \
      -e 's|^ENABLE_PROTECT=.*|ENABLE_PROTECT=0|' \
      -e 's|^ENABLE_APPOP=.*|ENABLE_APPOP=0|' \
      -e 's|^ENABLE_PERMS=.*|ENABLE_PERMS=0|' \
      -e 's|^LOCATION_WAIT=.*|LOCATION_WAIT=45|' \
      -e 's|^LOCATION_GRACE=.*|LOCATION_GRACE=5|' \
      -e 's|^LOCATION_MODE=.*|LOCATION_MODE=2|' \
      "$STATE/config.conf" 2>/dev/null
    echo 1 > "$STATE/.migrated_v12"
  fi
  # shellcheck disable=SC1090
  . "$STATE/config.conf"
  # test hooks (optional env overrides)
  [ -n "$HW_INTERVAL" ] && INTERVAL=$HW_INTERVAL
  [ -n "$HW_NUDGE_WAIT" ] && NUDGE_WAIT=$HW_NUDGE_WAIT
  [ -n "$HW_LOCATION_WAIT" ] && LOCATION_WAIT=$HW_LOCATION_WAIT
  [ -n "$HW_LOCATION_GRACE" ] && LOCATION_GRACE=$HW_LOCATION_GRACE
  [ -n "$HW_LOCATION_MODE" ] && LOCATION_MODE=$HW_LOCATION_MODE
  [ -n "$HW_RETRY_SCHEDULE" ] && RETRY_SCHEDULE=$HW_RETRY_SCHEDULE
  [ -n "$HW_NOTIFY_DEBOUNCE" ] && NOTIFY_DEBOUNCE=$HW_NOTIFY_DEBOUNCE
  return 0
}

log_msg() {
  [ "$LOG" = "1" ] || return 0
  printf '%s %s\n' "$(date '+%m-%d %H:%M:%S')" "$*" >> "$LOGFILE"
  size=$(wc -c < "$LOGFILE" 2>/dev/null || echo 0)
  if [ "$size" -gt 65536 ]; then
    tail -n 120 "$LOGFILE" > "$LOGFILE.tmp" 2>/dev/null && mv "$LOGFILE.tmp" "$LOGFILE"
  fi
}

now_up() {
  cut -d. -f1 /proc/uptime 2>/dev/null || date +%s
}

boot_id() {
  cat /proc/sys/kernel/random/boot_id 2>/dev/null
}

app_pid() {
  pidof "$APP" 2>/dev/null | awk '{print $1}'
}

get_location_mode() {
  settings get secure location_mode 2>/dev/null
}

# prints 1 if really connected to the watch: main process alive + live GATT
# connection for watch address + adapter not globally disconnected.
is_connected() {
  p=$(app_pid)
  [ -n "$p" ] || { echo 0; return; }
  out=$(dumpsys bluetooth_manager 2>/dev/null | awk -v addr="$WATCH_ADDR" '
    /^AdapterProperties/ { ap=1 }
    ap && /ConnectionState:/ {
      if (index($0, "STATE_DISCONNECTED")) adisc=1
      ap=0
    }
    /^GATT Client Map/ { map=1; next }
    /^GATT Server Map/ { map=0 }
    map && /^  com\.huawei\.health/ { app=1; next }
    map && app && /^[[:space:]]*$/ { app=0; next }
    map && app && /Connections:/ { c=$NF }
    map && app {
      l=tolower($0)
      if (index(l, addr)) found=1
    }
    END {
      if (adisc) print 0
      else if (c+0 > 0 && found) print 1
      else print 0
    }
  ')
  echo "${out:-0}"
}

last_event() {
  dumpsys bluetooth_manager 2>/dev/null | awk -v addr="$WATCH_ADDR" '
    /Connection Events:/ { f=1; next }
    f && /^[[:space:]]*$/ { exit }
    f && index(tolower($0), addr) { print; exit }
  ' | sed 's/^[[:space:]]*//'
}

# prints: <scans_started> <none|active|suspended>
scan_snapshot() {
  dumpsys bluetooth_manager 2>/dev/null | awk '
    /^GATT Scanner Map/ { sec=1; next }
    /^GATT Client Map/ { sec=0; inapp=0; inblk=0 }
    sec && /^  com\.huawei\.health( |$)/ { inapp=1; next }
    sec && inapp && /^[[:space:]]*$/ { inapp=0; inblk=0; next }
    sec && inapp && /LE scans \(started\/stopped\)/ {
      line=$0
      sub(/^[^:]*:/, "", line)
      split(line, a, "/")
      gsub(/[[:space:]]/, "", a[1])
      started=a[1]+0
      next
    }
    sec && inapp && /^[[:space:]]+[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9] - [0-9]+ms / {
      if (have) { ldur=dur; lres=res; lsup=sup; lact=act }
      have=1
      dur=0; res=0; sup=0; act=0; inblk=1
      for (i=1; i<=NF; i++) {
        if ($i ~ /^[0-9]+ms$/) { dur=$i+0 }
        if ($i == "Filter") { res=$(i+1)+0 }
      }
      next
    }
    sec && inapp && inblk && /Suspended Time:/ {
      for (i=1; i<=NF; i++) {
        if ($i == "Suspended") { sup=$(i+2)+0 }
        if ($i == "Active") { act=$(i+5)+0 }
      }
      next
    }
    END {
      if (have) { ldur=dur; lres=res; lsup=sup; lact=act }
      st="none"
      if (have) {
        if (lres > 0) st="active"
        else if (lsup > 0 && ldur > 0 && lsup*10 >= ldur*9 && lact*10 < ldur) st="suspended"
        else st="active"
      } else if (started > 0) {
        st="none"
      }
      print started+0, st
    }'
}

scan_info() {
  dumpsys bluetooth_manager 2>/dev/null | awk '
    /^  com\.huawei\.health( |$)/ { f=1; next }
    f && /^[[:space:]]*$/ { exit }
    f && /Total number of results/ { r=$0 }
    f && /Suspended Time/ { s=$0 }
    f && /results \(/ { l=$0 }
    END {
      gsub(/^[[:space:]]+/, "", r); gsub(/^[[:space:]]+/, "", l); gsub(/^[[:space:]]+/, "", s)
      print (l ? l : "-") (s ? " | " s : "") (r ? " | " r : "")
    }'
}

retry_delay() {
  n=${1:-1}
  i=0; last=60
  for v in $RETRY_SCHEDULE; do
    i=$((i + 1))
    last=$v
    if [ "$n" -le "$i" ]; then
      echo "$v"
      return 0
    fi
  done
  echo "$last"
}

next_wait() {
  now=$(now_up)
  if [ "$(cat "$STATE/was_connected" 2>/dev/null)" = "1" ]; then
    w=${INTERVAL:-600}
  else
    next=$(cat "$STATE/next_attempt_up" 2>/dev/null)
    if [ -n "$next" ]; then
      w=$((next - now))
    else
      w=30
    fi
  fi
  [ "$w" -lt 5 ] && w=5
  echo "$w"
}

apply_perms_once() {
  [ "$ENABLE_PERMS" = "1" ] || return 0
  pm grant "$APP" android.permission.ACCESS_BACKGROUND_LOCATION >/dev/null 2>&1
}

apply_appops_once() {
  [ "$ENABLE_APPOP" = "1" ] || return 0
  cmd deviceidle whitelist +"$APP" >/dev/null 2>&1
  am set-standby-bucket "$APP" 5 >/dev/null 2>&1
  for op in RUN_ANY_IN_BACKGROUND RUN_IN_BACKGROUND WAKE_LOCK START_FOREGROUND BLUETOOTH_SCAN FINE_LOCATION COARSE_LOCATION; do
    cmd appops set "$APP" "$op" allow >/dev/null 2>&1
  done
}

# One-time v1.2.0 cleanup: remove exemptions the old default module added.
cleanup_legacy_exemptions() {
  [ "$ENABLE_APPOP" = "1" ] && return 0
  [ "$(cat "$STATE/.legacy_cleanup_v12" 2>/dev/null)" = "1" ] && return 0
  cmd deviceidle whitelist -"$APP" >/dev/null 2>&1
  am set-standby-bucket "$APP" active >/dev/null 2>&1
  for op in RUN_ANY_IN_BACKGROUND RUN_IN_BACKGROUND WAKE_LOCK START_FOREGROUND; do
    cmd appops set "$APP" "$op" default >/dev/null 2>&1
  done
  echo 1 > "$STATE/.legacy_cleanup_v12"
  log_msg "cleanup: removed legacy deviceidle/standby/appops exemptions"
}

protect_pid() {
  [ "$ENABLE_PROTECT" = "1" ] || return 0
  p=$1
  [ -n "$p" ] || return 0
  [ -d "/proc/$p" ] || return 0
  if [ "$ENABLE_PROTECT" = "1" ]; then
    cur=$(cat "/proc/$p/oom_score_adj" 2>/dev/null)
    if [ "$cur" != "$OOM_ADJ" ]; then
      echo "$OOM_ADJ" > "/proc/$p/oom_score_adj" 2>/dev/null
    fi
  fi
  for f in /sys/fs/cgroup/uid_*/pid_"$p"/cgroup.freeze; do
    [ -f "$f" ] || continue
    if [ "$(cat "$f" 2>/dev/null)" = "1" ]; then
      echo 0 > "$f" 2>/dev/null
    fi
  done
  return 0
}

# Restore location only if we enabled it ourselves and user did not change it.
restore_location() {
  [ "$(cat "$STATE/loc_owned" 2>/dev/null)" = "1" ] || {
    rm -f "$STATE/loc_owned" "$STATE/loc_prev"
    return 0
  }
  prev=$(cat "$STATE/loc_prev" 2>/dev/null)
  cur=$(get_location_mode)
  case "$cur" in
    0|""|null)
      log_msg "location: already off"
      ;;
    "$LOCATION_MODE")
      if [ "$prev" = "0" ]; then
        settings put secure location_mode 0 >/dev/null 2>&1
        log_msg "location: restored to off (was enabled temporarily)"
      else
        log_msg "location: left on (prev=$prev)"
      fi
      ;;
    *)
      log_msg "location: left as-is (changed externally: cur=$cur prev=$prev)"
      ;;
  esac
  rm -f "$STATE/loc_owned" "$STATE/loc_prev"
}

# Enable location only when currently OFF. Returns 0 if we enabled it.
enable_location_tmp() {
  cur=$(get_location_mode)
  case "$cur" in
    0|""|null) ;;
    *) return 1 ;;
  esac
  echo 0 > "$STATE/loc_prev"
  echo 1 > "$STATE/loc_owned"
  settings put secure location_mode "$LOCATION_MODE" >/dev/null 2>&1
  new=$(get_location_mode)
  if [ "$new" != "$LOCATION_MODE" ]; then
    log_msg "location: failed to enable (mode=$new want=$LOCATION_MODE)"
    rm -f "$STATE/loc_owned" "$STATE/loc_prev"
    return 1
  fi
  log_msg "location: enabled temporarily mode=$LOCATION_MODE (was off)"
  return 0
}

do_nudge() {
  case "$NUDGE_METHOD" in
    service)
      am start-service -n "$APP/.receiver.PullPackageService" -a com.huawei.health.wear.golf.device_pull >/dev/null 2>&1
      ;;
    both)
      am start-service -n "$APP/.receiver.PullPackageService" -a com.huawei.health.wear.golf.device_pull >/dev/null 2>&1
      am start -n "$ACTIVITY" --activity-single-top >/dev/null 2>&1
      ;;
    *)
      am start -n "$ACTIVITY" --activity-single-top >/dev/null 2>&1
      ;;
  esac
}

WAKE_LOCK_SECS=200

acquire_attempt_wake() {
  name="hwblekeep-attempt-$$"
  echo "$name" > "$STATE/attempt_wake" 2>/dev/null
  echo "$name" > /sys/power/wake_lock 2>/dev/null || true
  # Detached watchdog: releases the lock even if the attempt process is killed.
  if command -v setsid >/dev/null 2>&1; then
    setsid sh -c "sleep $WAKE_LOCK_SECS; echo '$name' > /sys/power/wake_unlock 2>/dev/null" >/dev/null 2>&1 < /dev/null &
  else
    ( sleep "$WAKE_LOCK_SECS"; echo "$name" > /sys/power/wake_unlock 2>/dev/null ) >/dev/null 2>&1 < /dev/null &
  fi
}

release_attempt_wake() {
  name=$(cat "$STATE/attempt_wake" 2>/dev/null)
  if [ -n "$name" ]; then
    echo "$name" > /sys/power/wake_unlock 2>/dev/null || true
    rm -f "$STATE/attempt_wake"
  fi
  return 0
}

wait_connected() {
  secs=$1
  i=0
  while [ "$i" -lt "$secs" ]; do
    [ "$(is_connected)" = "1" ] && return 0
    sleep 5
    i=$((i + 5))
  done
  [ "$(is_connected)" = "1" ]
}

# Attempt reconnect: first without touching location, then temporarily enable
# location only if the app really scans and its scan is suspended.
do_attempt() {
  down=${1:-0}
  pid=$(app_pid)
  if [ -z "$pid" ] && [ "$ENABLE_REVIVE" != "1" ]; then
    log_msg "attempt: skipped (main process dead, ENABLE_REVIVE=0)"
    return 1
  fi
  if [ -n "$pid" ] && [ "$ENABLE_NUDGE" != "1" ]; then
    log_msg "attempt: skipped (alive, ENABLE_NUDGE=0)"
    return 1
  fi
  echo $$ > "$STATE/attempt_pid"
  boot_id > "$STATE/attempt_boot"
  acquire_attempt_wake
  loc=$(get_location_mode)
  snap=$(scan_snapshot)
  s_before=$(echo "$snap" | awk '{print $1+0}')
  log_msg "attempt: down=${down}s pid=${pid:-dead} loc=$loc scans=$s_before${HW_TRIGGER:+ trigger=$HW_TRIGGER}"

  do_nudge
  if wait_connected "$NUDGE_WAIT"; then
    log_msg "attempt: reconnected without touching location (wait=${NUDGE_WAIT}s)"
    rm -f "$STATE/attempt_pid" "$STATE/attempt_boot"
    release_attempt_wake
    return 0
  fi

  pid=$(app_pid)
  snap=$(scan_snapshot)
  s_after=$(echo "$snap" | awk '{print $1+0}')
  st=$(echo "$snap" | awk '{print $2}')
  log_msg "attempt: still down after ${NUDGE_WAIT}s (pid=${pid:-dead} scans=${s_before}->${s_after} last_scan=$st)"

  # Location is only allowed when the app actually scanned during the wait,
  # the scan was suspended, and location is currently off.
  if [ "$ENABLE_LOCATION" != "1" ]; then
    log_msg "attempt: location assist disabled -> no location change"
  elif [ -z "$pid" ]; then
    log_msg "attempt: process missing -> no location change"
  elif [ "$s_after" -le "$s_before" ]; then
    log_msg "attempt: no new scans -> location not needed"
  elif [ "$st" != "suspended" ]; then
    log_msg "attempt: scan state=$st -> location not needed"
  else
    cur=$(get_location_mode)
    case "$cur" in
      0|""|null)
        if enable_location_tmp; then
          if wait_connected "$LOCATION_WAIT"; then
            log_msg "attempt: reconnected with temporary location mode=$LOCATION_MODE (wait<=${LOCATION_WAIT}s)"
            sleep "$LOCATION_GRACE"
            restore_location
            rm -f "$STATE/attempt_pid" "$STATE/attempt_boot"
            release_attempt_wake
            if [ "$(is_connected)" = "1" ]; then
              return 0
            fi
            return 1
          fi
          log_msg "attempt: still down after ${LOCATION_WAIT}s with location -> restoring"
          restore_location
        fi
        ;;
      *)
        log_msg "attempt: location already mode=$cur -> not touching"
        ;;
    esac
  fi

  rm -f "$STATE/attempt_pid" "$STATE/attempt_boot"
  release_attempt_wake
  return 1
}

bt_reset() {
  svc bluetooth disable >/dev/null 2>&1
  sleep 3
  svc bluetooth enable >/dev/null 2>&1
}

acquire_lock() {
  mode=${1:-wait}
  tries=0
  while ! mkdir "$LOCKDIR" 2>/dev/null; do
    lp=$(cat "$LOCKDIR/pid" 2>/dev/null)
    if [ -z "$lp" ]; then
      sleep 0.2 2>/dev/null || sleep 1
      lp=$(cat "$LOCKDIR/pid" 2>/dev/null)
    fi
    if [ -z "$lp" ] || [ ! -d "/proc/$lp" ]; then
      rm -rf "$LOCKDIR"
      continue
    fi
    [ "$mode" = "wait" ] || return 1
    tries=$((tries + 1))
    [ "$tries" -lt 300 ] || return 1
    sleep 1
  done
  echo $$ > "$LOCKDIR/pid"
  return 0
}

release_lock() {
  rm -rf "$LOCKDIR"
}

# One evaluation tick. $1 = "force" runs a reconnect attempt immediately.
# $2 = lock mode: "wait" (default) or "nowait".
eval_once() {
  force=$1
  lmode=${2:-wait}
  if ! acquire_lock "$lmode"; then
    log_msg "eval: busy -> skipped"
    return 0
  fi
  _eval_once "$force"
  rc=$?
  release_lock
  return $rc
}

_eval_once() {
  force=$1
  now=$(now_up)
  # Exclusive eval lock: any leftover wake lock belongs to a dead attempt.
  release_attempt_wake

  # Recover if a previous attempt process died while location was enabled.
  if [ "$(cat "$STATE/loc_owned" 2>/dev/null)" = "1" ]; then
    ap=$(cat "$STATE/attempt_pid" 2>/dev/null)
    ab=$(cat "$STATE/attempt_boot" 2>/dev/null)
    cb=$(boot_id)
    if [ -z "$ap" ] || [ "$ab" != "$cb" ] || [ ! -d "/proc/$ap" ]; then
      rm -f "$STATE/attempt_pid" "$STATE/attempt_boot"
      log_msg "recovery: stale attempt with location owned -> restoring"
      restore_location
    fi
  fi

  pid=$(app_pid)
  [ -n "$pid" ] && protect_pid "$pid"
  conn=$(is_connected)
  if [ "$conn" = "1" ]; then
    rm -f "$STATE/disc_since_up" "$STATE/next_attempt_up" "$STATE/attempt_no"
    [ "$(cat "$STATE/loc_owned" 2>/dev/null)" = "1" ] && restore_location
    if [ "$(cat "$STATE/was_connected" 2>/dev/null)" != "1" ]; then
      echo 1 > "$STATE/was_connected"
      log_msg "connected pid=${pid:-?} adj=$(cat "/proc/${pid:-0}/oom_score_adj" 2>/dev/null) loc=$(get_location_mode)"
    fi
    return 0
  fi
  echo 0 > "$STATE/was_connected"

  if [ ! -f "$STATE/disc_since_up" ]; then
    echo "$now" > "$STATE/disc_since_up"
    rm -f "$STATE/attempt_no"
    echo "$now" > "$STATE/next_attempt_up"
  fi
  since=$(cat "$STATE/disc_since_up" 2>/dev/null)
  [ -n "$since" ] || since=$now
  if [ "$since" -gt "$now" ]; then
    # uptime went backwards (reboot): reset episode timer
    echo "$now" > "$STATE/disc_since_up"
    since=$now
    rm -f "$STATE/attempt_no"
    echo "$now" > "$STATE/next_attempt_up"
  fi
  down=$((now - since))
  [ -f "$STATE/next_attempt_up" ] || echo "$now" > "$STATE/next_attempt_up"
  next=$(cat "$STATE/next_attempt_up" 2>/dev/null || echo 0)

  if [ "$force" = "force" ] || [ "$now" -ge "$next" ]; then
    if do_attempt "$down"; then
      rm -f "$STATE/disc_since_up" "$STATE/next_attempt_up" "$STATE/attempt_no"
      echo 1 > "$STATE/was_connected"
      log_msg "connected (after attempt) pid=$(app_pid) loc=$(get_location_mode)"
      return 0
    fi
    n=$(cat "$STATE/attempt_no" 2>/dev/null || echo 0)
    n=$((n + 1))
    echo "$n" > "$STATE/attempt_no"
    delay=$(retry_delay "$n")
    after=$(now_up)
    echo $((after + delay)) > "$STATE/next_attempt_up"
    log_msg "attempt: failed #${n}, next in ${delay}s"
  fi

  # Strategy: optional Bluetooth radio reset for stuck stack (aggressive).
  if [ "$ENABLE_BT_RESET" = "1" ] && [ "$down" -ge "$BT_RESET_AFTER" ]; then
    lastb=$(cat "$STATE/last_bt_reset_up" 2>/dev/null || echo 0)
    if [ "$force" = "force" ] || [ $((now - lastb)) -ge "$BT_RESET_COOLDOWN" ]; then
      log_msg "bt reset: disconnected ${down}s"
      echo "$now" > "$STATE/last_bt_reset_up"
      bt_reset
    fi
  fi
  return 0
}

wake_daemon() {
  sp=$(cat "$STATE/sleep.pid" 2>/dev/null)
  [ -n "$sp" ] || return 0
  if [ -r "/proc/$sp/cmdline" ] && tr '\0' ' ' < "/proc/$sp/cmdline" 2>/dev/null | grep -q "sleep"; then
    kill "$sp" 2>/dev/null || true
  fi
  return 0
}

daemon_pid() {
  p=$(cat "$PIDFILE" 2>/dev/null)
  if [ -n "$p" ] && [ -r "/proc/$p/cmdline" ] && tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q "daemon.sh"; then
    echo "$p"
  fi
}

notify_pid() {
  p=$(cat "$NOTIFY_PIDFILE" 2>/dev/null)
  if [ -n "$p" ] && [ -r "/proc/$p/cmdline" ] && tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q "notify-watch.sh"; then
    echo "$p"
  fi
}

start_notify_watch() {
  [ "$ENABLE_NOTIFY_WATCH" = "1" ] || return 0
  [ -f "$MODDIR/bin/notify-watch.sh" ] || return 0
  if [ -n "$(notify_pid)" ]; then return 0; fi
  if command -v setsid >/dev/null 2>&1; then
    setsid sh "$MODDIR/bin/notify-watch.sh" >/dev/null 2>&1 < /dev/null &
  else
    ( sh "$MODDIR/bin/notify-watch.sh" >/dev/null 2>&1 < /dev/null & )
  fi
  sleep 1
}

stop_notify_watch() {
  p=$(notify_pid)
  if [ -n "$p" ]; then
    kill -TERM -- "-$p" 2>/dev/null || true
    kill -TERM "$p" 2>/dev/null || true
    i=0
    while [ "$i" -lt 5 ] && [ -d "/proc/$p" ]; do
      sleep 0.2 2>/dev/null || sleep 1
      i=$((i + 1))
    done
    kill -KILL -- "-$p" 2>/dev/null || true
    kill -KILL "$p" 2>/dev/null || true
  fi
  rm -f "$NOTIFY_PIDFILE"
}

start_daemon() {
  stop_daemon quiet
  ensure_state
  cleanup_legacy_exemptions
  if [ -z "$(daemon_pid)" ]; then
    if command -v setsid >/dev/null 2>&1; then
      setsid sh "$MODDIR/bin/daemon.sh" >/dev/null 2>&1 < /dev/null &
    elif command -v nohup >/dev/null 2>&1; then
      nohup sh "$MODDIR/bin/daemon.sh" >/dev/null 2>&1 < /dev/null &
    else
      ( sh "$MODDIR/bin/daemon.sh" >/dev/null 2>&1 < /dev/null & )
    fi
    sleep 1
  fi
  start_notify_watch
}

trigger_pid() {
  p=$1
  if [ -n "$p" ] && [ -r "/proc/$p/cmdline" ] && tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q "notify-trigger.sh"; then
    echo "$p"
  fi
}

stop_notify_triggers() {
  [ -d "$TRIGGER_DIR" ] || return 0
  for f in "$TRIGGER_DIR"/*.pid; do
    [ -f "$f" ] || continue
    p=$(trigger_pid "$(cat "$f" 2>/dev/null)")
    if [ -n "$p" ]; then
      kill -TERM -- "-$p" 2>/dev/null || true
      kill -TERM "$p" 2>/dev/null || true
      i=0
      while [ "$i" -lt 30 ] && [ -d "/proc/$p" ]; do
        sleep 0.2 2>/dev/null || sleep 1
        i=$((i + 1))
      done
      kill -KILL -- "-$p" 2>/dev/null || true
      kill -KILL "$p" 2>/dev/null || true
    fi
    rm -f "$f"
  done
}

stop_daemon() {
  # Stop producers first, then every process that can own location/eval state.
  stop_notify_watch
  stop_notify_triggers
  p=$(daemon_pid)
  if [ -n "$p" ]; then
    sp=$(cat "$STATE/sleep.pid" 2>/dev/null)
    kill -TERM -- "-$p" 2>/dev/null || true
    kill -TERM "$p" 2>/dev/null || true
    if [ -n "$sp" ] && [ -r "/proc/$sp/cmdline" ] && tr '\0' ' ' < "/proc/$sp/cmdline" 2>/dev/null | grep -q "sleep"; then
      kill -TERM "$sp" 2>/dev/null || true
    fi
    i=0
    while [ "$i" -lt 30 ] && [ -d "/proc/$p" ]; do
      sleep 0.2 2>/dev/null || sleep 1
      i=$((i + 1))
    done
    kill -KILL -- "-$p" 2>/dev/null || true
    kill -KILL "$p" 2>/dev/null || true
  fi
  rm -f "$PIDFILE" "$STATE/sleep.pid"
  # Also recovers after KILL, where shell traps cannot run.
  release_attempt_wake
  restore_location
  [ "$1" = "quiet" ] || echo "stopped"
}
