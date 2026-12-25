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
MODE=eco
INTERVAL=0
OOM_ADJ=0
ENABLE_PROTECT=0
ENABLE_APPOP=0
ENABLE_PERMS=0
ENABLE_LOCATION=0
LOCATION_MODE=2
LOCATION_GRACE=5
LOCATION_WAIT=45
NUDGE_WAIT=90
NUDGE_METHOD=none
ENABLE_NOTIFY_WATCH=0
NOTIFY_DEBOUNCE=20
NOTIFY_IGNORE_PKGS="com.huawei.health com.nb4a llc.itdev.incy anddea.youtube"
RETRY_SCHEDULE="60 300 900 1800 3600"
# eco state machine (event-driven, screen-off only)
IDLE_HOLD=60
IDLE_VERIFY=15
IDLE_GAP=5
IDLE_RETRY_SCHEDULE="900 1800 3600 7200"
SCREEN_RECHECK=120
ENABLE_TRIM=0
TRIM_INTERVAL=43200
TRIM_RSS_KB=180000
ENABLE_REVIVE=1
ENABLE_NUDGE=1
ENABLE_BT_RESET=0
BT_RESET_AFTER=1200
BT_RESET_COOLDOWN=1800
APP=com.huawei.health
ACTIVITY=auto
NUDGE_SERVICE=""
NUDGE_ACTION=com.huawei.health.wear.golf.device_pull
WATCH_ADDR=auto
WATCH_NAME=""
LOG=1

. "$MODDIR/bin/stats.sh"

ensure_state() {
  mkdir -p "$STATE" "$TRIGGER_DIR"
  if [ ! -f "$STATE/config.conf" ]; then
    cp "$MODDIR/config.conf" "$STATE/config.conf"
  else
    # Add only missing keys; unchanged config is neither rewritten nor scanned by grep.
    known='|'; tmp=''
    while IFS= read -r line; do
      case "$line" in ''|'#'*) continue ;; esac
      known="$known${line%%=*}|"
    done < "$STATE/config.conf"
    while IFS= read -r line; do
      case "$line" in ''|'#'*) continue ;; esac
      k=${line%%=*}
      case "$known" in *"|$k|"*) continue ;; esac
      if [ -z "$tmp" ]; then tmp="$STATE/config.conf.tmp.$$"; cp "$STATE/config.conf" "$tmp"; fi
      printf '%s\n' "$line" >> "$tmp"
    done < "$MODDIR/config.conf"
    [ -z "$tmp" ] || mv "$tmp" "$STATE/config.conf"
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
  if [ ! -f "$STATE/.migrated_v211" ]; then
    # v2.1.1: only the legacy default connected poll changes; retry policy is untouched.
    old_interval=$(sed -n 's/^INTERVAL=\([0-9][0-9]*\).*/\1/p' "$STATE/config.conf" 2>/dev/null)
    [ "$old_interval" != 600 ] || sed -i 's|^INTERVAL=.*|INTERVAL=1800           # connected-state health check, seconds|' "$STATE/config.conf"
    echo 1 > "$STATE/.migrated_v211"
  fi
  if [ ! -f "$STATE/.migrated_v400" ]; then
    # v4.0.0 eco: migrate the untouched v3 template defaults to event-driven idle-only mode.
    m_mode=$(sed -n 's/^MODE=\([a-z]*\).*/\1/p' "$STATE/config.conf" 2>/dev/null)
    m_watch=$(sed -n 's/^ENABLE_NOTIFY_WATCH=\([0-9]*\).*/\1/p' "$STATE/config.conf" 2>/dev/null)
    if [ "$m_mode" = balanced ] && [ "$m_watch" = 1 ]; then
      sed -i \
        -e 's|^MODE=.*|MODE=eco|' \
        -e 's|^ENABLE_NOTIFY_WATCH=.*|ENABLE_NOTIFY_WATCH=0|' \
        -e 's|^ENABLE_LOCATION=.*|ENABLE_LOCATION=0|' \
        -e 's|^NUDGE_METHOD=.*|NUDGE_METHOD=none|' \
        "$STATE/config.conf" 2>/dev/null
    fi
    echo 1 > "$STATE/.migrated_v400"
  fi
  # shellcheck disable=SC1090
  . "$STATE/config.conf"
  # test hooks (optional env overrides)
  [ -n "$HW_INTERVAL" ] && INTERVAL=$HW_INTERVAL
  [ -n "$HW_IDLE_HOLD" ] && IDLE_HOLD=$HW_IDLE_HOLD
  [ -n "$HW_IDLE_VERIFY" ] && IDLE_VERIFY=$HW_IDLE_VERIFY
  [ -n "$HW_IDLE_GAP" ] && IDLE_GAP=$HW_IDLE_GAP
  [ -n "$HW_IDLE_RETRY_SCHEDULE" ] && IDLE_RETRY_SCHEDULE=$HW_IDLE_RETRY_SCHEDULE
  [ -n "$HW_SCREEN_RECHECK" ] && SCREEN_RECHECK=$HW_SCREEN_RECHECK
  [ -n "$HW_NUDGE_WAIT" ] && NUDGE_WAIT=$HW_NUDGE_WAIT
  [ -n "$HW_LOCATION_WAIT" ] && LOCATION_WAIT=$HW_LOCATION_WAIT
  [ -n "$HW_LOCATION_GRACE" ] && LOCATION_GRACE=$HW_LOCATION_GRACE
  [ -n "$HW_LOCATION_MODE" ] && LOCATION_MODE=$HW_LOCATION_MODE
  [ -n "$HW_RETRY_SCHEDULE" ] && RETRY_SCHEDULE=$HW_RETRY_SCHEDULE
  [ -n "$HW_NOTIFY_DEBOUNCE" ] && NOTIFY_DEBOUNCE=$HW_NOTIFY_DEBOUNCE
  [ "${HW_WATCH_ADDR+x}" = x ] && WATCH_ADDR=$HW_WATCH_ADDR
  [ "${HW_WATCH_NAME+x}" = x ] && WATCH_NAME=$HW_WATCH_NAME
  [ -n "$HW_APP" ] && APP=$HW_APP
  [ -n "$HW_ACTIVITY" ] && ACTIVITY=$HW_ACTIVITY
  # APP=auto picks any installed Huawei/Honor Health package; default stays explicit.
  if [ -z "${HW_APP:-}" ] && { [ "${APP:-auto}" = auto ] || [ -z "${APP:-}" ]; }; then
    APP=com.huawei.health
    for _pkg in com.huawei.health com.hihonor.health; do
      if pm path "$_pkg" 2>/dev/null | grep -q '^package:'; then APP=$_pkg; break; fi
    done
  fi
  [ -n "$HW_ENABLE_LOCATION" ] && ENABLE_LOCATION=$HW_ENABLE_LOCATION
  [ -n "$HW_ENABLE_BT_RESET" ] && ENABLE_BT_RESET=$HW_ENABLE_BT_RESET
  stats_init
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
  IFS=. read -r up _ < /proc/uptime 2>/dev/null && echo "$up" || date +%s
}

