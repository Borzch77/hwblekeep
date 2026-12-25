#!/system/bin/sh
# Event watcher (v4.0 eco): one logcat -b events stream with a C-level tag filter.
# Handles only main-process lifecycle and screen events. Foreign events are
# ignored by shell builtins (no awk, no spawn, no dumpsys).
MODDIR=$(cd "$(dirname "$0")/.." && pwd)
. "$MODDIR/bin/lib.sh"
ensure_state

echo $$ > "$NOTIFY_PIDFILE"
log_msg "event-watch started pid=$$ app=$APP tags=am_proc_died,am_kill,am_proc_start,screen_toggled,am_crash"

trap '[ "$(cat "$NOTIFY_PIDFILE" 2>/dev/null)" = "$$" ] && rm -f "$NOTIFY_PIDFILE"; log_msg "event-watch stopped pid=$$"; exit 0' TERM INT

while :; do
  logcat -b events -v brief -s am_proc_died am_kill am_proc_start screen_toggled am_crash 2>/dev/null | while IFS= read -r line; do
    case "$line" in
      *screen_toggled*)
        val=${line##*: }
        case "$val" in
          0*) printf '0\n' > "$STATE/.ev_screen"; wake_daemon_fast ;;
          1*) printf '1\n' > "$STATE/.ev_screen"; wake_daemon_fast ;;
        esac
        ;;
      *am_proc_died*|*am_kill*|*am_proc_start*|*am_crash*)
        # Exact main process only: ",APP," never matches ":PhoneService"/":DaemonService".
        # Accept delimiter variants at end-of-bracket across Android versions.
        case "$line" in
          *",$APP,"*|*",$APP]"*|*" $APP,"*) ;;
          *) continue ;;
        esac
        IFS=. read -r up _ < /proc/uptime 2>/dev/null
        case "$line" in
          *am_proc_start*) printf '%s\n' "$up" > "$STATE/.ev_started" ;;
          *am_crash*) printf '%s\n' "$up" > "$STATE/.ev_crash" ;;
          *) printf '%s\n' "$up" > "$STATE/.ev_died" ;;
        esac
        wake_daemon_fast
        ;;
    esac
  done
  # logcat normally never exits; avoid a tight loop if logd restarts.
  sleep 10
done
