# RustDesk 远程桌面

按本机角色选读。主控端发起连接，被控端接受连接；同一台机器兼任时分别配置。先核对客户端版本、安装来源和生效配置。下文以 Windows 版 1.5.5 为例，配置目录通常为 `%APPDATA%\RustDesk\config`。仅检查或编写方案时不写入、不启动会话。

## 主控端默认适应窗口

每次打开远程桌面时，画面自适应窗口大小，保留远端分辨率。

1. 在主控端当前用户的 RustDesk 主窗口中，选择「设置 → 显示 → 默认显示方式 → 适应窗口」（Scale adaptive）。只改会话工具栏不会设置新设备的默认值。
2. 用文件配置时，核实当前版本的 `RustDesk_default.toml`，在 `[options]` 下设置 `view_style = 'adaptive'`。离线修改前确认没有活动会话、客户端已正常退出，备份后只合并这一项。重开后回读默认显示方式。受管策略锁定时先查管理来源。
3. 已有设备可能在 `peers\<ID>.toml` 顶层保存了 `view_style`。若已保存 `original`，该设备可能仍按原始尺寸打开。用户要求同步已有设备时，只对指定设备按上一步的离线流程改为 `'adaptive'`，或在获准的会话中选「适应窗口」。保留其他设备的偏好、凭据和连接方式。
4. 获准实测时，用未单独设置显示方式的设备新建会话，缩放本地窗口，确认无需手动切换即可看到完整桌面。改过单机设置的设备还需在下次重新连接时复核。未连接时只报告默认值和覆盖项的回读结果。

## Windows 被控端局域网直连与外网中继

保留局域网发现和公网 ID 注册。需要「局域网优先直连、外网强制中继」时，再配置下方双向防火墙规则。规则只针对 RustDesk，也会影响本机发起的连接和在线更新。

### 先核对服务与连接条件

- 用 `Get-CimInstance Win32_Service -Filter "Name='RustDesk'"` 核对服务状态、启动类型、运行身份和实际程序路径。对照用户配置与服务账户的生效配置；LocalService 通常位于 `%SystemRoot%\ServiceProfiles\LocalService\AppData\Roaming\RustDesk\config`。不要把整份用户配置复制给服务。
- 核对 `RustDesk2.toml` 的 `[options]`：`stop-service` 不为 `'Y'`，`enable-lan-discovery` 不为 `'N'`。按实际 `custom-rendezvous-server`、`relay-server`、代理和服务端配置确认 ID 注册、中继及必要依赖的端点。保留现有密钥、密码和访问审批方式。只报告状态，不输出配置全文、ID 或服务器地址。
- 仅在获准提供开机被控服务时恢复或安装服务。已安装时按需设为自动启动并启动服务；服务缺失时用客户端安装服务入口，或确认版本支持后用已核实的 `RustDesk.exe --install-service`，再验证 `Auto`、`Running` 和 ID 上线。遇到系统审批交由本人完成。不要中断现有会话，修改规则前准备本地回退途径。

### 让规则随网络变化

1. **识别当前局域网。** 从 `Get-NetAdapter -Physical` 选出状态为 Up 的非虚拟以太网和 Wi-Fi（接口类型 6、71）。用接口索引关联 `Get-NetIPAddress -PolicyStore ActiveStore`，取 `Preferred` 且未标记 `SkipAsSource` 的地址，按实际 `PrefixLength` 计算 IPv4、IPv6 直连前缀。合并多网卡范围，排除 VPN、Tailscale、代理隧道、WSL 和虚拟交换机。不要写死网段、假定 `/24` 或把全部私网算作本地。确认断网时清除旧网段例外；查询失败不当作断网。
2. **预览阻断范围。** 按地址族合并区间，从可路由单播地址中扣除回环、当前直连前缀和已核准的 ID、中继等基础设施地址。覆盖 IPv6 全局地址、ULA 和可能的 NAT64 路径，保留必要的局域网广播、组播和发现流量。域名需核实全部有效 A/AAAA 记录并随变更更新。端点不明、代理掩盖目标或规则会切断现有会话时，暂停应用并说明限制。
3. **只约束目标程序。** 先查同名规则和任务，来源不明时停止。备份原规则和配置。经授权后，首次用 `New-NetFirewallRule` 在 `PersistentStore` 创建 `RustDesk-LanRelay-Inbound` 和 `RustDesk-LanRelay-Outbound`，分别指定入站和出站，绑定已核实的程序绝对路径，启用 `Profile Any`、`Action Block`，`RemoteAddress` 只填上一步的阻断范围。显式阻断优先于允许，不能先封全部再加放行。另核实原有入站允许规则覆盖局域网发现和直连。用 `Get-NetFirewallRule -PolicyStore ActiveStore` 配合 `Get-NetFirewallApplicationFilter`、`Get-NetFirewallAddressFilter` 回读两条规则。
4. **准备刷新脚本。** 在目标机生成仅管理员和 SYSTEM 可写的 `%ProgramFiles%\RustDesk-LanRelay\Refresh.ps1`。每次按第 1、2 步重新计算，核对两条规则的启用状态、方向、动作和程序路径，仅在地址集合变化时用 `Set-NetFirewallAddressFilter` 更新持久规则。回读两条生效规则，不匹配时恢复原范围并返回非零。先预览切网、双网卡、IPv6 和断网的计算结果。
5. **注册并验证自动刷新。** 经授权注册或复用 SYSTEM 任务 `RustDesk-LanRelay-Refresh`，开机、切网（`Microsoft-Windows-NetworkProfile/Operational` 事件 10000、10001、4004）、休眠恢复（System 中 Power-Troubleshooter 事件 1）时运行，每 15 分钟补查。用受保护的绝对路径启动 PowerShell，避免并发写入。立即运行一次，核对本次运行时间、返回码为 0 和生效范围。当前用户的执行策略不适用于 SYSTEM。遇到策略拒绝时停止并交由本人处理；若已明确批准该任务使用 `RemoteSigned`，仅限任务的 PowerShell 进程，不修改全局策略。

**排查固定中继。** 仅关闭打洞不能保证外网强制中继。主控端 `peers\<ID>.toml` 的 `[options]` 若设有 `force-always-relay = 'Y'`，局域网也会走中继。若要撤回原来的全中继方案，先验证双向规则，再在获准调整的发起端取消目标设备的固定中继，按原备份恢复此前在 `RustDesk_local.toml` 中禁用的 TCP 打洞（`enable-tcp-punch = 'N'`）。只配置被控端时不改本机的 `peers` 或主控偏好。

### 验收与回退

| 场景 | 通过条件 |
| --- | --- |
| 服务与发现 | 服务按约定启动；同网段可发现本机（默认 UDP 21119）；外网客户端按 ID 可见本机持续在线，中继端点可达。 |
| 局域网 | 经授权由同网段设备发起新会话，连接信息显示直连（如「加密直连」）。 |
| 外网 | 经授权由不同网络的设备用普通 ID 发起新会话，确认显示中继（如「加密中继连接」）。不加 `/r`，不预设固定中继。仅 ID 在线、端口可达或防火墙生效时，标注「外网中继未实测」。 |
| 网络变化 | 核对最近一次刷新和双向规则：新网段可直连，旧网段已移除，仍连接的第二张网卡不受影响。无切网条件时单列未验证项。 |

失败时先停用本次新增的刷新任务，按备份恢复改过的偏好、规则和服务状态，仅清理本次新增的资源，复核原有连接能力。升级或移动程序、更换服务器后重新核对路径和端点。