boot_id() {
  IFS= read -r id < /proc/sys/kernel/random/boot_id 2>/dev/null && echo "$id"
}

# Current Android user (multi-user / work profile safe); never hardcode --user 0.
current_user() {
  if [ -n "${HW_CURRENT_USER:-}" ]; then printf '%s\n' "$HW_CURRENT_USER"; return 0; fi
  if [ -n "${HW_USER:-}" ]; then HW_CURRENT_USER=$HW_USER; printf '%s\n' "$HW_CURRENT_USER"; return 0; fi
  u=""
  if command -v am >/dev/null 2>&1; then
    u=$(am get-current-user 2>/dev/null | tr -d '\r' | awk '/^[0-9]+$/{v=$1} END{print v}')
  fi
  if [ -z "$u" ] && command -v cmd >/dev/null 2>&1; then
    u=$(cmd activity get-current-user 2>/dev/null | tr -d '\r' | awk '/^[0-9]+$/{v=$1} END{print v}')
  fi
  case "$u" in ''|*[!0-9]*) u=0 ;; esac
  HW_CURRENT_USER=$u
  printf '%s\n' "$u"
}

# App data dir from PackageManager (falls back to current/primary user paths).
app_data_dir() {
  if [ -n "${HW_APP_DATA_DIR:-}" ]; then printf '%s\n' "$HW_APP_DATA_DIR"; return 0; fi
  u=$(current_user)
  d=$(package_dump 2>/dev/null | tr -d '\r' | sed -n 's/^[[:space:]]*dataDir=//p' | head -n1)
  if [ -n "$d" ]; then printf '%s\n' "$d"; return 0; fi
  for cand in "/data/user/$u/$APP" "/data/user/0/$APP" "/data/user_de/$u/$APP" "/data/user_de/0/$APP"; do
    [ -d "$cand" ] && { printf '%s\n' "$cand"; return 0; }
  done
  printf '%s\n' "/data/user/$u/$APP"
}

bluetooth_dump() {
  if [ "${BT_SNAPSHOT_SET:-0}" = "1" ]; then
    if [ -n "${BT_SNAPSHOT_FILE:-}" ] && [ -f "$BT_SNAPSHOT_FILE" ]; then
      cat "$BT_SNAPSHOT_FILE"
    else
      printf '%s\n' "$BT_SNAPSHOT"
    fi
  else
    dumpsys bluetooth_manager 2>/dev/null
  fi
}

package_dump() {
  if [ "${PKG_SNAPSHOT_SET:-0}" = "1" ]; then
    if [ -n "${PKG_SNAPSHOT_FILE:-}" ] && [ -f "$PKG_SNAPSHOT_FILE" ]; then
      cat "$PKG_SNAPSHOT_FILE"
    else
      printf '%s\n' "$PKG_SNAPSHOT"
    fi
  else
    dumpsys package "$APP" 2>/dev/null
  fi
}

# Echo "state|apk_path" where state is installed/missing/unknown and apk_path
# is stripped of the pm "package:" prefix. Uses one PackageManager query.
app_probe_info() {
  if [ -n "${APP_PROBE_STATE:-}" ]; then
    printf '%s|%s\n' "$APP_PROBE_STATE" "${APP_PROBE_PATH:-}"
    return
  fi
  [ -n "$APP" ] || { echo "missing|"; return; }
  out=$(pm path "$APP" 2>&1); rc=$?
  found=0; apk=""
  oldifs=$IFS
  IFS='
'
  for pline in $out; do
    case "$pline" in package:*) apk=${pline#package:}; found=1; break ;; esac
  done
  IFS=$oldifs
  if [ "$found" = 1 ]; then
    cached=""; IFS= read -r cached 2>/dev/null < "$STATE/app.package" || true
    if [ "$cached" != "$APP" ]; then
      tmp="$STATE/app.package.tmp.$$"; echo "$APP" > "$tmp" && mv "$tmp" "$STATE/app.package"
    fi
    printf 'installed|%s\n' "$apk"
    return
  fi
  if { [ "$rc" != 0 ] && [ -z "$out" ]; } || printf '%s\n' "$out" | grep -qi 'unknown package\|unable to find package\|package.*not found'; then
    rm -f "$STATE/app.package"
    echo "missing|"; return
  fi
  # PackageManager can be unavailable briefly during early boot; retry once.
  sleep 0.2 2>/dev/null || sleep 1
  out=$(pm path "$APP" 2>&1)
  found=0; apk=""
  oldifs=$IFS
  IFS='
'
  for pline in $out; do
    case "$pline" in package:*) apk=${pline#package:}; found=1; break ;; esac
  done
  IFS=$oldifs
  if [ "$found" = 1 ]; then
    tmp="$STATE/app.package.tmp.$$"; echo "$APP" > "$tmp" && mv "$tmp" "$STATE/app.package"
    printf 'installed|%s\n' "$apk"
  else
    echo "unknown|"
  fi
}

