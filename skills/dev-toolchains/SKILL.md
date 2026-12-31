---
name: dev-toolchains
description: 按用户要求盘点、安装、升级、修复或迁移 Windows 和 macOS 开发环境，包括 SDK、编辑器、终端、缓存、应用数据、Docker 和本机集群。也用于配置 RustDesk 主控端默认显示方式和 Windows 被控端的局域网直连与外网中继。日常构建、测试、部署和一般报错排查不触发。
---

# 跨平台开发环境

**配置顺序** 先查包管理器已接管的变量和安装脚本。同名变量沿用包管理器设置，避免升级时互相覆盖。Scoop 版 uv 默认跟随 Python current 入口，必须使用 3.12 的项目按 [Windows 指南](references/windows.md#uv-默认解释器与项目例外) 创建独立虚拟环境。Scoop 版 uv 的缓存和托管运行时直接使用 persist 实体目录，不重定向到统一缓存根。优先用受支持的环境变量、配置文件或官方 CLI 直接指定实体目录。有等效配置时不新建联接。只有原生设置无法覆盖所需数据或旧路径仍有依赖时才保留必要的兼容链接，并说明原因。先核实实际读取位置和托管来源，备份后最小修改并回读验证。文件和命令无法完成时，才打开软件通过电脑控制修改。用户明确要求界面操作或需要核验登录、历史等界面状态时可直接使用电脑控制。

## 换机使用

通过当前技能管理器分发完整的 dev-toolchains 目录，保留相对路径。相对命令从该目录执行，项目命令切回目标项目。新机重新发现工具来源和数据位置，先做只读盘点。不要随技能打包环境快照、用户配置、历史、数据库、认证文件或迁移日志。对外只报告分类、数量和验证状态，路径中的用户名、账号、主机和私服地址脱敏。

调用示例

- `$dev-toolchains Windows 安装 Go、Java、Maven 和 VS Code，根目录 <缓存根绝对路径>`
- `$dev-toolchains macOS 配置全部工具，根目录 <缓存根绝对路径>，JDK 21，Node 22`
- `$dev-toolchains 只检查升级后的路径和缓存，不执行安装`
- `$dev-toolchains 恢复 VS Code 的 IDEA 快捷键、Go 和容器运维插件，仅检查已有 CLI`

配置 pwsh 时先读[终端外观](references/operations.md#终端和主机构建)。安装、修复或卸载「在终端中打开」普通和管理员菜单时再读[资源管理器右键菜单](references/windows-shell-verbs.md)。仅美化终端时不安装菜单。

单独配置 VS Code 时直接读[编辑器与扩展](references/editor.md)。终端、容器、Kubernetes、数据库工具和远程传输见[开发运维工具](references/operations.md)。先盘点，再按选定场景补缺。只要求更新文档时不改本机配置。

配置 RustDesk 时按本机角色读[主控端默认适应窗口](references/rustdesk.md#主控端默认适应窗口)或 [Windows 被控端局域网直连与外网中继](references/rustdesk.md#windows-被控端局域网直连与外网中继)。普通环境初始化和只调显示时不启用被控服务、不改防火墙。配置软件不代表获准连接或操控设备。

迁移 Codex、Claude、WorkBuddy、VS Code Chat、Oh My Pi、DSH NEXT 或 Antigravity 前读[应用数据与缓存](references/operations.md#应用数据与缓存)。CC Switch 管理的 skills 保留原目录和各项链接，排除在文件复制、重建和清理范围外。

安装或维护本地 Docker Desktop、共享 Zot、K3s、OKD/CRC 时按[本地集群手册](references/local-clusters.md)选择平台与章节。先盘点现有实例，两个集群互斥，复用共享仓库。只配置客户端或插件时无需启动集群。

用户指定复用登录态调试时，按[日常 Chrome 远程调试](references/operations.md#日常-chrome-远程调试)配置。普通环境初始化不自动开启。

盘点系统盘或迁移微信、企业微信、钉钉、ima、浏览器和 Agent 数据时，先查[配置方式速查](references/operations.md#配置方式速查)，再按[缓存与历史目录复核](references/operations.md#缓存与历史目录复核)执行。已指定换盘的目录若无独立设置且应用支持链接，Windows 默认用目录联接，macOS 验证沙箱可访问后用符号链接。空的升级目录也要覆盖后续写入。已有重定向覆盖的子目录无需重复链接。

## 工作流程

1. 确认操作类型、平台和所选工具。只读检查无需根目录。安装 SDK 时查[按语言选装](references/setup.md#按语言选装)，规划路径时查[目录约定](references/setup.md#目录约定)，先核对已有配置，避免将本机用户名、盘符、Homebrew 前缀或凭据提交到仓库。
2. 根目录管理缓存、依赖仓库和用户工具。SDK 由包管理器管理。新机需要单独指定 Scoop 安装位置时在首次安装时传入 ScoopDir。macOS 采用 brew 自身选择的前缀。核对挂载点、写权限和空间，避免脱机卷、共享可写目录与多台电脑共写同一份缓存。
3. 涉及平台配置时读取对应平台的 [Windows](references/windows.md) 或 [macOS](references/macos.md)。根据项目的 go.mod、.nvmrc、packageManager、rust-toolchain、.python-version、pom.xml 和 Wrapper 选择版本。仅执行所需工具的步骤。已有版本满足要求时复用。只要求编写方案或检查时保持只读。
4. 迁移前记录变量、真实路径和配置，停止相关写入。检查联接、软链接、隐藏文件和凭据。先复制到空目标，校验文件数、大小和关键文件哈希，再切换。保留原文件供回退，禁止盲目合并不同仓库、跟随项目链接复制、清空系统临时目录或整体改写 PATH。迁移凭据目录时维持访问控制。失败时恢复原变量、链接和配置。
5. 选装编辑器时按 [Maven 和 VS Code](references/editor.md) 配置编辑器。按[验收与残留检查](references/audit.md)核对所选工具的命令来源、真实路径、实际写入和项目覆盖。涉及 uv 或 Python 变更时，补查[本项目 MCP 与旧进程](references/audit.md#项目-mcp-与旧进程)。仅用户要求时升级。

只问目录位置、是否可删或迁移是否完成时，直接进入[只读检查](references/audit.md)，跳过安装、升级和清理。用户选择由 Scoop 或 Homebrew 统一安装 Python 时，按其中的 Python 章节处理 uv 自动下载与旧版本。
