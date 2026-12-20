#!/system/bin/sh
MODDIR=${0%/*}
sh "$MODDIR/bin/hwblekeep" start >/dev/null 2>&1
