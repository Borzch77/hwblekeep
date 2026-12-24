#!/system/bin/sh
# Event-driven watcher: one blocking logcat stream, shell-only filtering, no awk.
MODDIR=$(cd "$(dirname "$0")/.." && pwd)
. "$MODDIR/bin/lib.sh"
ensure_state

echo $$ > "$NOTIFY_PIDFILE"
log_msg "notify-watch started pid=$$ debounce=${NOTIFY_DEBOUNCE}s ignore='${NOTIFY_IGNORE_PKGS}'"

trap '[ "$(cat "$NOTIFY_PIDFILE" 2>/dev/null)" = "$$" ] && rm -f "$NOTIFY_PIDFILE"; log_msg "notify-watch stopped pid=$$"; exit 0' TERM INT

handle_event() {
  pkg=$1
  now=$(now_up)
  last=$(cat "$STATE/last_notify_spawn_up" 2>/dev/null || echo 0)
  if [ "$now" -ge "$last" ] && [ $((now - last)) -lt 5 ]; then
    return 0
  fi
  echo "$now" > "$STATE/last_notify_spawn_up"
  log_msg "notify: event pkg=${pkg:-?}"
  if command -v setsid >/dev/null 2>&1; then
    setsid sh "$MODDIR/bin/notify-trigger.sh" "$pkg" >/dev/null 2>&1 < /dev/null &
  else
    ( sh "$MODDIR/bin/notify-trigger.sh" "$pkg" >/dev/null 2>&1 < /dev/null & )
  fi
}

filter_event() {
  line=$1
  case "$line" in *notification_enqueue*) ;; *) return 0 ;; esac
  meta=${line#*\[}; [ "$meta" = "$line" ] && return 0
  meta=${meta%%\]*}
  old_ifs=$IFS; IFS=,; set -- $meta; IFS=$old_ifs
  pkg=${3:-}
  [ -n "$pkg" ] || return 0
  case " $APP $NOTIFY_IGNORE_PKGS " in *" $pkg "*) return 0 ;; esac
  case "$line" in *category=service*|*category=transport*) return 0 ;; esac
  flags=0
  case "$line" in
    *flags=0x*)
      hex=${line#*flags=}; hex=${hex%%[,\ ]*}
      flags=$((hex)) 2>/dev/null || flags=0
      ;;
  esac
  # ONGOING 0x2, FOREGROUND_SERVICE 0x40, GROUP_SUMMARY 0x200.
  [ $((flags & 0x242)) -eq 0 ] || return 0
  handle_event "$pkg"
}

while :; do
  logcat -b events -s notification_enqueue 2>/dev/null | while IFS= read -r line; do
    filter_event "$line"
  done
  # logcat normally never exits; avoid a tight loop if the system logd restarts.
  sleep 5
done
