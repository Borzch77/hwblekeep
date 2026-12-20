#!/system/bin/sh
# Shared helpers for hwblekeep (MODDIR must be set by caller)

STATE=/data/adb/hwblekeep
LOG=$STATE/log
LOGFILE=$STATE/log
PIDFILE=$STATE/daemon.pid

# defaults (overridden by /data/adb/hwblekeep/config.conf)
MODE=balanced
INTERVAL=180
OOM_ADJ=0
ENABLE_PROTECT=1
ENABLE_APPOP=1
ENABLE_PERMS=1
ENABLE_LOCATION=1
NUDGE_METHOD=activity
ENABLE_REVIVE=1
ENABLE_NUDGE=1
NUDGE_COOLDOWN=900
REVIVE_COOLDOWN=300
MAX_NUDGES=4
ENABLE_BT_RESET=0
BT_RESET_AFTER=1200
BT_RESET_COOLDOWN=1800
APP=com.huawei.health
ACTIVITY=com.huawei.health/.MainActivity
WATCH_ADDR=ba:56
LOG=1

ensure_state() {
  mkdir -p "$STATE"
  [ -f "$STATE/config.conf" ] || cp "$MODDIR/config.conf" "$STATE/config.conf"
  # shellcheck disable=SC1090
  . "$STATE/config.conf"
}

log_msg() {
  [ "$LOG" = "1" ] || return 0
  printf '%s %s\n' "$(date '+%m-%d %H:%M:%S')" "$*" >> "$LOGFILE"
  size=$(wc -c < "$LOGFILE" 2>/dev/null || echo 0)
  if [ "$size" -gt 65536 ]; then
    tail -n 120 "$LOGFILE" > "$LOGFILE.tmp" 2>/dev/null && mv "$LOGFILE.tmp" "$LOGFILE"
  fi
}

app_pid() {
  pidof "$APP" 2>/dev/null | awk '{print $1}'
}

# prints 1 if connected, 0 otherwise
is_connected() {
  line=$(dumpsys bluetooth_manager 2>/dev/null | awk -v addr="$WATCH_ADDR" '
    /Connection Events:/ { f=1; next }
    f && /^[[:space:]]*$/ { exit }
    f && index($0, addr) { print; exit }
  ')
  case "$line" in
    *DISCONNECTED*) echo 0 ;;
    *CONNECTED*) echo 1 ;;
    *) echo 0 ;;
  esac
}

last_event() {
  dumpsys bluetooth_manager 2>/dev/null | awk -v addr="$WATCH_ADDR" '
    /Connection Events:/ { f=1; next }
    f && /^[[:space:]]*$/ { exit }
    f && index($0, addr) { print; exit }
  ' | sed 's/^[[:space:]]*//'
}

