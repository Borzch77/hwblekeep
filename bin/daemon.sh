#!/system/bin/sh
# hwblekeep daemon (v4.0 eco state machine).
# Event-driven and idle-only: alive = no work; a dead main process is revived
# by one launch only while the screen is off; backoff 15m -> 30m -> 1h -> 2h.
MODDIR=$(cd "$(dirname "$0")/.." && pwd)
. "$MODDIR/bin/lib.sh"
ensure_state

echo $$ > "$PIDFILE"
log_msg "daemon started pid=$$ mode=$MODE idle_hold=${IDLE_HOLD}s verify=${IDLE_VERIFY}s retry='$IDLE_RETRY_SCHEDULE' notify_watch=$ENABLE_NOTIFY_WATCH"

shutdown_daemon() {
  trap - TERM INT
  sp=$(cat "$STATE/sleep.pid" 2>/dev/null)
  if proc_cmdline_has "$sp" "sleep"; then
    kill -TERM "$sp" 2>/dev/null || true
  fi
  release_attempt_wake
  restore_location
  [ "$(cat "$LOCKDIR/pid" 2>/dev/null)" = "$$" ] && release_lock
  [ "$(cat "$PIDFILE" 2>/dev/null)" = "$$" ] && rm -f "$PIDFILE"
  [ "$(cat "$STATE/sleep.pid" 2>/dev/null)" = "$sp" ] && rm -f "$STATE/sleep.pid"
  rm -f "$STATE/attempt_pid" "$STATE/attempt_boot"
  log_msg "daemon stopped pid=$$"
  exit 0
}
trap shutdown_daemon TERM INT

st_get() { cat "$STATE/fsm_state" 2>/dev/null; }
st_set() { echo "$1" > "$STATE/fsm_state"; }

consume_events() {
  EV_DIED=0; EV_STARTED=0; EV_CRASH=0; EV_SCREEN=""
  if [ -f "$STATE/.ev_screen" ]; then
    IFS= read -r EV_SCREEN < "$STATE/.ev_screen"
    rm -f "$STATE/.ev_screen"
    case "$EV_SCREEN" in
      0|1) echo "$EV_SCREEN" > "$STATE/screen_on"; echo 1 > "$STATE/screen_events_seen"; log_msg "event: screen_toggled=$EV_SCREEN" ;;
    esac
  fi
  if [ -f "$STATE/.ev_crash" ]; then EV_CRASH=1; rm -f "$STATE/.ev_crash"; fi
  if [ -f "$STATE/.ev_started" ]; then EV_STARTED=1; rm -f "$STATE/.ev_started"; fi
  if [ -f "$STATE/.ev_died" ]; then EV_DIED=1; rm -f "$STATE/.ev_died"; fi
  return 0
}

confirm_alive() {
  revived=${1:-0}
  revive_secs=${2:-0}
  pid=$(app_pid)
  [ -n "$pid" ] || return 1
  now=$(now_up)
  arm=$(cat "$STATE/arm_since_up" 2>/dev/null)
  down=$((now - ${arm:-$now}))
  [ "$down" -ge 0 ] || down=0
  rm -f "$STATE/disc_since_up" "$STATE/next_attempt_up" "$STATE/attempt_no" \
        "$STATE/backoff_no" "$STATE/arm_since_up" "$STATE/dead_since_up" \
        "$STATE/attempt_pid" "$STATE/attempt_boot" "$STATE/verify_until" \
        "$STATE/trim_next_up"
  echo 1 > "$STATE/was_connected"
  st_set alive
  if [ "$revived" = 1 ]; then
    stats_event nudge "revive"
    stats_event success "eco idle revive ${down}s verify=${revive_secs}s"
    log_msg "revived pid=$pid idle_down=${down}s verify=${revive_secs}s (success, backoff reset)"
  else
    log_msg "alive pid=$pid (process running, backoff reset)"
  fi
  return 0
}

# Arm one idle timer: max(IDLE_HOLD capped 60s, pending backoff deadline).
arm_dead() {
  now=$1
  hold=$IDLE_HOLD
  case "$hold" in ''|*[!0-9]*) hold=60 ;; esac
  [ "$hold" -gt 60 ] && hold=60
  [ "$hold" -lt 1 ] && hold=1
  base=$((now + hold))
  next=$(cat "$STATE/next_attempt_up" 2>/dev/null)
  case "$next" in ''|*[!0-9]*) next=0 ;; esac
  if [ "$next" -lt "$base" ]; then
    next=$base
    echo "$next" > "$STATE/next_attempt_up"
  fi
  [ -f "$STATE/arm_since_up" ] || echo "$now" > "$STATE/arm_since_up"
  old=$(st_get)
  st_set idle_armed
  WAIT_ARM=$((next - now))
  [ "$old" = idle_armed ] || log_msg "idle_armed: screen off, timer in ${WAIT_ARM}s (hold=${hold})"
}

