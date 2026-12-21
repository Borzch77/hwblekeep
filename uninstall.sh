#!/system/bin/sh
MODDIR=${0%/*}
# Validated shutdown stops daemon, watcher and triggers and restores location.
if [ -f "$MODDIR/bin/lib.sh" ]; then
  . "$MODDIR/bin/lib.sh"
  stop_daemon quiet
fi
rm -rf "${HW_STATE:-/data/adb/hwblekeep}"
