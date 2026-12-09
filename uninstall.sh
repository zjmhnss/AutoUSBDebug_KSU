#!/system/bin/sh
RUNDIR="/dev/auto_usb_debug"

if [ -f "$RUNDIR/pending_off.pid" ]; then
  read p < "$RUNDIR/pending_off.pid" 2>/dev/null
  [ -n "$p" ] && kill "$p" 2>/dev/null
fi
if [ -f "$RUNDIR/uevent.pid" ]; then
  read u < "$RUNDIR/uevent.pid" 2>/dev/null
  [ -n "$u" ] && kill "$u" 2>/dev/null
fi
if [ -f "$RUNDIR/daemon.pid" ]; then
  read d < "$RUNDIR/daemon.pid" 2>/dev/null
  [ -n "$d" ] && kill "$d" 2>/dev/null
fi

rm -rf "$RUNDIR"
