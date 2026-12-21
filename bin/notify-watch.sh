#!/system/bin/sh
# hwblekeep event-driven watcher: blocks on notification_enqueue events and
# triggers an immediate reconnect only when a real notification arrives.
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

while :; do
  # awk filters noisy packages/flag-only updates before waking the shell loop.
  logcat -b events -s notification_enqueue 2>/dev/null | awk -v ignore="$NOTIFY_IGNORE_PKGS" '
    function hexval(h,   i, c, v, n) {
      h = tolower(h); n = 0
      for (i = 1; i <= length(h); i++) {
        c = substr(h, i, 1)
        v = index("0123456789abcdef", c) - 1
        if (v < 0) return 0
        n = n * 16 + v
      }
      return n
    }
    BEGIN {
      n = split(ignore, a, /[ ,]+/)
      for (i = 1; i <= n; i++) if (a[i] != "") ignored[a[i]] = 1
    }
    /notification_enqueue/ {
      pkg = ""
      if (match($0, /\[[0-9]+,-?[0-9]+,[^,]+/)) {
        s = substr($0, RSTART, RLENGTH)
        split(s, b, ",")
        pkg = b[3]
      }
      if (pkg == "" || (pkg in ignored)) next
      flags = 0
      if (match($0, /flags=0x[0-9a-fA-F]+/)) {
        f = substr($0, RSTART + 8, RLENGTH - 8)
        flags = hexval(f)
      }
      # skip ONGOING (0x2), FOREGROUND_SERVICE (0x40), GROUP_SUMMARY (0x200)
      if (flags % 4 >= 2) next
      if (flags % 128 >= 64) next
      if (int(flags / 512) % 2 == 1) next
      if ($0 ~ /category=service/ || $0 ~ /category=transport/) next
      print pkg
      fflush()
    }
  ' | while IFS= read -r pkg; do
    [ -n "$pkg" ] && handle_event "$pkg"
  done
  sleep 5
done