app_probe() {
  [ -n "${APP_PROBE_STATE:-}" ] && { echo "$APP_PROBE_STATE"; return; }
  out=$(app_probe_info)
  echo "${out%%\|*}"
}

app_installed_cached() { [ "$(cat "$STATE/app.package" 2>/dev/null)" = "$APP" ]; }

# Cached immutable package metadata (versionName + activity availability).
# Inputs: probe_info from app_probe_info, now epoch seconds. Sets:
#   PKG_META_VERSION, PKG_META_ACTIVITY, PKG_META_CACHED (1/0)
# The cache is keyed by APP + APK path + configured ACTIVITY and refreshed when
# the APK mtime/path changes or after PKG_META_TTL seconds.
package_meta_load() {
  probe=${1:-} now=${2:-0}
  app_state=${probe%%\|*}; apk=${probe#*\|}
  [ "$apk" = "$probe" ] && apk=""
  PKG_META_VERSION=unknown; PKG_META_ACTIVITY=launcher; PKG_META_CACHED=0
  if [ "$app_state" != installed ]; then
    [ -z "$ACTIVITY" ] || [ "$ACTIVITY" = auto ] || PKG_META_ACTIVITY=unknown
    return 0
  fi
  cache="$STATE/package.meta"
  if [ -f "$cache" ]; then
    IFS='|' read -r c_app c_apk c_ts c_ver c_act c_cfg 2>/dev/null < "$cache"
    case "$c_ts" in ''|*[!0-9]*) c_ts=0 ;; esac
    age=$((now - c_ts))
    if [ "$c_app" = "$APP" ] && [ "$c_apk" = "$apk" ] && [ "$c_cfg" = "$ACTIVITY" ] \
        && [ "$age" -ge 0 ] && [ "$age" -le "${PKG_META_TTL:-900}" ] \
        && { [ -z "$apk" ] || [ ! "$apk" -nt "$cache" ]; }; then
      PKG_META_VERSION=${c_ver:-unknown}
      case "$c_act" in launcher|available|unknown) PKG_META_ACTIVITY=$c_act ;; esac
      PKG_META_CACHED=1
      return 0
    fi
  fi
  tmp=$(mktemp "${TMPDIR:-/data/local/tmp}/hwblekeep-pkg.XXXXXX" 2>/dev/null) || return 0
  dumpsys package "$APP" > "$tmp" 2>/dev/null
  drc=$?
  if [ "$drc" = 0 ] && [ -s "$tmp" ]; then
    meta=$(awk -v act="$ACTIVITY" '
      /^[[:space:]]*versionName=/ && v=="" {
        s=$0; sub(/^[[:space:]]*versionName=[[:space:]]*/, "", s); sub(/[[:space:]]+$/, "", s); v=s
      }
      act != "auto" && act != "" && index($0, act) > 0 { found=1 }
      END { printf "%s|%s\n", v, (act == "auto" || act == "") ? 1 : (found ? 1 : 0) }
    ' "$tmp")
    ver=${meta%%\|*}; found=${meta#*\|}
    [ -n "$ver" ] || ver=unknown
    if [ -z "$ACTIVITY" ] || [ "$ACTIVITY" = auto ]; then act_state=launcher
    elif [ "$found" = 1 ]; then act_state=available
    else act_state=unknown; fi
    PKG_META_VERSION=$ver; PKG_META_ACTIVITY=$act_state
    # Cache only a successful PackageManager read.
    ctmp="$cache.tmp.$$"
    printf '%s|%s|%s|%s|%s|%s\n' "$APP" "$apk" "$now" "$ver" "$act_state" "$ACTIVITY" > "$ctmp" 2>/dev/null \
      && mv "$ctmp" "$cache" 2>/dev/null
  fi
  rm -f "$tmp"
  return 0
}
app_available() { [ "$(app_probe)" = installed ]; }

clear_stale_app_degraded() {
  current=""
  IFS= read -r current 2>/dev/null < "$STATE/degraded" || current=""
  case "$current" in
    "app unavailable: $APP"|"app not installed: $APP"|"package manager unavailable: $APP")
      [ "$(app_probe)" = installed ] && rm -f "$STATE/degraded" ;;
  esac
}

app_pid() {
  pids=$(pidof "$APP" 2>/dev/null)
  set -- $pids
  if [ "$#" -gt 0 ]; then echo "$1"; return 0; fi
  # Fallback for ROMs where pidof is restricted: exact first cmdline arg.
  [ -n "$APP" ] || return 0
  for f in /proc/[0-9]*/cmdline; do
    [ -r "$f" ] || continue
    IFS= read -r c 2>/dev/null < "$f" || continue
    if [ "$c" = "$APP" ]; then
      p=${f#/proc/}; p=${p%/cmdline}
      echo "$p"; return 0
    fi
  done
  return 0
}

get_location_mode() {
  settings get secure location_mode 2>/dev/null
}

watch_filter_valid() {
  case "$WATCH_ADDR" in ''|auto) return 0 ;; esac
  old_ifs=$IFS; IFS=' ,'
  set -- $WATCH_ADDR
  IFS=$old_ifs
  [ "$#" -gt 0 ] || return 1
  found=0
  for token in "$@"; do
    n=$(printf '%s\n' "$token" | tr -d ':-')
    if [ "${#n}" -ge 2 ] && [ "${#n}" -le 12 ] && printf '%s\n' "$n" | grep -q '^[0-9A-Fa-f][0-9A-Fa-f]*$'; then
      found=1
    fi
  done
  [ "$found" = 1 ]
}

