#!/system/bin/sh
MODDIR=${0%/*}
p=$(cat /data/adb/hwblekeep/daemon.pid 2>/dev/null)
[ -n "$p" ] && kill "$p" 2>/dev/null
rm -rf /data/adb/hwblekeep
