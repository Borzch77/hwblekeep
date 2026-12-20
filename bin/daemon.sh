#!/system/bin/sh
# hwblekeep daemon: light poll every INTERVAL seconds (default 180)
MODDIR=$(cd "$(dirname "$0")/.." && pwd)
. "$MODDIR/bin/lib.sh"
ensure_state

echo $$ > "$PIDFILE"
log_msg "daemon started pid=$$ mode=$MODE interval=${INTERVAL}s"
apply_perms_once
apply_appops_once

trap 'rm -f "$PIDFILE"; log_msg "daemon stopped pid=$$"; exit 0' TERM INT

while :; do
  eval_once
  sleep "${INTERVAL:-180}" &
  wait $!
done
