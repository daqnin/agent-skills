---
name: tailscale-manual-start
description: 在 Windows 上把 Scoop 安装的 Tailscale 改为按需启动：开机不自启，点击 Scoop 的 Tailscale 快捷方式时启动服务并正常打开客户端，且 Scoop 更新重建服务后仍保留设置；不用于要求开机自动连接 Tailscale 的场景。
---

# Tailscale 按需启动（Windows / Scoop）

将 Scoop 安装的 Windows 版 Tailscale 从“开机自动运行服务”改为“手动打开时按需启动服务”。目标是：

- Windows 重启后 `Tailscale` 服务不自动运行。
- 点击 Scoop 创建的 `Tailscale` 开始菜单快捷方式后，服务和客户端都能正常使用。
- `scoop update tailscale` 卸载并重装服务后，以上行为仍然保留。

## 适用条件

- Windows 10/11，Tailscale 通过 Scoop 安装，服务名为 `Tailscale`。
- 用户通过 Scoop 创建的 `Tailscale` 开始菜单快捷方式打开客户端。
- 安装、校验和卸载需要管理员权限；脚本会检查。

## 不可省略的设计约束

- 服务启动类型应为 `Manual`（注册表 `Start=3`），不要用 `Disabled`，否则手动启动也会失败。
- 一次性执行 `sc config` 或 Dism++ 禁用不能持久化：Scoop 更新时会卸载并重新安装 Tailscale，`post_install` 中的 `tailscaled.exe install-system-daemon` 会把服务重新创建为 `Automatic`。
- 仅把服务设为 `Manual` 还不够：实测 `tailscale-ipn.exe` 不会自动启动手动状态的服务，CLI 会报 `failed to connect to local tailscaled process`。
- 直接运行 `tailscale-ipn.exe` 或自定义快捷方式不会经过按需启动器；本技能修补 Scoop 生成的 `Start Menu\Programs\Scoop Apps\Tailscale.lnk`。如果此前手工导入过 `add-startup.reg`，请删除 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` 中的 `Tailscale` 值，否则登录时仍会自动弹出未连接的客户端。
- 正确做法是同时维护三件事：服务保持 `Manual`、交互用户拥有该服务的启动/停止权限、Scoop 快捷方式指向按需启动器。
- 不要授予交互用户修改服务配置或安全描述符的权限，只添加 `SERVICE_START` 和 `SERVICE_STOP`（SDDL 中的 `RP`、`WP`）。
- 不要删除或重写无关的服务 ACE、计划任务、快捷方式和用户文件。

机制、依据和故障排查见 [references/implementation-notes.md](references/implementation-notes.md)。

## 使用流程

在管理员 PowerShell 7 中运行：

```powershell
$tailscaleDir = scoop prefix tailscale
pwsh -File scripts/Install-TailscaleManualStart.ps1 -TailscaleDir $tailscaleDir
```

无法自动获取目录时可省略 `-TailscaleDir`，脚本会尝试从 Scoop 环境变量、PATH 和命令位置定位；仍失败时按报错提示传入包含 `tailscaled.exe`、`tailscale-ipn.exe` 的目录。

安装脚本会：

1. 将运行时脚本复制到 `%ProgramData%\TailscaleManualStart`，并保存原始服务与快捷方式状态到 `state.json`。
2. 注册 SYSTEM 计划任务 `\Tailscale-ManualStart-Guard`，触发器为系统启动和 System 日志 `7045`（`ServiceName=Tailscale`）服务安装事件。
3. 立即执行一次守卫，将服务设为 `Manual`、停止残留进程、补充服务 DACL 权限，并把 Scoop 的 `Scoop Apps\Tailscale.lnk` 改为指向隐藏启动器。
4. 检查启动类型、权限和快捷方式是否生效。

## 校验

管理员 PowerShell 7 中运行静态检查和可选的重装回归测试：

```powershell
pwsh -File scripts/Test-TailscaleManualStart.ps1
pwsh -File scripts/Test-TailscaleManualStart.ps1 -SimulateServiceReinstall
```

`-SimulateServiceReinstall` 会调用 `tailscaled uninstall-system-daemon` 和 `install-system-daemon` 模拟 Scoop 更新重建服务，确认计划任务自动恢复 `Manual`、DACL 和快捷方式。仅在允许短暂中断 Tailscale 时使用。

手动验收需要在**普通权限**会话中完成：

```powershell
$shortcut = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Scoop Apps\Tailscale.lnk"
Start-Process $shortcut
# 等待几秒，确认服务已启动且 CLI 可以连接
tailscale status
# 结束后按需停止服务，无需管理员权限
sc.exe stop Tailscale
```

验收标准：`tailscale status` 退出码为 0 并显示本机状态；重启 Windows 后 `Get-Service Tailscale` 为 `Stopped`、`StartType` 为 `Manual`。

## 卸载与恢复

```powershell
pwsh -File scripts/Uninstall-TailscaleManualStart.ps1
```

卸载脚本会删除守卫计划任务和 `%ProgramData%\TailscaleManualStart`，并根据 `state.json` 恢复原始服务启动类型、服务 DACL 和快捷方式目标。恢复后的服务停留在当前状态，下一次系统启动才按原始启动类型运行。

## 脚本

- `scripts/Install-TailscaleManualStart.ps1`：安装、复制运行时文件、保存状态、注册任务并立即应用。
- `scripts/Test-TailscaleManualStart.ps1`：校验服务、DACL、计划任务和快捷方式，可选模拟 Scoop 服务重装。
- `scripts/Uninstall-TailscaleManualStart.ps1`：恢复原始状态并清理安装目录。
- `scripts/tailscale-guard.ps1`：以 SYSTEM 运行的守卫脚本，可幂等重复执行。
- `scripts/open-tailscale.ps1` / `scripts/open-tailscale.vbs`：隐藏窗口启动服务并打开 Tailscale 客户端。
