# AutoUSBDebug_KSU

极简、纯明文可审计、**内核事件驱动（0 轮询、待机 0% CPU）** 的 SukiSU / KernelSU / APatch / Magisk 模块：

- **连接电脑自动开启 USB 调试**（`settings put global adb_enabled 1`）
- **断开电脑自动关闭 USB 调试**（`settings put global adb_enabled 0`）
- **自动区分电脑数据口与普通充电器 / 快充头**：仅供电连接不误开调试

---

## 核心特性

1. **真事件驱动、零轮询**：基于 BusyBox `uevent` 阻塞监听内核 Netlink 事件，在循环内用纯 Shell `case` 过滤掉高频电池电量事件，平时完全休眠，**待机 0% CPU、零闪存写入**（仅有一个 3 秒 `sleep` 循环轻量检查模块开关状态，开销可忽略）。
2. **精准识别电脑连接**：综合检查 `/sys/class/power_supply/usb/online`、`usb_type`（`[SDP]` / `[CDP]`）、`type`、`/sys/class/android_usb/android0/state` 与 `/sys/class/udc/*/state`，兼容传统 USB-A 与 Type-C PD 数据口。
3. **软重枚举防抖**：开启 `adb_enabled=1` 瞬间设备会触发 USB 软重枚举，内置延迟防抖与撤销保护，避免刚打开就被误关闭。
4. **独立会话与 cgroup 隔离**：通过 `setsid` + `SIGHUP` 免疫并主动迁入根 cgroup（`/sys/fs/cgroup/cgroup.procs`），防止关闭 `adbd` 时被 Android `init` 的 `cgroup.kill` 误杀。
5. **100% 明文 Shell**：无任何加密二进制或闭源黑盒，不触碰无线调试（`adb_wifi_enabled`）。
6. **操作按钮即时开关 + 状态可见**：管理器模块列表的描述栏实时显示当前状态（`运行中` / `已停用`）；点击模块的 **「操作」** 按钮（`action.sh`）即可切换：运行中 → 停用（守护进程退出、`adb_enabled` 复位为 `0`、`ENABLE` 置 `0`）；已停用 → 启用（`ENABLE` 置 `1` 并立即拉起守护进程），全程无需重启。

---

## 兼容环境

- Root 管理器：SukiSU / KernelSU / APatch / Magisk（需内置或已安装支持 `uevent` 的 BusyBox，如 KernelSU / Magisk 自带 BusyBox）
- 系统版本：Android 11 ~ 17 通用（已适配 `Cmd`/Binder 对 FIFO `stdin` 的校验限制及 cgroup v2 清理机制）

---

## 安装与打包

### 方式一：直接刷入 Release 模块包
1. 下载发布的 `AutoUSBDebug_KSU_v*.zip`（或使用 `build.py` 自行打包）。
2. 在 **SukiSU / KernelSU / Magisk 管理器 → 模块 → 从本地安装** 中选择压缩包刷入并重启手机。

### 方式二：从源码一键打包
```bash
python build.py
```
脚本会自动将模块所需文件以 Unix LF 换行和可执行权限位打包生成 `AutoUSBDebug_KSU_<version>.zip`。

---

## 配置项（`config.prop`）

刷入后配置文件位于模块目录 `/data/adb/modules/auto_usb_debug/config.prop`（升级安装会自动保留原配置）：

| 配置项 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `ENABLE` | `1` | `1` 启用模块，`0` 暂停运行（运行中修改约 3 秒内生效，无需重启；点「操作」按钮切换时会同步改写该值；停止时会复位 `adb_enabled=0`） |
| `ALLOW_WHEN_LOCKED` | `1` | `1` 锁屏连电脑也自动开调试；`0` 仅屏幕解锁后允许开启（更安全） |
| `DISCONNECT_DELAY` | `2` | 检测到断开后延迟关闭的秒数（防止重枚举误关，建议 `2~3`） |
| `DEBUG_LOG` | `0` | `1` 开启内存日志（写入 `/dev/auto_usb_debug/run.log`，不写闪存）；`0` 关闭 |

---

## 状态显示、操作按钮与卸载

- **状态显示**：管理器模块列表中本模块的 `description` 栏开头会实时显示当前状态（`【运行中】…` / `【已停用】…`），由 `service.sh`、`action.sh` 与守护进程退出时自动维护。
- **操作按钮（启用 / 停用开关）**：点击模块的 **「操作」** 按钮（执行 `action.sh`）即可切换状态，无需重启：
  - 运行中 → 停用：结束守护进程（含 `uevent` 子进程）、`adb_enabled` 复位为 `0`、`ENABLE` 改为 `0`；
  - 已停用 → 启用：`ENABLE` 改为 `1` 并立即以 `setsid` 拉起守护进程。
  - 同时输出守护进程 PID、各 USB 内核节点识别结果、当前 `adb_enabled` 以及最近日志。
- **卸载**：直接在管理器点击卸载或停用即可，卸载脚本（`uninstall.sh`）会自动终止守护进程并清理 `/dev/auto_usb_debug` 临时目录。