# 1/0 = supported connected/disconnected; unknown = unsafe to run recovery.
# Auto mode requires an actual MAC in the app's active GATT block, never an empty match.
# Tolerates dumpsys layout/case/separator changes across Android/ROM versions.
connection_state() {
  watch_filter_valid || { echo unknown; return; }
  [ -n "$APP" ] || { echo unknown; return; }
  bluetooth_dump | awk -v pkg="$APP" -v targets="$WATCH_ADDR" -v wantname="$WATCH_NAME" '
    function norm(s) { s = tolower(s); gsub(/[:-]/, "", s); return s }
    function is_app(tok) { return (tok == pkg || index(tok, pkg ":") == 1 || index(tok, pkg "(") == 1) }
    function wanted(mac,   i) {
      for (i = 1; i <= n; i++) if (valid[list[i]] && (list[i] == mac || substr(mac, length(mac) - length(list[i]) + 1) == list[i])) return 1
      return 0
    }
    BEGIN {
      targets = tolower(targets); wantname = tolower(wantname)
      auto = (targets == "" || targets == "auto")
      n = split(targets, list, /[ ,]+/)
      for (i = 1; i <= n; i++) {
        t = list[i]
        if (t == "") continue
        t = norm(t); list[i] = t
        if (length(t) >= 2 && length(t) <= 12 && t ~ /^[0-9a-f]+$/ && !(t in valid)) { valid[t] = 1; valid_count++ }
      }
    }
    # AdapterProperties.ConnectionState can be STATE_DISCONNECTED while an
    # active BLE GATT client connection exists; trust the GATT block of the app.
    tolower($0) ~ /^[[:space:]]*gatt client map/ { map = 1; map_seen = 1; next }
    tolower($0) ~ /^[[:space:]]*gatt (server|scanner|handle) map/ { map = 0; inapp = 0 }
    map && is_app($1) { inapp = 1; next }
    map && inapp && /^[[:space:]]*$/ { inapp = 0; next }
    map && inapp && tolower($0) ~ /connections?[[:space:]]*[:=]/ {
      s = $0; sub(/^[^:=]*[:=]/, "", s); c = s + 0; next
    }
    map && inapp {
      l = tolower($0)
      if (wantname != "" && index(l, wantname) == 0) next
      if (match(l, /[0-9a-f][0-9a-f]([:-][0-9a-f][0-9a-f]){5}/)) {
        mac = norm(substr(l, RSTART, RLENGTH))
        if (auto || wanted(mac)) found = 1
      }
    }
    END {
      if (!map_seen || (!auto && valid_count == 0)) print "unknown"
      else if (c > 0 && found) print 1
      else print 0
    }
  '
}

# Compatibility wrapper: an unsupported detector is never reported as connected.
is_connected() {
  [ "$(connection_state)" = "1" ] && echo 1 || echo 0
}

# True only when the display is definitely not awake; unknown counts as awake
# so the module never launches anything while the user may be active.
screen_is_off() {
  out=$(dumpsys power 2>/dev/null | grep -m1 -E 'mWakefulness=|mScreenOn=' | tr -d '\r')
  case "$out" in
    *mWakefulness=*)
      case "$out" in
        *Awake*) return 1 ;;
        *Asleep*|*Dozing*|*Dreaming*|*Sleepless*|*Quiescent*|*Off*) return 0 ;;
        *) return 1 ;;
      esac ;;
    *mScreenOn=true*) return 1 ;;
    *mScreenOn=false*) return 0 ;;
    *) return 1 ;;
  esac
}

# Eco idle backoff: 15m -> 30m -> 1h -> 2h (cap, last value repeats).
eco_retry_delay() {
  n=${1:-1}
  i=0; last=900
  for v in $IDLE_RETRY_SCHEDULE; do
    i=$((i + 1)); last=$v
    [ "$n" -le "$i" ] && { echo "$v"; return 0; }
  done
  echo "$last"
}

# Return to launcher after an idle launch so unlock never shows Health.
eco_home() {
  u=$(current_user)
  am start --user "$u" -a android.intent.action.MAIN -c android.intent.category.HOME --activity-single-top >/dev/null 2>&1
}

# Optional memory trim: only screen off, charging, high RSS; never kills.
eco_trim_once() {
  [ "$ENABLE_TRIM" = "1" ] || return 0
  pid=$(app_pid); [ -n "$pid" ] || return 0
  screen_is_off || return 0
  charged=0
  for f in /sys/class/power_supply/*/online; do
    [ -f "$f" ] || continue
    IFS= read -r v 2>/dev/null < "$f"
    [ "$v" = "1" ] && { charged=1; break; }
  done
  [ "$charged" = 1 ] || return 0
  rss=$(awk '/VmRSS:/{print $2}' "/proc/$pid/status" 2>/dev/null)
  [ -n "$rss" ] && [ "$rss" -ge "${TRIM_RSS_KB:-180000}" ] || return 0
  am send-trim-memory "$pid" COMPLETE >/dev/null 2>&1
  log_msg "trim: COMPLETE sent pid=$pid rss=${rss}kB"
  return 0
}

last_event() {
  case "$WATCH_ADDR" in ''|auto) echo auto; return ;; esac
  bluetooth_dump | awk -v targets="$WATCH_ADDR" '
    function norm(s) { s = tolower(s); gsub(/[:-]/, "", s); return s }
    BEGIN {
      n = split(targets, raw, /[ ,]+/)
      for (i = 1; i <= n; i++) { t = norm(raw[i]); if (length(t) >= 2) list[++m] = t }
    }
    tolower($0) ~ /connection events:/ { f = 1; next }
    f && /^[[:space:]]*$/ { exit }
    f {
      l = norm($0)
      for (i = 1; i <= m; i++) if (index(l, list[i])) { print; exit }
    }
  ' | sed 's/^[[:space:]]*//'
}

