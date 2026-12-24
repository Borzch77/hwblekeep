#!/system/bin/sh
# KSU Action: fast read-only status; never starts a reconnect attempt.
MODDIR=${0%/*}
echo "HwBleKeep quick status"
if [ ! -r "$MODDIR/bin/hwblekeep" ]; then
  echo "ERROR: CLI not found: $MODDIR/bin/hwblekeep"
  exit 1
fi
sh "$MODDIR/bin/hwblekeep" action
rc=$?
echo "Action finished (exit=$rc)."
exit "$rc"
