#!/system/bin/sh
SKIPUNZIP=0

ui_print "- 检查 BusyBox 与 uevent 支持..."
BB=""
for p in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
  if [ -x "$p" ]; then
    BB="$p"
    break
  fi
done
[ -z "$BB" ] && BB="$(command -v busybox 2>/dev/null)"

if [ -n "$BB" ] && "$BB" --list 2>/dev/null | grep -qx 'uevent'; then
  ui_print "- 已找到 BusyBox ($BB)，支持内核 uevent 阻塞监听"
else
  ui_print "! 警告: 未找到支持 uevent 的 BusyBox，将回退兼容模式"
fi

# 探测当前 USB 节点状态（只读）
if [ -r /sys/class/power_supply/usb/usb_type ]; then
  ui_print "- USB 类型节点: $(cat /sys/class/power_supply/usb/usb_type 2>/dev/null)"
fi
for udc in /sys/class/udc/*/state; do
  [ -r "$udc" ] && ui_print "- UDC 节点 ($udc): $(cat "$udc" 2>/dev/null)"
done

# 升级安装时保留旧配置
OLD_CFG="/data/adb/modules/auto_usb_debug/config.prop"
if [ -f "$OLD_CFG" ]; then
  ui_print "- 检测到已有配置，保留原 config.prop"
  cp -f "$OLD_CFG" "$MODPATH/config.prop"
fi

ui_print "- 设置脚本权限..."
set_perm_recursive "$MODPATH" 0 0 0755 0644
for f in service.sh daemon.sh action.sh uninstall.sh; do
  [ -f "$MODPATH/$f" ] && set_perm "$MODPATH/$f" 0 0 0755
done

ui_print "- 安装完成！重启后生效（可在模块目录 config.prop 调整锁屏策略与延迟）。"
