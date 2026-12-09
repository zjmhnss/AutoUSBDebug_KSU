#!/system/bin/sh
MODDIR=${0%/*}
RUNDIR="/dev/auto_usb_debug"

echo "=== USB调试自动开关 (事件驱动极简版) ==="
if [ -f "$RUNDIR/daemon.pid" ]; then
  read pid < "$RUNDIR/daemon.pid" 2>/dev/null
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    echo "守护进程状态: 运行中 (PID=$pid)"
  else
    echo "守护进程状态: 未运行 (PID 文件残留)"
  fi
else
  echo "守护进程状态: 未运行"
fi

echo ""
echo "--- 当前 USB 与 ADB 实时检测 ---"
/system/bin/sh "$MODDIR/daemon.sh" --check-only

if [ -f "$RUNDIR/run.log" ]; then
  echo ""
  echo "--- 最近日志 (最多 10 行) ---"
  tail -n 10 "$RUNDIR/run.log"
fi