# prints: <scans_started> <none|active|suspended>
scan_snapshot() {
  app_available || { echo "0 unsupported"; return; }
  bluetooth_dump | awk -v pkg="$APP" '
    tolower($0) ~ /^[[:space:]]*gatt scanner map/ { sec=1; sec_seen=1; next }
    tolower($0) ~ /^[[:space:]]*gatt (client|server) map/ { sec=0; inapp=0; inblk=0 }
    sec && ($1 == pkg || index($1, pkg ":") == 1) { inapp=1; app_seen=1; next }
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
        if ($i == "Active") { act=$(i+2)+0 }
      }
      next
    }
    END {
      if (!sec_seen || !app_seen) { print 0, "unsupported"; exit }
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
  app_available || { echo unsupported; return; }
  bluetooth_dump | awk -v pkg="$APP" '
    ($1 == pkg || index($1, pkg ":") == 1) { f=1; next }
    f && /^[[:space:]]*$/ { exit }
    f && /Total number of results/ { r=$0 }
    f && /Suspended Time/ { s=$0 }
    f && /results \(/ { l=$0 }
    END {
      gsub(/^[[:space:]]+/, "", r); gsub(/^[[:space:]]+/, "", l); gsub(/^[[:space:]]+/, "", s)
      print (l ? l : "-") (s ? " | " s : "") (r ? " | " r : "")
    }'
}

# Fast single-pass parser over a saved bluetooth_manager dump.
# Output (one tab-separated line):
#   conn <TAB> scans_started <TAB> scan_state <TAB> scan_info <TAB> bt_state <TAB> last_event
# Installed flag (2nd arg, default 1) forces scanner fields to unsupported when
# the package is not installed. Keeps tolerant GATT/scanner parsing semantics of
# connection_state/scan_snapshot/scan_info in one awk invocation.
bt_summary_file() {
  bt_file=$1
  bt_installed=${2:-1}
  if [ ! -f "$bt_file" ]; then
    printf 'unknown\t0\tunsupported\tunsupported\tunknown\tauto\n'
    return 0
  fi
  awk -v pkg="$APP" -v targets="${WATCH_ADDR:-auto}" -v wantname="${WATCH_NAME:-}" -v installed="$bt_installed" '
    function norm(s) { s = tolower(s); gsub(/[:-]/, "", s); return s }
    function is_app(tok) { return (tok == pkg || index(tok, pkg ":") == 1 || index(tok, pkg "(") == 1) }
    function wanted(mac,   i) {
      for (i = 1; i <= n; i++) if (valid[list[i]] && (list[i] == mac || substr(mac, length(mac) - length(list[i]) + 1) == list[i])) return 1
      return 0
    }
    function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); gsub(/\t/, " ", s); return s }
    BEGIN {
      targets = tolower(targets); wantname = tolower(wantname)
      auto = (targets == "" || targets == "auto")
      n = 0
      if (!auto) {
        n = split(targets, list, /[ ,]+/)
        for (i = 1; i <= n; i++) {
          t = list[i]; if (t == "") continue
          t = norm(t); list[i] = t
          if (length(t) >= 2 && length(t) <= 12 && t ~ /^[0-9a-f]+$/ && !(t in valid)) { valid[t] = 1; valid_count++ }
        }
      }
      conn = "unknown"; map = 0; map_seen = 0; inapp = 0; c = 0; found = 0
      sec = 0; sec_seen = 0; app_seen = 0; inapp_s = 0; inblk = 0; have = 0; started = 0
      info_in = 0; info_done = 0; info_l = ""; info_r = ""; info_s = ""
      bt = ""; last = auto ? "auto" : ""; events = 0
    }
    {
      line = $0; low = tolower(line)
      if (bt == "" && index(line, "ConnectionState:") > 0) {
        s = line; sub(/^.*ConnectionState:[[:space:]]*/, "", s); sub(/[[:space:]].*$/, "", s)
        if (s != "") bt = s
      }
      if (!auto) {
        if (low ~ /connection events:/) { events = 1; next }
        if (events) {
          if (line ~ /^[[:space:]]*$/) { events = 0; next }
          if (last == "") {
            l = norm(line)
            for (i = 1; i <= n; i++) if (index(l, list[i])) { last = trim(line); events = 0; break }
          }
          if (events) next
        }
      }
      if (low ~ /^[[:space:]]*gatt client map/) { map = 1; map_seen = 1 }
      else if (low ~ /^[[:space:]]*gatt (server|scanner|handle) map/) { map = 0; inapp = 0 }
      else if (map) {
        if (is_app($1)) { inapp = 1 }
        else if (inapp && line ~ /^[[:space:]]*$/) { inapp = 0 }
        else if (inapp && low ~ /connections?[[:space:]]*[:=]/) {
          s = line; sub(/^[^:=]*[:=]/, "", s); c = s + 0
        } else if (inapp) {
          l = low
          if (!(wantname != "" && index(l, wantname) == 0)) {
            if (match(l, /[0-9a-f][0-9a-f]([:-][0-9a-f][0-9a-f]){5}/)) {
              mac = norm(substr(l, RSTART, RLENGTH))
              if (auto || wanted(mac)) found = 1
            }
          }
        }
      }
      if (low ~ /^[[:space:]]*gatt scanner map/) { sec = 1; sec_seen = 1 }
      else if (low ~ /^[[:space:]]*gatt (client|server) map/) { sec = 0; inapp_s = 0; inblk = 0 }
      if (sec) {
        if (is_app($1)) { inapp_s = 1; app_seen = 1 }
        else if (inapp_s && line ~ /^[[:space:]]*$/) { inapp_s = 0; inblk = 0 }
        else if (inapp_s && low ~ /le scans \(started\/stopped\)/) {
          s = line; sub(/^[^:]*:/, "", s); split(s, a, "/"); gsub(/[[:space:]]/, "", a[1]); started = a[1] + 0
        } else if (inapp_s && line ~ /^[[:space:]]+[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9] - [0-9]+ms /) {
          if (have) { ldur = dur; lres = res; lsup = sup; lact = act }
          have = 1; dur = 0; res = 0; sup = 0; act = 0; inblk = 1
          for (i = 1; i <= NF; i++) {
            if ($i ~ /^[0-9]+ms$/) dur = $i + 0
            if ($i == "Filter") res = $(i + 1) + 0
          }
        } else if (inapp_s && inblk && index(line, "Suspended Time:") > 0) {
          for (i = 1; i <= NF; i++) {
            if ($i == "Suspended") sup = $(i + 2) + 0
            if ($i == "Active") act = $(i + 2) + 0
          }
        }
      }
      if (line ~ /^[[:space:]]*$/) {
        if (info_in) { info_in = 0; info_done = 1 }
      } else if (!info_in && !info_done && is_app($1)) {
        info_in = 1
      } else if (info_in) {
        if (index(line, "Total number of results") > 0) info_r = line
        else if (index(line, "Suspended Time") > 0) info_s = line
        else if (line ~ /results \(/) info_l = line
      }
    }
    END {
      if (!map_seen || (!auto && valid_count == 0)) conn = "unknown"
      else if (c > 0 && found) conn = "1"
      else conn = "0"
      if (!installed) { scans = 0; scan_state = "unsupported"; scan_info = "unsupported" }
      else if (!sec_seen || !app_seen) { scans = 0; scan_state = "unsupported"; scan_info = "unsupported" }
      else {
        if (have) { ldur = dur; lres = res; lsup = sup; lact = act }
        scan_state = "none"
        if (have) {
          if (lres > 0) scan_state = "active"
          else if (lsup > 0 && ldur > 0 && lsup * 10 >= ldur * 9 && lact * 10 < ldur) scan_state = "suspended"
          else scan_state = "active"
        } else if (started > 0) scan_state = "none"
        scans = started + 0
        info_r = trim(info_r); info_l = trim(info_l); info_s = trim(info_s)
        scan_info = (info_l ? info_l : "-") (info_s ? " | " info_s : "") (info_r ? " | " info_r : "")
      }
      if (bt == "") bt = "unknown"
      gsub(/\t/, " ", scan_info); gsub(/\t/, " ", bt); gsub(/\t/, " ", last)
      printf "%s\t%d\t%s\t%s\t%s\t%s\n", conn, scans, scan_state, scan_info, bt, last
    }
  ' "$bt_file"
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
  if [ -f "$STATE/degraded" ]; then
    w=${INTERVAL:-600}
  elif [ "$(cat "$STATE/was_connected" 2>/dev/null)" = "1" ]; then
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

start_service_nudge() {
  if [ -n "$NUDGE_SERVICE" ]; then
    if [ -n "$NUDGE_ACTION" ]; then
      am start-service -n "$NUDGE_SERVICE" -a "$NUDGE_ACTION" >/dev/null 2>&1
    else
      am start-service -n "$NUDGE_SERVICE" >/dev/null 2>&1
    fi
  elif [ -n "$NUDGE_ACTION" ]; then
    # Let Android resolve the service in the configured package across app versions.
    am start-service -p "$APP" -a "$NUDGE_ACTION" >/dev/null 2>&1
  else
    return 1
  fi
}

resolve_launcher_component() {
  if [ -n "$ACTIVITY" ] && [ "$ACTIVITY" != "auto" ]; then
    printf '%s\n' "$ACTIVITY"
    return 0
  fi
  u=$(current_user)
  # Resolve at every attempt so app updates/launcher aliases need no config change.
  for out in \
    "$(cmd package resolve-activity --brief --user "$u" -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$APP" 2>/dev/null)" \
    "$(pm resolve-activity --brief --user "$u" -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$APP" 2>/dev/null)" \
    "$(cmd package query-activities --brief --user "$u" -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$APP" 2>/dev/null)"; do
    comp=$(printf '%s\n' "$out" | tr -d '\r' | awk -v p="$APP/" '
      { s=$0; sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s);
        if (index(s,p)==1 && s !~ /[ \t]/) c=s }
      END { print c }')
    if [ -n "$comp" ]; then printf '%s\n' "$comp"; return 0; fi
  done
  return 1
}

