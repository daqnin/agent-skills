# 实现说明

## 为什么单次禁用不可靠

- Tailscale 的 Windows 服务由 `tailscaled.exe install-system-daemon` 创建。其源码在 `cmd/tailscaled/install_windows.go` 中明确使用 `mgr.StartAutomatic` 作为 `StartType`，并在服务已存在时直接报错退出。
- Scoop 的 `extras/tailscale` 清单中：
  - `pre_uninstall` 会停止 `tailscale-ipn` 和 `Tailscale` 服务；
  - `uninstaller` 会执行 `tailscaled.exe uninstall-system-daemon`；
  - `post_install` 会重新执行 `tailscaled.exe install-system-daemon`。
- `scoop update` 会先执行旧版本卸载流程，再安装新版本。因此一次性在 Dism++ 或服务管理器里把服务设为禁用，更新后会被重新创建为自动启动。
- Scoop 的安装流程在 `post_install` 之前创建开始菜单快捷方式，所以 `install-system-daemon` 触发的 7045 事件到达时，新版快捷方式已经创建，守卫可以在同一次更新中立即改写它。

## 为什么手动模式还需要启动器

服务设为 `Manual` 后，Windows 不会在开机时启动它；但 Tailscale 的 Windows 客户端 `tailscale-ipn.exe` 不会自动调用服务启动。普通用户直接启动客户端时，客户端只打开窗口，`tailscale status` 返回 `failed to connect to local tailscaled process`。

默认服务 DACL 只给交互用户读取和查询权限，没有 `SERVICE_START`、`SERVICE_STOP`。因此方案分三层：

1. 计划任务维护服务启动类型为 `Manual`，并在启动时清理任何残留进程。
2. 守卫给 `IU`（交互用户）和 `SU`（服务登录用户）补充 `RP`（`SERVICE_START`）与 `WP`（`SERVICE_STOP`），不授予 `DC`/`SD`/`WD`。
3. Scoop 的 `Tailscale.lnk` 指向 `wscript.exe "C:\ProgramData\TailscaleManualStart\open-tailscale.vbs"`。VBS 隐藏启动 PowerShell，PowerShell 启动服务并等待 `Running`，再打开 `tailscale-ipn.exe`。

脚本按规范顺序重写访问权限字符串，并在 `sc.exe sdset` 后重新读取 SDDL 验证，避免破坏其他服务 ACE。

## 计划任务

- 名称：`\Tailscale-ManualStart-Guard`
- 身份：`NT AUTHORITY\SYSTEM`，最高权限
- 触发器 1：`AtStartup`
- 触发器 2：System 日志 `7045`，过滤 `ServiceName=Tailscale`
- 动作：使用 Windows PowerShell 5.1 静默运行守卫脚本
- 设置：允许电池供电启动、错过触发后尽快启动、失败重试 3 次、忽略重叠实例

事件触发用于覆盖 Scoop 更新时重建服务；启动触发用于系统重启后重新断言状态，并修补可能被 Scoop 重建的快捷方式。

## 安装目录与状态

默认安装目录为 `C:\ProgramData\TailscaleManualStart`：

| 文件 | 用途 |
| --- | --- |
| `config.json` | Tailscale 目录、服务名、任务名、启动器路径 |
| `state.json` | 原始服务 `Start` 值、原始 SDDL、原始快捷方式属性 |
| `tailscale-guard.ps1` | SYSTEM 守卫脚本 |
| `open-tailscale.ps1` | 用户会话下的按需启动逻辑 |
| `open-tailscale.vbs` | 无控制台窗口的快捷方式入口 |
| `tailscale-guard.log` | 守卫运行日志 |

重复安装时会保留首次保存的原始状态，避免把已修改的配置误当成原始配置。

## 验证记录

已在 Windows 11 + Scoop 安装的 Tailscale 环境上验证过以下行为：

- 重建服务后计划任务自动将服务恢复为 `Manual`、停止进程、补充 DACL 并修补快捷方式，任务结果为 `0`。
- 以普通用户点击 Scoop 的 Tailscale 快捷方式后服务进入 `Running`，`tailscale-ipn` 和 `tailscaled` 进程启动，`tailscale status` 退出码为 0。
- 普通用户执行 `sc.exe stop Tailscale` 成功，最终服务为 `Stopped / Manual`，无残留进程。

## 排查

- 快捷方式仍打开未连接客户端：检查快捷方式目标是否是 `wscript.exe`、参数是否指向 `open-tailscale.vbs`，并查看 `tailscale-guard.log`。
- 服务 `Start=4`：说明被别的规则设成了禁用；重新运行守卫或安装脚本，确认没有其他计划任务在写入 `Tailscale`。
- 手动启动提示拒绝访问：检查 `sc.exe sdshow Tailscale`，确认 `IU` 的 ACE 含 `RP` 和 `WP`。
- 更新后没有自动恢复：查看计划任务事件订阅是否存在，以及日志里是否有 `Patched Tailscale shortcut` 记录。
- Tailscale 目录不在默认位置：使用 `-TailscaleDir` 指定 `tailscaled.exe` 与 `tailscale-ipn.exe` 所在目录。
