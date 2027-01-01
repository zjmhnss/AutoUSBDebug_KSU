#!/system/bin/sh
MODDIR=${0%/*}
RUNDIR="/dev/auto_usb_debug"
CONFIG="$MODDIR/config.prop"
PROP="$MODDIR/module.prop"

read_enable() {
  en=1
  if [ -f "$CONFIG" ]; then
    while IFS='=' read -r k v; do
      case "$k" in
        ENABLE) en="${v%%[[:space:]#]*}" ;;
      esac
    done < "$CONFIG"
  fi
  echo "$en"
}

set_enable() {
  [ -f "$CONFIG" ] || return 0
  awk -v val="$1" 'BEGIN{done=0} /^ENABLE=/{print "ENABLE=" val; done=1; next} {print} END{if(!done) print "ENABLE=" val}' "$CONFIG" > "$CONFIG.tmp" && mv "$CONFIG.tmp" "$CONFIG"
  chmod 644 "$CONFIG" 2>/dev/null
}

# 更新 module.prop 的 description：开头写「【状态】」，供管理器模块列表展示
update_desc() {
  [ -f "$PROP" ] || return 0
  desc="$(grep '^description=' "$PROP" 2>/dev/null | head -n 1 | sed 's/^description=//')"
  case "$desc" in
    "【运行中】"*|"【已停用】"*) desc="${desc#*】}" ;;
  esac
  [ -n "$desc" ] || return 0
  awk -v line="description=【$1】${desc}" 'BEGIN{done=0} /^description=/{print line; done=1; next} {print} END{if(!done) print line}' "$PROP" > "$PROP.tmp" && mv "$PROP.tmp" "$PROP"
  chmod 644 "$PROP" 2>/dev/null
}

get_daemon_pid() {
  pid=""
  if [ -f "$RUNDIR/daemon.pid" ]; then
    IFS= read -r pid < "$RUNDIR/daemon.pid" 2>/dev/null
  fi
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    echo "$pid"
  fi
}

stop_daemon() {
  pid="$1"
  mkdir -p "$RUNDIR" 2>/dev/null
  # 写入停止标记：守护进程 cleanup 据此复位 adb_enabled=0 并更新描述
  echo "action toggle" > "$RUNDIR/stop_reason"
  kill "$pid" 2>/dev/null
  # 结束 uevent 子进程，确保主循环的阻塞读取立即返回
  if [ -f "$RUNDIR/uevent.pid" ]; then
    upid=""
    IFS= read -r upid < "$RUNDIR/uevent.pid" 2>/dev/null
    [ -n "$upid" ] && kill "$upid" 2>/dev/null
  fi
  i=0
  while [ "$i" -lt 5 ]; do
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
    i=$((i + 1))
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -9 "$pid" 2>/dev/null
    settings put global adb_enabled 0 </dev/null >/dev/null 2>&1
    rm -f "$RUNDIR/daemon.pid" "$RUNDIR/uevent.pid" "$RUNDIR/uevent.fifo" "$RUNDIR/stop_reason"
  fi
}

start_daemon() {
  rm -f "$RUNDIR/stop_reason" "$RUNDIR/daemon.pid"
  SETSID=""
  for bb in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
    if [ -x "$bb" ] && "$bb" --list 2>/dev/null | grep -qx 'setsid'; then
      SETSID="$bb setsid"
      break
    fi
  done
  if [ -z "$SETSID" ] && command -v setsid >/dev/null 2>&1; then
    SETSID="setsid"
  fi
  if [ -n "$SETSID" ]; then
    $SETSID /system/bin/sh "$MODDIR/daemon.sh" </dev/null >/dev/null 2>&1 &
  else
    nohup /system/bin/sh "$MODDIR/daemon.sh" </dev/null >/dev/null 2>&1 &
  fi
  sleep 1
}

pid="$(get_daemon_pid)"

echo "=== USB调试自动开关 (事件驱动极简版) ==="
if [ -n "$pid" ]; then
  echo "当前状态: 运行中 (PID=$pid)"
else
  echo "当前状态: 已停用"
fi
echo ""

if [ -n "$pid" ]; then
  echo "- 正在停用..."
  set_enable 0
  stop_daemon "$pid"
  update_desc "已停用"
  echo "- 已停用: 守护进程已退出，adb_enabled 已复位为 0，ENABLE 已置为 0"
  echo "  （重新启用: 再点一次「操作」按钮，立即生效，无需重启）"
else
  echo "- 正在启用..."
  set_enable 1
  if [ -f "$MODDIR/disable" ]; then
    echo "! 提示: 模块在管理器中处于禁用状态，本次可临时启动，但重启后不会自动运行；如需开机自启请在管理器中重新启用模块。"
  fi
  start_daemon
  newpid="$(get_daemon_pid)"
  if [ -n "$newpid" ]; then
    update_desc "运行中"
    echo "- 已启用: 守护进程已启动 (PID=$newpid)，ENABLE 已置为 1，立即生效"
  else
    update_desc "已停用"
    echo "! 启动失败: 未检测到守护进程，请检查 BusyBox 与 config.prop"
  fi
fi

echo ""
echo "--- 当前 USB 与 ADB 实时检测 ---"
/system/bin/sh "$MODDIR/daemon.sh" --check-only

if [ -f "$RUNDIR/run.log" ]; then
  echo ""
  echo "--- 最近日志 (最多 10 行) ---"
  tail -n 10 "$RUNDIR/run.log"
fi