# 'am' can exit 0 while printing an error; treat its output as failure.
am_launch() {
  u=$(current_user)
  if [ -n "$1" ]; then
    out=$(am start --user "$u" -n "$1" --activity-single-top 2>&1); rc=$?
  else
    out=$(am start --user "$u" -p "$APP" -a android.intent.action.MAIN \
      -c android.intent.category.LAUNCHER --activity-single-top 2>&1); rc=$?
  fi
  [ "$rc" = 0 ] || return 1
  printf '%s\n' "$out" | grep -Eqi 'error|exception|not started|does not exist|permission denial|unable to resolve' && return 1
  return 0
}

# `monkey` enables system auto-rotate (accelerometer_rotation -> 1) as a side
# effect; snapshot both rotation settings and restore them after launching.
monkey_rotation_restore() {
  changed=0
  if [ -n "$MN_AR_PREV" ] && [ "$MN_AR_PREV" != null ]; then
    cur=$(settings get system accelerometer_rotation 2>/dev/null)
    if [ "$cur" != "$MN_AR_PREV" ]; then
      settings put system accelerometer_rotation "$MN_AR_PREV" >/dev/null 2>&1 && changed=1
    fi
  fi
  if [ -n "$MN_UR_PREV" ] && [ "$MN_UR_PREV" != null ]; then
    cur=$(settings get system user_rotation 2>/dev/null)
    if [ "$cur" != "$MN_UR_PREV" ]; then
      settings put system user_rotation "$MN_UR_PREV" >/dev/null 2>&1 && changed=1
    fi
  fi
  [ "$changed" = 1 ] && log_msg "monkey: auto-rotate settings restored (accelerometer_rotation=$MN_AR_PREV user_rotation=$MN_UR_PREV)"
  return 0
}

monkey_launch() {
  MN_AR_PREV=$(settings get system accelerometer_rotation 2>/dev/null)
  MN_UR_PREV=$(settings get system user_rotation 2>/dev/null)
  out=$(monkey -p "$APP" -c android.intent.category.LAUNCHER 1 2>&1); rc=$?
  monkey_rotation_restore
  [ "$rc" = 0 ] || return 1
  printf '%s\n' "$out" | grep -Eqi 'no activities found|error|exception' && return 1
  return 0
}

