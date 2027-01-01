#!/system/bin/sh
MODDIR=${0%/*}
CONFIG="$MODDIR/config.prop"
RUNDIR="/dev/auto_usb_debug"
WATCH_PID=""

# 默认配置
ENABLE=1
ALLOW_WHEN_LOCKED=1
DISCONNECT_DELAY=2
DEBUG_LOG=0

load_config() {
  [ -f "$CONFIG" ] || return
  while IFS='=' read -r key val; do
    case "$key" in
      ''|\#*) continue ;;
      ENABLE) ENABLE="${val%%[[:space:]#]*}" ;;
      ALLOW_WHEN_LOCKED) ALLOW_WHEN_LOCKED="${val%%[[:space:]#]*}" ;;
      DISCONNECT_DELAY) DISCONNECT_DELAY="${val%%[[:space:]#]*}" ;;
      DEBUG_LOG) DEBUG_LOG="${val%%[[:space:]#]*}" ;;
    esac
  done < "$CONFIG"
  case "$DISCONNECT_DELAY" in
    ''|*[!0-9]*) DISCONNECT_DELAY=2 ;;
  esac
}

find_busybox() {
  for p in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
    if [ -x "$p" ]; then
      echo "$p"
      return 0
    fi
  done
  command -v busybox 2>/dev/null
}

log_msg() {
  [ "$DEBUG_LOG" = "1" ] || return 0
  mkdir -p "$RUNDIR" 2>/dev/null
  echo "$(date '+%m-%d %H:%M:%S') $1" >> "$RUNDIR/run.log"
}

get_usb_online() {
  local v=""
  if [ -r /sys/class/power_supply/usb/online ]; then
    IFS= read -r v < /sys/class/power_supply/usb/online 2>/dev/null
  fi
  [ "$v" = "1" ] && echo "1" || echo "0"
}

# 判断是否连接电脑数据口（返回 0=已连电脑，1=未连/仅充电头）
is_pc_connected() {
  local online="" usb_type="" ptype="" astate="" ustate="" udc=""
  online="$(get_usb_online)"
  if [ "$online" != "1" ]; then
    return 1
  fi

  if [ -r /sys/class/power_supply/usb/usb_type ]; then
    IFS= read -r usb_type < /sys/class/power_supply/usb/usb_type 2>/dev/null
    case "$usb_type" in
      *'[SDP]'*|*'[CDP]'*) return 0 ;;
    esac
  fi

  if [ -r /sys/class/power_supply/usb/type ]; then
    IFS= read -r ptype < /sys/class/power_supply/usb/type 2>/dev/null
    case "$ptype" in
      USB|USB_CDP) return 0 ;;
    esac
  fi

  if [ -r /sys/class/android_usb/android0/state ]; then
    IFS= read -r astate < /sys/class/android_usb/android0/state 2>/dev/null
    case "$astate" in
      CONNECTED|CONFIGURED) return 0 ;;
    esac
  fi

  for udc in /sys/class/udc/*/state; do
    if [ -r "$udc" ]; then
      IFS= read -r ustate < "$udc" 2>/dev/null
      if [ "$ustate" = "configured" ]; then
        return 0
      fi
    fi
  done

  return 1
}

is_screen_locked() {
  dumpsys window policy </dev/null 2>/dev/null | grep -q 'showing=true'
}