scan_info() {
  dumpsys bluetooth_manager 2>/dev/null | awk '
    /^  com\.huawei\.health \(Registered\)/ { f=1; next }
    f && /^[[:space:]]*$/ { exit }
    f && /Total number of results/ { r=$0 }
    f && /Suspended Time/ { s=$0 }
    f && /results \(/ { l=$0 }
    END {
      gsub(/^[[:space:]]+/, "", r); gsub(/^[[:space:]]+/, "", l); gsub(/^[[:space:]]+/, "", s)
      print (l ? l : "-") (s ? " | " s : "") (r ? " | " r : "")
    }'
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

protect_pid() {
  p=$1
  [ -n "$p" ] || return 0
  [ -d "/proc/$p" ] || return 0
  [ "$ENABLE_PROTECT" = "1" ] || return 0
  cur=$(cat "/proc/$p/oom_score_adj" 2>/dev/null)
  if [ "$cur" != "$OOM_ADJ" ]; then
    echo "$OOM_ADJ" > "/proc/$p/oom_score_adj" 2>/dev/null
  fi
  for f in /sys/fs/cgroup/uid_*/pid_"$p"/cgroup.freeze; do
    [ -f "$f" ] || continue
    if [ "$(cat "$f" 2>/dev/null)" = "1" ]; then
      echo 0 > "$f" 2>/dev/null
    fi
  done
  return 0
}

ensure_location() {
  [ "$ENABLE_LOCATION" = "1" ] || return 1
  cur=$(settings get secure location_mode 2>/dev/null)
  case "$cur" in
    0|""|null)
      settings put secure location_mode 3 >/dev/null 2>&1
      log_msg "location: enabled (was off) to unblock BLE scan"
      return 0
      ;;
  esac
  return 1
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

bt_reset() {
  svc bluetooth disable >/dev/null 2>&1
  sleep 3
  svc bluetooth enable >/dev/null 2>&1
}

# One evaluation tick. $1 = "force" ignores cooldowns (used by CLI/tests).
eval_once() {
  force=$1
  now=$(date +%s)
  pid=$(app_pid)
  [ -n "$pid" ] && protect_pid "$pid"
  conn=$(is_connected)
  if [ "$conn" = "1" ]; then
    rm -f "$STATE/disconnected_since" "$STATE/nudges"
    if [ "$(cat "$STATE/was_connected" 2>/dev/null)" != "1" ]; then
      echo 1 > "$STATE/was_connected"
      log_msg "connected pid=${pid:-?} adj=$(cat "/proc/${pid:-0}/oom_score_adj" 2>/dev/null)"
    fi
    return 0
  fi
  echo 0 > "$STATE/was_connected"
  [ -f "$STATE/disconnected_since" ] || echo "$now" > "$STATE/disconnected_since"
  since=$(cat "$STATE/disconnected_since" 2>/dev/null)
  [ -n "$since" ] || since=$now
  down=$((now - since))

  # Strategy: location services ON is required for BLE scans on this ROM.
  ensure_location

  # Strategy: revive dead process / nudge live app (activity/services).
  # MAX_NUDGES caps attempts per disconnect episode (0 = unlimited).
  if [ "$force" = "force" ]; then echo 0 > "$STATE/nudges"; fi
  nc=$(cat "$STATE/nudges" 2>/dev/null || echo 0)
  can_try=1
  [ "$MAX_NUDGES" != "0" ] && [ "$nc" -ge "$MAX_NUDGES" ] && can_try=0
  if [ -z "$pid" ] && [ "$ENABLE_REVIVE" = "1" ] && [ "$can_try" = "1" ]; then
    last=$(cat "$STATE/last_revive" 2>/dev/null || echo 0)
    if [ "$force" = "force" ] || [ $((now - last)) -ge "$REVIVE_COOLDOWN" ]; then
      log_msg "revive: main process missing -> nudge ($NUDGE_METHOD)"
      echo "$now" > "$STATE/last_revive"
      echo $((nc + 1)) > "$STATE/nudges"
      do_nudge
      sleep 3
      log_msg "revive: pid=$(app_pid)"
    fi
  elif [ -n "$pid" ] && [ "$ENABLE_NUDGE" = "1" ] && [ "$can_try" = "1" ]; then
    last=$(cat "$STATE/last_nudge" 2>/dev/null || echo 0)
    if [ "$force" = "force" ] || { [ $((now - last)) -ge "$NUDGE_COOLDOWN" ] && [ "$down" -ge 60 ]; }; then
      log_msg "nudge: disconnected ${down}s pid=$pid ($NUDGE_METHOD)"
      echo "$now" > "$STATE/last_nudge"
      echo $((nc + 1)) > "$STATE/nudges"
      do_nudge
    fi
  fi

  # Strategy: optional Bluetooth radio reset for stuck stack.
  if [ "$ENABLE_BT_RESET" = "1" ] && [ "$down" -ge "$BT_RESET_AFTER" ]; then
    lastb=$(cat "$STATE/last_bt_reset" 2>/dev/null || echo 0)
    if [ "$force" = "force" ] || [ $((now - lastb)) -ge "$BT_RESET_COOLDOWN" ]; then
      log_msg "bt reset: disconnected ${down}s"
      echo "$now" > "$STATE/last_bt_reset"
      bt_reset
    fi
  fi
  return 0
}

daemon_pid() {
  p=$(cat "$PIDFILE" 2>/dev/null)
  if [ -n "$p" ] && [ -r "/proc/$p/cmdline" ] && tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q "daemon.sh"; then
    echo "$p"
  fi
}

start_daemon() {
  stop_daemon quiet
  ensure_state
  if [ -n "$(daemon_pid)" ]; then return 0; fi
  if command -v setsid >/dev/null 2>&1; then
    setsid sh "$MODDIR/bin/daemon.sh" >/dev/null 2>&1 < /dev/null &
  elif command -v nohup >/dev/null 2>&1; then
    nohup sh "$MODDIR/bin/daemon.sh" >/dev/null 2>&1 < /dev/null &
  else
    ( sh "$MODDIR/bin/daemon.sh" >/dev/null 2>&1 < /dev/null & )
  fi
  sleep 1
}

stop_daemon() {
  p=$(daemon_pid)
  if [ -n "$p" ]; then
    kill "$p" 2>/dev/null
    i=0
    while [ "$i" -lt 5 ] && [ -d "/proc/$p" ]; do sleep 0.2 2>/dev/null || sleep 1; i=$((i + 1)); done
  fi
  rm -f "$PIDFILE"
  [ "$1" = "quiet" ] || echo "stopped"
}