start_activity_nudge() {
  if [ -n "$ACTIVITY" ] && [ "$ACTIVITY" != "auto" ]; then
    am_launch "$ACTIVITY" && return 0
  else
    comp=$(resolve_launcher_component)
    if [ -n "$comp" ] && am_launch "$comp"; then return 0; fi
  fi
  # Launcher intent avoids assuming a particular activity in any Health version.
  am_launch ""
}

# Wait for a real PID and verify it survives startup; never trust 'am' exit code.
launch_pid_status() {
  w=${1:-6}; stable=${HW_LAUNCH_STABLE:-2}
  p=""; i=0
  while [ "$i" -lt "$w" ]; do
    p=$(app_pid)
    [ -n "$p" ] && break
    sleep 1
    i=$((i + 1))
  done
  [ -n "$p" ] || { echo "none"; return 1; }
  [ "$stable" -gt 0 ] && sleep "$stable"
  p2=$(app_pid)
  if [ -n "$p2" ]; then echo "alive:$p2"; return 0; fi
  echo "crash:$p"; return 2
}

# Move a broken LSPatch cache aside once (never delete app data).
recover_lspatch_cache() {
  now=$(now_up)
  if [ -n "${HW_LSPATCH_CACHE:-}" ]; then
    caches=$HW_LSPATCH_CACHE
  else
    data=$(app_data_dir)
    u=$(current_user)
    caches="$data/cache/lspatch
/data/user/$u/$APP/cache/lspatch
/data/user/0/$APP/cache/lspatch
/data/user_de/$u/$APP/cache/lspatch
/data/user_de/0/$APP/cache/lspatch"
  fi
  cache=""
  old_ifs=$IFS; IFS='
'
  for c in $caches; do
    [ -n "$c" ] && [ -d "$c" ] && { cache=$c; break; }
  done
  IFS=$old_ifs
  [ -n "$cache" ] || return 1
  last=$(cat "$STATE/lspatch_recovery_up" 2>/dev/null || echo 0)
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  if [ "$last" -gt 0 ] && [ "$now" -ge "$last" ] && [ $((now - last)) -lt 21600 ]; then
    log_msg "revive: lspatch cache recovery skipped (cooldown)"
    return 1
  fi
  backup_dir=${HW_LSPATCH_BACKUP_DIR:-/data/local/tmp}
  mkdir -p "$backup_dir" 2>/dev/null
  dest="$backup_dir/hwblekeep-lspatch-backup-$(date +%s)"
  [ -e "$dest" ] && dest="$dest.$$"
  if mv "$cache" "$dest" 2>/dev/null; then
    echo "$now" > "$STATE/lspatch_recovery_up"
    echo "$dest" > "$STATE/lspatch_backup"
    log_msg "revive: lspatch cache moved to backup=$dest"
    return 0
  fi
  log_msg "revive: lspatch cache move failed"
  return 1
}

# Bounded revive for a dead main process: explicit launcher component, then
# implicit intent/monkey fallback, with PID verification and limited retries.
do_revive() {
  max=${HW_LAUNCH_RETRIES:-3}
  wait_s=${HW_LAUNCH_WAIT:-6}
  gap=${HW_LAUNCH_GAP:-5}
  stats_event nudge "revive"
  comp=$(resolve_launcher_component)
  recovered=0
  n=0
  last="no-pid"
  while [ "$n" -lt "$max" ]; do
    n=$((n + 1))
    via=""; launched=0
    if [ -n "$comp" ] && am_launch "$comp"; then via="component:$comp"; launched=1; fi
    if [ "$launched" = 0 ] && am_launch ""; then via="implicit"; launched=1; fi
    if [ "$launched" = 0 ] && monkey_launch; then via="monkey"; launched=1; fi
    if [ "$launched" = 0 ]; then
      last="launch-command-failed"
    else
      res=$(launch_pid_status "$wait_s")
      case "$res" in
        alive:*)
          log_msg "revive: started pid=${res#alive:} via=$via attempt=$n"
          return 0 ;;
        crash:*) last="crashed-after-start" ;;
        *) last="no-pid" ;;
      esac
    fi
    if [ "$launched" = 1 ] && [ "$recovered" = 0 ]; then
      recovered=1
      if recover_lspatch_cache; then
        [ "$n" -lt "$max" ] && sleep "$gap"
        continue
      fi
    fi
    [ "$n" -lt "$max" ] && sleep "$gap"
  done
  log_msg "revive: failed pid=dead attempts=$max reason=$last${comp:+ component=$comp}"
  return 1
}

do_nudge() {
  app_state=$(app_probe)
  [ "$app_state" = installed ] || { log_msg "nudge: skipped (app $app_state: $APP)"; return 1; }
  case "$NUDGE_METHOD" in
    none)
      # Eco: a live process is never touched in the background; only a manual command may nudge.
      [ "${HW_MANUAL:-0}" = "1" ] || { log_msg "nudge: skipped (eco, manual command required)"; return 1; }
      stats_event nudge "activity-manual"
      start_activity_nudge
      return $?
      ;;
  esac
  stats_event nudge "$NUDGE_METHOD"
  case "$NUDGE_METHOD" in
    service)
      start_service_nudge
      ;;
    both)
      start_service_nudge
      start_activity_nudge
      ;;
    *)
      start_activity_nudge
      ;;
  esac
}

# v4.0.0: no wake locks for attempts (economy); keep API for cleanup/traps.
acquire_attempt_wake() {
  rm -f "$STATE/attempt_wake_pid" "$STATE/attempt_wake_pid.tmp"
  return 0
}

