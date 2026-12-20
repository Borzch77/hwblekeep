#!/system/bin/sh
# KSU action button: status + force one evaluation tick (reconnect attempt)
MODDIR=${0%/*}
exec sh "$MODDIR/bin/hwblekeep" action
