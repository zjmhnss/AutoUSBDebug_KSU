#!/system/bin/sh
MODDIR=${0%/*}
RUNDIR="/dev/auto_usb_debug"
CONFIG="$MODDIR/config.prop"

# 等待系统开机完成
until [ "$(getprop sys.boot_completed)" = "1" ]; do
  sleep 2
done

# 等待 SettingsProvider 就绪（最多 30 秒）
i=0
while [ "$i" -lt 15 ]; do
  cur="$(settings get global adb_enabled </dev/null 2>/dev/null)"
  case "$cur" in
    0|1) break ;;
  esac
  sleep 2
  i=$((i + 1))
done

# 读取配置检查是否启用
ENABLE=1
if [ -f "$CONFIG" ]; then
  while IFS='=' read -r k v; do
    case "$k" in
      ENABLE) ENABLE="${v%%[[:space:]#]*}" ;;
    esac
  done < "$CONFIG"
fi

# 更新 module.prop 的 description：开头写「【状态】」，供管理器模块列表展示
update_desc() {
  [ -f "$MODDIR/module.prop" ] || return 0
  desc="$(grep '^description=' "$MODDIR/module.prop" 2>/dev/null | head -n 1 | sed 's/^description=//')"
  case "$desc" in
    "【运行中】"*|"【已停用】"*) desc="${desc#*】}" ;;
  esac
  [ -n "$desc" ] || return 0
  awk -v line="description=【$1】${desc}" 'BEGIN{done=0} /^description=/{print line; done=1; next} {print} END{if(!done) print line}' "$MODDIR/module.prop" > "$MODDIR/module.prop.stmp" && mv "$MODDIR/module.prop.stmp" "$MODDIR/module.prop"
  chmod 644 "$MODDIR/module.prop" 2>/dev/null
}

[ "$ENABLE" = "1" ] || { update_desc "已停用"; exit 0; }

# 清理可能残留的旧守护进程
if [ -f "$RUNDIR/daemon.pid" ]; then
  read old_pid < "$RUNDIR/daemon.pid" 2>/dev/null
  if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
    kill "$old_pid" 2>/dev/null
    sleep 1
  fi
fi

# 优先使用 setsid 创建独立会话启动守护进程，避免跟随父会话被清理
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

update_desc "运行中"