release_attempt_wake() {
  rm -f "$STATE/attempt_wake_pid" "$STATE/attempt_wake_pid.tmp"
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
  app_state=$(app_probe)
  [ "$app_state" = installed ] || { log_msg "attempt: skipped (app $app_state: $APP)"; return 1; }
  pid=$(app_pid)
  if [ -z "$pid" ] && [ "$ENABLE_REVIVE" != "1" ]; then
    log_msg "attempt: skipped (main process dead, ENABLE_REVIVE=0)"
    return 1
  fi
  if [ -n "$pid" ] && [ "$ENABLE_NUDGE" != "1" ]; then
    log_msg "attempt: skipped (alive, ENABLE_NUDGE=0)"
    return 1
  fi
  stats_event attempt "down=${down}s"
  echo $$ > "$STATE/attempt_pid"
  boot_id > "$STATE/attempt_boot"
  acquire_attempt_wake
  loc=$(get_location_mode)
  snap=$(scan_snapshot)
  s_before=$(echo "$snap" | awk '{print $1+0}')
  log_msg "attempt: down=${down}s pid=${pid:-dead} loc=$loc scans=$s_before${HW_TRIGGER:+ trigger=$HW_TRIGGER}"

  if [ -z "$pid" ]; then
    do_revive
  else
    do_nudge
  fi
  if wait_connected "$NUDGE_WAIT"; then
    log_msg "attempt: reconnected without touching location (wait=${NUDGE_WAIT}s)"
    stats_event success "reconnected without location"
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
              stats_event success "reconnected with temporary location"
              return 0
            fi
            stats_event failure "link lost after location grace"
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

  stats_event failure "reconnect attempt failed"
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

set_degraded() {
  reason=$1
  if [ "$(cat "$STATE/degraded" 2>/dev/null)" != "$reason" ]; then
    log_msg "degraded: $reason"
    stats_event degraded "$reason"
  fi
  echo "$reason" > "$STATE/degraded"
  rm -f "$STATE/disc_since_up" "$STATE/next_attempt_up" "$STATE/attempt_no"
  echo 0 > "$STATE/was_connected"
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

  # A live package process proves installation; avoid a PackageManager round-trip
  # on every healthy connected tick. Dead-process paths retain full PM probing.
  pid=$(app_pid)
  if [ -n "$pid" ]; then app_state=installed; else app_state=$(app_probe); fi
  if [ "$app_state" != installed ]; then
    if [ "$app_state" = missing ]; then
      set_degraded "app not installed: $APP"
    else
      set_degraded "package manager unavailable: $APP"
    fi
    return 0
  fi
  conn=$(connection_state)
  if [ "$conn" = "unknown" ]; then
    set_degraded "unsupported Bluetooth/GATT state or invalid watch filter"
    return 0
  fi
  rm -f "$STATE/degraded"
  [ -n "$pid" ] && protect_pid "$pid"
  if [ "$conn" = "1" ]; then
    stats_observe 1
    rm -f "$STATE/disc_since_up" "$STATE/next_attempt_up" "$STATE/attempt_no"
    [ "$(cat "$STATE/loc_owned" 2>/dev/null)" = "1" ] && restore_location
    if [ "$(cat "$STATE/was_connected" 2>/dev/null)" != "1" ]; then
      echo 1 > "$STATE/was_connected"
      log_msg "connected pid=${pid:-?} adj=$(cat "/proc/${pid:-0}/oom_score_adj" 2>/dev/null) loc=$(get_location_mode)"
    fi
    return 0
  fi
  [ "$(cat "$STATE/was_connected" 2>/dev/null)" = "0" ] || echo 0 > "$STATE/was_connected"
  stats_observe 0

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
      stats_event bt_reset "disconnected ${down}s"
      echo "$now" > "$STATE/last_bt_reset_up"
      bt_reset
    fi
  fi
  return 0
}

proc_cmdline_has() {
  p=$1; pattern=$2
  [ -n "$p" ] && [ -r "/proc/$p/cmdline" ] || return 1
  cmdline=""
  IFS= read -r cmdline 2>/dev/null < "/proc/$p/cmdline"
  [ -n "$cmdline" ] || return 1
  case "$cmdline" in *"$pattern"*) return 0 ;; esac
  return 1
}

wake_daemon() {
  sp=$(cat "$STATE/sleep.pid" 2>/dev/null)
  [ -n "$sp" ] || return 0
  if proc_cmdline_has "$sp" "sleep"; then
    kill "$sp" 2>/dev/null || true
  fi
  return 0
}

# Zero-spawn wake for the watcher: read PID/comm with builtins, kill is a builtin.
wake_daemon_fast() {
  IFS= read -r sp 2>/dev/null < "$STATE/sleep.pid" || return 0
  [ -n "$sp" ] || return 0
  IFS= read -r comm 2>/dev/null < "/proc/$sp/comm" || return 0
  [ "$comm" = "sleep" ] && kill "$sp" 2>/dev/null
  return 0
}

daemon_pid() {
  IFS= read -r p 2>/dev/null < "$PIDFILE" || return 0
  if proc_cmdline_has "$p" "daemon.sh"; then
    echo "$p"
  fi
}

watch_pid() {
  IFS= read -r p 2>/dev/null < "$NOTIFY_PIDFILE" || return 0
  if proc_cmdline_has "$p" "event-watch.sh"; then
    echo "$p"
  fi
}
notify_pid() { watch_pid; }

start_notify_watch() {
  # One event watcher (logcat events C-filter) runs regardless of the legacy
  # ENABLE_NOTIFY_WATCH flag (which only controlled notification_enqueue).
  [ -f "$MODDIR/bin/event-watch.sh" ] || return 0
  if [ -n "$(watch_pid)" ]; then return 0; fi
  if command -v setsid >/dev/null 2>&1; then
    setsid sh "$MODDIR/bin/event-watch.sh" >/dev/null 2>&1 < /dev/null &
  else
    ( sh "$MODDIR/bin/event-watch.sh" >/dev/null 2>&1 < /dev/null & )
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
  ensure_state
  cleanup_legacy_exemptions
  if [ -z "$(daemon_pid)" ]; then
    # Clean stale state only; an already running daemon is left untouched.
    stop_daemon quiet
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
  if proc_cmdline_has "$p" "notify-trigger.sh"; then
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
    if proc_cmdline_has "$sp" "sleep"; then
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