# Single idle launch: Activity only (screen is already verified off), then HOME.
eco_launch_once() {
  ECO_VIA=""
  comp=$(resolve_launcher_component)
  if [ -n "$comp" ] && am_launch "$comp"; then ECO_VIA="component:$comp"; return 0; fi
  if am_launch ""; then ECO_VIA="implicit"; return 0; fi
  if monkey_launch; then ECO_VIA="monkey"; return 0; fi
  ECO_VIA="failed"
  return 1
}

eco_backoff() {
  n=$1; crash=$2; now2=$(now_up)
  rm -f "$STATE/attempt_pid" "$STATE/attempt_boot"
  scr=$(cat "$STATE/screen_on" 2>/dev/null); [ "$scr" = 0 ] || scr=1
  if [ "$n" = 1 ] && [ "$crash" = 1 ]; then
    arm=$(cat "$STATE/arm_since_up" 2>/dev/null || echo "$now2")
    within=$((now2 - arm))
    if [ "$within" -lt 300 ] && recover_lspatch_cache; then
      gap=${IDLE_GAP:-5}
      echo $((now2 + gap)) > "$STATE/next_attempt_up"
      if [ "$scr" = 0 ]; then st_set idle_armed; else st_set dead_pending; fi
      log_msg "backoff: crash + LSPatch cache moved -> second idle attempt in ${gap}s (within 5min)"
      stats_event failure "eco#$n crashed, cache moved"
      return 0
    fi
  fi
  b=$(cat "$STATE/backoff_no" 2>/dev/null || echo 0)
  case "$b" in ''|*[!0-9]*) b=0 ;; esac
  b=$((b + 1)); echo "$b" > "$STATE/backoff_no"
  delay=$(eco_retry_delay "$b")
  echo $((now2 + delay)) > "$STATE/next_attempt_up"
  if [ "$scr" = 0 ]; then st_set idle_armed; else st_set dead_pending; fi
  log_msg "backoff #${b}: next idle attempt in ${delay}s"
  stats_event failure "eco#$n failed"
}

eco_attempt() {
  if ! acquire_lock nowait; then
    log_msg "attempt: skipped (eval lock busy)"
    now=$(now_up); echo $((now + 5)) > "$STATE/next_attempt_up"
    return 0
  fi
  now=$(now_up)
  pid=$(app_pid)
  if [ -n "$pid" ]; then
    st_set verifying
    echo $((now + IDLE_VERIFY)) > "$STATE/verify_until"
    log_msg "attempt: skipped (process already alive pid=$pid)"
    release_lock
    return 0
  fi
  # One power dump: screen must still be off.
  if ! screen_is_off; then
    echo 1 > "$STATE/screen_on"
    st_set dead_pending
    log_msg "attempt: cancelled (screen on, user active -> no launch)"
    release_lock
    return 0
  fi
  echo 0 > "$STATE/screen_on"
  st_set attempting
  arm=$(cat "$STATE/arm_since_up" 2>/dev/null || echo "$now")
  down=$((now - arm)); [ "$down" -ge 0 ] || down=0
  n=$(cat "$STATE/attempt_no" 2>/dev/null || echo 0)
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  n=$((n + 1)); echo "$n" > "$STATE/attempt_no"
  echo $$ > "$STATE/attempt_pid"
  boot_id > "$STATE/attempt_boot"
  stats_event attempt "eco#${n} idle=${down}s"
  log_msg "attempt #${n} start pid=dead idle=${down}s screen=off"
  consume_events
  launched=0
  t_launch=$(now_up)
  if eco_launch_once; then launched=1; via=$ECO_VIA; else via=failed; fi
  # Always return to launcher right after the launch command.
  [ "$launched" = 1 ] && eco_home
  if [ "$launched" != 1 ]; then
    log_msg "attempt #${n} launch failed (pid=dead)"
    eco_backoff "$n" 0
    release_lock
    return 0
  fi
  sleep "$IDLE_VERIFY"
  consume_events
  saw_start=$EV_STARTED
  saw_crash=$EV_CRASH
  pid=$(app_pid)
  if [ -n "$pid" ]; then
    rm -f "$STATE/attempt_pid" "$STATE/attempt_boot"
    confirm_alive 1 "$(( $(now_up) - t_launch ))"
    release_lock
    return 0
  fi
  crash=0
  [ "$saw_start" = 1 ] && crash=1
  [ "$saw_crash" = 1 ] && crash=1
  log_msg "attempt #${n} failed (pid=dead via=$via crash=$crash)"
  eco_backoff "$n" "$crash"
  release_lock
}