# 只读模式（供校验与 action.sh 调用，绝不修改任何系统设置）
if [ "$1" = "--check-only" ]; then
  load_config
  online="$(get_usb_online)"
  usb_type=""
  ptype=""
  astate=""
  udc_summary=""
  [ -r /sys/class/power_supply/usb/usb_type ] && IFS= read -r usb_type < /sys/class/power_supply/usb/usb_type 2>/dev/null
  [ -r /sys/class/power_supply/usb/type ] && IFS= read -r ptype < /sys/class/power_supply/usb/type 2>/dev/null
  [ -r /sys/class/android_usb/android0/state ] && IFS= read -r astate < /sys/class/android_usb/android0/state 2>/dev/null
  for udc in /sys/class/udc/*/state; do
    [ -r "$udc" ] && { IFS= read -r us < "$udc" 2>/dev/null; udc_summary="$udc=$us "; }
  done
  if is_pc_connected; then
    pc=1
  else
    pc=0
  fi
  echo "ENABLE=$ENABLE ALLOW_WHEN_LOCKED=$ALLOW_WHEN_LOCKED DISCONNECT_DELAY=$DISCONNECT_DELAY"
  echo "online=$online"
  echo "type=$ptype"
  echo "usb_type=$usb_type"
  echo "android_usb_state=$astate"
  echo "udc=${udc_summary% }"
  echo "IS_PC_CONNECTED=$pc"
  echo "adb_enabled=$(settings get global adb_enabled </dev/null 2>/dev/null)"
  exit 0
fi

# 正式守护模式：标准输入兜底绑定到 /dev/null，防止 Binder/cmd 继承异常 fd
exec </dev/null
# 主动迁入根 cgroup，避免通过 adb shell 热启动时随 adbd 停止被 cgroup.kill 连坐
if [ -w /sys/fs/cgroup/cgroup.procs ]; then
  echo "$$" > /sys/fs/cgroup/cgroup.procs 2>/dev/null || true
fi
load_config
[ "$ENABLE" = "1" ] || exit 0

BUSYBOX="$(find_busybox)"
if [ -z "$BUSYBOX" ]; then
  log_msg "ERROR: busybox not found"
  exit 1
fi

mkdir -p "$RUNDIR" 2>/dev/null
rm -f "$RUNDIR/stop_reason"
echo "$$" > "$RUNDIR/daemon.pid"

cur_adb="$(settings get global adb_enabled </dev/null 2>/dev/null)"
[ "$cur_adb" = "1" ] || cur_adb="0"
echo "$cur_adb" > "$RUNDIR/last_adb"
echo "0" > "$RUNDIR/last_on_ts"

cancel_pending_off() {
  if [ -f "$RUNDIR/pending_off.pid" ]; then
    local pid=""
    IFS= read -r pid < "$RUNDIR/pending_off.pid" 2>/dev/null
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null
    fi
    rm -f "$RUNDIR/pending_off.pid"
  fi
}

cleanup() {
  trap '' INT TERM
  cancel_pending_off
  if [ -f "$RUNDIR/uevent.pid" ]; then
    local upid=""
    IFS= read -r upid < "$RUNDIR/uevent.pid" 2>/dev/null
    [ -n "$upid" ] && kill "$upid" 2>/dev/null
    rm -f "$RUNDIR/uevent.pid"
  fi
  if [ -n "$WATCH_PID" ]; then
    kill "$WATCH_PID" 2>/dev/null
  fi
  # 因模块被停用 / ENABLE 改为 0 而停止时，复位自动打开的 USB 调试
  if [ -f "$RUNDIR/stop_reason" ]; then
    local reason=""
    IFS= read -r reason < "$RUNDIR/stop_reason" 2>/dev/null
    settings put global adb_enabled 0 </dev/null >/dev/null 2>&1
    log_msg "stopped by control ($reason) -> adb_enabled=0"
    rm -f "$RUNDIR/stop_reason"
    # 同步管理器模块列表描述栏状态（action.sh 触发时由 action.sh 自行更新，避免并发写）
    if [ "$reason" != "action toggle" ] && [ -f "$MODDIR/module.prop" ]; then
      local desc=""
      desc="$(grep '^description=' "$MODDIR/module.prop" 2>/dev/null | head -n 1 | sed 's/^description=//')"
      case "$desc" in
        "【运行中】"*|"【已停用】"*) desc="${desc#*】}" ;;
      esac
      if [ -n "$desc" ]; then
        awk -v line="description=【已停用】${desc}" 'BEGIN{done=0} /^description=/{print line; done=1; next} {print} END{if(!done) print line}' "$MODDIR/module.prop" > "$MODDIR/module.prop.dtmp" && mv "$MODDIR/module.prop.dtmp" "$MODDIR/module.prop"
        chmod 644 "$MODDIR/module.prop" 2>/dev/null
      fi
    fi
  fi
  rm -f "$RUNDIR/daemon.pid" "$RUNDIR/uevent.fifo"
  log_msg "daemon exited"
  exit 0
}
trap '' HUP
trap cleanup INT TERM

# 控制面监听：管理器停用模块（模块目录出现 disable 文件）或 config.prop 中 ENABLE 被改为非 1 时，
# 立即停止守护进程并复位 USB 调试，无需等待重启
watch_control() {
  while sleep 3; do
    reason=""
    if [ -f "$MODDIR/disable" ]; then
      reason="module disabled"
    else
      load_config
      [ "$ENABLE" = "1" ] || reason="ENABLE=${ENABLE:-0}"
    fi
    [ -n "$reason" ] || continue
    log_msg "control: $reason -> stopping daemon"
    echo "$reason" > "$RUNDIR/stop_reason"
    kill "$MAIN_PID" 2>/dev/null
    # 同时结束 uevent 子进程，确保主循环的阻塞读取立即返回
    if [ -f "$RUNDIR/uevent.pid" ]; then
      upid=""
      IFS= read -r upid < "$RUNDIR/uevent.pid" 2>/dev/null
      [ -n "$upid" ] && kill "$upid" 2>/dev/null
    fi
    exit 0
  done
}
MAIN_PID=$$
watch_control &
WATCH_PID=$!

sync_state() {
  local cur_adb="0" last_on="0" now=0 online="0" delay=0 elapsed=0 rc=0
  cur_adb="$(settings get global adb_enabled </dev/null 2>/dev/null)"
  [ "$cur_adb" = "1" ] || cur_adb="0"
  echo "$cur_adb" > "$RUNDIR/last_adb"
  [ -f "$RUNDIR/last_on_ts" ] && IFS= read -r last_on < "$RUNDIR/last_on_ts" 2>/dev/null

  if is_pc_connected; then
    cancel_pending_off
    if [ "$cur_adb" != "1" ]; then
      if [ "$ALLOW_WHEN_LOCKED" = "0" ] && is_screen_locked; then
        log_msg "PC connected but screen locked, skip enabling adb"
        return 0
      fi
      settings put global adb_enabled 1 </dev/null >/dev/null 2>&1
      rc=$?
      if [ "$rc" -eq 0 ]; then
        echo "1" > "$RUNDIR/last_adb"
        date +%s > "$RUNDIR/last_on_ts"
        log_msg "PC connected -> adb_enabled=1 (ok)"
      else
        log_msg "ERROR: settings put adb_enabled 1 failed (rc=$rc)"
      fi
    fi
  else
    [ "$cur_adb" = "1" ] || return 0
    if [ -f "$RUNDIR/pending_off.pid" ]; then
      local old_p=""
      IFS= read -r old_p < "$RUNDIR/pending_off.pid" 2>/dev/null
      if [ -n "$old_p" ] && kill -0 "$old_p" 2>/dev/null; then
        return 0
      fi
    fi

    online="$(get_usb_online)"
    delay="$DISCONNECT_DELAY"
    if [ "$online" = "1" ]; then
      delay=$((DISCONNECT_DELAY + 2))
      now="$(date +%s)"
      elapsed=$((now - last_on))
      if [ "$elapsed" -lt 5 ] && [ "$delay" -lt $((5 - elapsed)) ]; then
        delay=$((5 - elapsed))
      fi
    fi

    (
      sleep "$delay"
      if ! is_pc_connected; then
        settings put global adb_enabled 0 </dev/null >/dev/null 2>&1
        rc_off=$?
        if [ "$rc_off" -eq 0 ]; then
          echo "0" > "$RUNDIR/last_adb"
          log_msg "PC disconnected -> adb_enabled=0 (ok)"
        else
          log_msg "ERROR: settings put adb_enabled 0 failed (rc=$rc_off)"
        fi
      fi
      rm -f "$RUNDIR/pending_off.pid"
    ) </dev/null >/dev/null 2>&1 &
    echo "$!" > "$RUNDIR/pending_off.pid"
  fi
}

# 启动时先同步一次当前状态
sync_state
log_msg "daemon started (pid=$$, busybox=$BUSYBOX)"
[ -f "$RUNDIR/stop_reason" ] && cleanup

# 事件驱动主循环：通过 fd 3 读取 FIFO，保证 fd 0 (stdin) 始终为 /dev/null
if "$BUSYBOX" --list 2>/dev/null | grep -qx 'uevent'; then
  while true; do
    [ -f "$RUNDIR/stop_reason" ] && cleanup
    rm -f "$RUNDIR/uevent.fifo"
    mkfifo "$RUNDIR/uevent.fifo" 2>/dev/null || break
    "$BUSYBOX" uevent > "$RUNDIR/uevent.fifo" 2>/dev/null &
    echo "$!" > "$RUNDIR/uevent.pid"

    exec 3< "$RUNDIR/uevent.fifo"
    ev_subsys=""
    ev_ps_name=""
    ev_usb_state=""
    while IFS= read -r line <&3; do
      case "$line" in
        SUBSYSTEM=*)
          ev_subsys="${line#SUBSYSTEM=}"
          ;;
        POWER_SUPPLY_NAME=*)
          ev_ps_name="${line#POWER_SUPPLY_NAME=}"
          ;;
        USB_STATE=*)
          ev_usb_state="${line#USB_STATE=}"
          ;;
        "")
          case "$ev_subsys" in
            android_usb|udc|typec|extcon)
              sync_state
              ;;
            power_supply)
              [ "$ev_ps_name" = "usb" ] && sync_state
              ;;
            *)
              [ -n "$ev_usb_state" ] && sync_state
              ;;
          esac
          ev_subsys=""
          ev_ps_name=""
          ev_usb_state=""
          ;;
      esac
    done
    exec 3<&-
    [ -f "$RUNDIR/stop_reason" ] && cleanup

    rm -f "$RUNDIR/uevent.fifo" "$RUNDIR/uevent.pid"
    sleep 5
  done
else
  log_msg "WARN: uevent applet missing, fallback polling"
  while true; do
    [ -f "$RUNDIR/stop_reason" ] && cleanup
    sync_state
    sleep 3
  done
fi