do_wait() {
  w=$1
  case "$w" in ''|*[!0-9]*) w=60 ;; esac
  [ "$w" -lt 1 ] && w=1
  [ "$w" -gt 86400 ] && w=86400
  sleep "$w" &
  sp=$!
  echo "$sp" > "$STATE/sleep.pid"
  wait "$sp" 2>/dev/null
  [ "$(cat "$STATE/sleep.pid" 2>/dev/null)" = "$sp" ] && rm -f "$STATE/sleep.pid"
  return 0
}

# Initial screen state: one power dump at daemon start.
if screen_is_off; then echo 0 > "$STATE/screen_on"; else echo 1 > "$STATE/screen_on"; fi
pid=$(app_pid)
if [ -n "$pid" ]; then
  st_set alive
  rm -f "$STATE/dead_since_up" "$STATE/arm_since_up" "$STATE/next_attempt_up" "$STATE/verify_until"
else
  st_set dead_pending
  [ -f "$STATE/dead_since_up" ] || echo "$(now_up)" > "$STATE/dead_since_up"
  rm -f "$STATE/verify_until"
fi

while :; do
  consume_events
  scr=$(cat "$STATE/screen_on" 2>/dev/null); [ "$scr" = 0 ] || scr=1
  # If this ROM emits screen_toggled (event-watch wakes the sleep), never poll
  # power: wait for the event (single 86400s sleep). Poll only as a fallback.
  scr_wait=$SCREEN_RECHECK
  [ -f "$STATE/screen_events_seen" ] && scr_wait=86400
  now=$(now_up)
  state=$(st_get)
  pid=$(app_pid)
  w=86400

  if [ -n "$pid" ]; then
    case "$state" in
      alive)
        if [ "$ENABLE_TRIM" = "1" ]; then
          due=$(cat "$STATE/trim_next_up" 2>/dev/null)
          case "$due" in ''|*[!0-9]*) due=$((now + TRIM_INTERVAL)); echo "$due" > "$STATE/trim_next_up" ;; esac
          if [ "$now" -ge "$due" ]; then
            eco_trim_once
            echo $((now + TRIM_INTERVAL)) > "$STATE/trim_next_up"
          else
            w=$((due - now))
          fi
        fi
        ;;
      verifying)
        vf=$(cat "$STATE/verify_until" 2>/dev/null || echo 0)
        case "$vf" in ''|*[!0-9]*) vf=0 ;; esac
        if [ "$now" -ge "$vf" ]; then
          confirm_alive 0
        else
          w=$((vf - now))
        fi
        ;;
      *)
        st_set verifying
        echo $((now + IDLE_VERIFY)) > "$STATE/verify_until"
        log_msg "event: main process started pid=$pid -> verifying ${IDLE_VERIFY}s"
        w=$IDLE_VERIFY
        ;;
    esac
  else
    case "$state" in
      alive|verifying|attempting|'')
        [ -f "$STATE/dead_since_up" ] || echo "$now" > "$STATE/dead_since_up"
        rm -f "$STATE/verify_until"
        if [ "$scr" = 0 ]; then
          arm_dead "$now"; w=$WAIT_ARM
        else
          st_set dead_pending
          log_msg "dead_pending: main process dead, screen on -> wait (no launch while user active)"
          w=$scr_wait
        fi
        ;;
      dead_pending)
        if [ "$scr" = 0 ]; then
          arm_dead "$now"; w=$WAIT_ARM
        else
          w=$scr_wait
        fi
        ;;
      idle_armed)
        if [ "$scr" = 1 ]; then
          st_set dead_pending
          log_msg "idle_cancel: screen on before timer -> no launch"
          w=$scr_wait
        else
          next=$(cat "$STATE/next_attempt_up" 2>/dev/null)
          case "$next" in ''|*[!0-9]*) next=0 ;; esac
          if [ "$now" -ge "$next" ]; then
            eco_attempt
            continue
          fi
          w=$((next - now))
        fi
        ;;
      *)
        st_set dead_pending
        w=$scr_wait
        ;;
    esac
  fi

  do_wait "$w"

  # Safety net if a ROM does not emit screen_toggled: power dump only while
  # the process is dead, the user was active, and no screen event was ever seen.
  if [ ! -f "$STATE/screen_events_seen" ] \
      && [ "$(st_get)" = dead_pending ] && [ "$(cat "$STATE/screen_on" 2>/dev/null)" = 1 ] \
      && [ ! -f "$STATE/.ev_screen" ] && [ ! -f "$STATE/.ev_died" ] && [ ! -f "$STATE/.ev_started" ]; then
    if screen_is_off; then
      echo 0 > "$STATE/screen_on"
      log_msg "event: screen off detected (power check)"
    fi
  fi
done
