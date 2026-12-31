# 开发运维工具

先按场景核对实际来源。Windows 用 `Get-Command 工具名 -All`、`scoop list` 和 `scoop bucket list`，macOS 用 `type -a 工具名` 和 `brew list --versions`。只补缺失项。只读盘点不启动 Docker、集群、数据库连接或远端会话。

## 终端和主机构建

Windows 从已配置的 Scoop 根安装。已有 bucket 跳过添加。仅需基础终端时安装 Git 和 pwsh 即可。使用 Windows Terminal 时将 PowerShell 7 设为默认配置，字体使用下方核验的实际字体族名。VS Code 中将 `terminal.integrated.profiles.windows` 的 PowerShell 7 路径和 `terminal.external.windowsExec` 指向 `Join-Path (scoop prefix pwsh) 'pwsh.exe'` 的实际结果，默认配置名保持一致。

```powershell
scoop install main/git main/pwsh
scoop bucket add extras
scoop bucket add nerd-fonts
scoop install nerd-fonts/JetBrainsMono-NF main/oh-my-posh
scoop install extras/posh-git extras/psreadline extras/completionpredictor
```

### pwsh 主题、字体与透明度

从技能根目录执行。保留现有可信主题，跨机器复用时使用随附的[双行主题](../assets/pwsh.omp.json)，显示用户、Python 版本与虚拟环境、完整路径、Git 分支与暂存记录数，命令失败时第二行箭头变红。用户可将主题放到指定配置根，以下示例放在 PowerShell 配置旁。不要写入 Scoop 版本目录。

```powershell
$theme = Join-Path (Split-Path $PROFILE.CurrentUserCurrentHost) 'pwsh.omp.json'
New-Item -ItemType Directory -Path (Split-Path $theme) -Force | Out-Null
if (!(Test-Path -LiteralPath $theme)) { Copy-Item ./assets/pwsh.omp.json -Destination $theme }
oh-my-posh print primary --config $theme --shell uni --plain
Add-Type -AssemblyName PresentationCore
[Windows.Media.Fonts]::SystemFontFamilies.Source | Where-Object { $_ -like 'JetBrainsMono*' }
```

Windows Terminal 稳定版从 `$env:LOCALAPPDATA/Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState/settings.json` 读取，其他版本先定位实际文件。备份后按 GUID 合并 `profiles.list` 中普通 pwsh 和已有的 pwsh (Admin)，只改所需字段，保留快捷键、其他配置、字号、配色及背景效果。普通项用 Scoop current 的 pwsh.exe，defaultProfile 指向普通项。仅管理员项设置 elevate 为 true。

可选示例为 `"font": {"face": "JetBrainsMono Nerd Font"}, "opacity": 80`，即 80% 不透明、20% 透明，未显式打开亚克力效果。部分系统枚举到的字体族为 `JetBrainsMono NF`。新机以安装后实际可选字体名为准。VS Code 集成终端单独设置 `terminal.integrated.fontFamily`，不继承 Windows Terminal 的透明度。macOS 选用 pwsh 时复用主题，在终端应用的配置描述文件中单独设置字体和背景不透明度，跳过 Windows 注册表。

按需将下面选项合并到交互式 PowerShell 的 $PROFILE.CurrentUserCurrentHost。已有初始化时只更新对应行，环境变量补齐放在交互判断外。先检查 `Get-Module -ListAvailable posh-git,PSReadLine,CompletionPredictor`，避免重复加载。主题使用本机可信文件或默认主题。共享屏幕时注意历史命令预测可能展示敏感内容。

```powershell
if ($Host.Name -eq 'ConsoleHost' -and ![Console]::IsInputRedirected -and
    ![Console]::IsOutputRedirected -and [Environment]::GetCommandLineArgs() -notcontains '-NonInteractive') {
  Import-Module posh-git
  Import-Module PSReadLine
  Import-Module CompletionPredictor
  Set-PSReadLineOption -PredictionSource HistoryAndPlugin -PredictionViewStyle ListView
  Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
  Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
  Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
  $theme = Join-Path (Split-Path $PROFILE.CurrentUserCurrentHost) 'pwsh.omp.json'
  if ((Get-Command oh-my-posh -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath $theme)) {
    oh-my-posh init pwsh --config $theme | Invoke-Expression
  }
}
```

新开普通与管理员窗口核对图标无方框、中文可读、透明度一致，检查 Git 路径和失败状态。用 `pwsh -NonInteractive -Command "Write-Output ok"` 确认无提示符与预测报错。需要右键启动时按[菜单安装与回退](windows-shell-verbs.md)执行。

macOS 默认使用 zsh，字体按需 `brew install --cask font-jetbrains-mono-nerd-font`。原生依赖先检查 `xcode-select -p`。Windows 使用 Visual Studio Installer 核实 Build Tools 的 C++ 工具和 Windows SDK，在 Developer PowerShell 检查 cl 和 link。Rust 同时出现 Scoop rust 与 rustup 时比较 `Get-Command rustc,cargo,rustfmt -All` 和 `rustup which rustc`，优先 rustup 管理的工具链。保留用户未要求移除的独立 SDK。

## 容器、集群和编辑器

[Docker Desktop、Zot 与 K3s/OKD](local-clusters.md)统一维护安装、存储、切换和验证步骤。Docker Desktop 已提供的 Compose、Buildx 和 kubectl 优先复用。仅需要独立 BuildKit 时装 `scoop install main/buildkit` 或 `brew install buildkit`。用 `buildctl --version` 核对客户端，实际构建另核对授权的 daemon 地址和缓存位置。Docker Desktop 的镜像列表无法说明独立 BuildKit 缓存状态。

VS Code Kubernetes 扩展优先从 PATH 找工具。存在冲突时配置 vscode-kubernetes.helm-path-windows、vscode-kubernetes.kubectl-path-windows，macOS 对应后缀为 -mac。先核对 `helm version --short` 为 v4 和 `kubectl version --client`。不要为了编辑清单改变默认集群。

Helm LS 扩展自行查找或下载 helm_ls。缺少时查扩展输出和 globalStorage/helm-ls.helm-ls，离线环境才指定 helm-ls.path。YAML 服务另用 `helm-ls.yamlls.path` 指向 yaml-language-server。缺失时在当前 nvm Node 下执行 `npm install --global yaml-language-server`，切换后复核入口。用模板补全和 values 校验分别验收。

## 数据库与远程传输

| 用途 | Windows | macOS | 配置与验收 |
| --- | --- | --- | --- |
| SQL 图形客户端 | `scoop install extras/dbeaver` | `brew install --cask dbeaver-community` | 工作区放持久目录，按数据库选驱动。核对时区、TLS、只读连接和环境标识 |
| MongoDB 图形客户端 | `scoop install extras/mongodb-compass` | `brew install --cask mongodb-compass` | 按目标填写认证库、TLS 和副本集，使用系统凭据存储 |
| 变更集开发 | `scoop install main/liquibase` | `brew install liquibase` | 用 `liquibase --version` 查版本和 JVM。项目锁定的 JAR、驱动和运行入口优先。安装验证不执行 update |
| SSH、SFTP | 优先系统 OpenSSH。图形传输可选 `scoop install extras/winscp` 或 `scoop install extras/filezilla`，确需 PuTTY 时用 `scoop install extras/putty` | 系统 ssh、scp、sftp | `ssh -V` 核对来源。按主机别名配置用户和密钥路径，首次连接核验主机指纹 |

仅在授权测试库验证连接。工作区、私钥、连接串、代理、历史记录和客户端配置库不随 Skill 分发。图形客户端按需安装，不改动项目交付清单。

远程桌面见 [RustDesk](rustdesk.md)。主控端设置打开会话时的缩放方式；Windows 被控端按当前物理网段选择直连或中继。

## 应用数据与缓存

### 迁移顺序与 CC Switch

1. 先盘点桌面端、CLI、后台代理、同步器和数据库写入。完全退出相关应用再切换。正在使用 Codex 时只准备离线步骤。不要强停服务或在线复制活动 SQLite 主库后直接切换。
2. 单列应用根目录下的 skills 和 CC Switch 管理的其他路径。保留原目录、链接类型、数量和目标，不复制其中的文件，不遍历或重建单个链接。Windows 可用 `Get-ChildItem -LiteralPath $skills -Force | Group-Object LinkType` 盘点。按子目录迁移时跳过 skills。所有 Agent 的技能由 cc-switch 管理。若切换配置根会改变技能发现路径，保留原根，仅迁移独立数据子目录。不要把仍在使用的原目录当备份删除。
3. 优先直接调整有依据的配置文件、环境变量或官方 CLI，只有这些方式无法完成时再用电脑控制修改界面设置。无法配置时只联接已核实的普通数据目录。目标文件系统须支持所需的 ACL 和链接。先建立受保护的空目录，避免继承共享盘宽权限。按相对路径核对文件数、SHA-256、嵌套链接属性及访问控制。Windows 同时保留 SQLite 的 WAL 和 SHM 文件。哈希、锁或权限检查失败时停止切换。
4. 保留原件，回读联接和持久变量。重新启动后核对历史会话可打开、账号仍登录、插件与配置正常、新记录写入目标。未通过应用验收前不删除回退副本。回退时先停写、保存新增内容，核实目标后仅解除本次创建的联接，恢复原目录和变量。

已有联接改为直配时，先确认变量对应的是同一层目录，核对主进程、插件、启动器和旧索引中的绝对路径。将变量指向实体目录，用继承新设置的进程检查读取位置。确认旧入口无依赖后仅移除指向已核实目标的链接本身，复测历史记录与新增文件，失败时恢复原入口。不要用全局配置根替代单个数据目录。Windows 用户变量和 macOS shell 配置均需另查桌面启动环境。

这些应用仅在用户指定时处理。优先检查当前版本提供的存储位置设置。可配置的持久数据优先使用 DEV_DATA_ROOT 下的独立子目录，备份用 DEV_BACKUP_ROOT，普通下载缓存用 DEV_CACHE_ROOT。退出应用后再迁移，保留原权限，验证重启后的读写。未确认支持的路径不要直接改内部文件。

| 应用 | 核对范围 |
| --- | --- |
| Codex | CODEX_HOME 管理本地状态。单独核对桌面应用包的 LocalCache、用户 .cache/codex-runtimes、会话修复备份和项目工作目录。UV_CACHE_DIR 只约束继承并采用该设置的 uv 进程。检查实际新增文件，不由全局变量推断桌面缓存已迁移 |
| Claude | CLAUDE_CONFIG_DIR 用于 Claude Code。桌面 Claude-3p 的 Cowork 文件夹、会话、虚拟机与应用数据分别核对 |
| WorkBuddy | 无明确配置入口时保留 .workbuddy 根、设置、密钥和 skills。对 sessions、projects、plugins、storage 等实际存在的子目录逐项迁移并在原位联接。不要合并其他账号、.workbuddy-ai 或 .workbuddy-key-fallback |
| VS Code Chat | 从实际进程的 --user-data-dir 定位 User。Scoop 便携安装解析 data 联接到 persist，macOS 常见于 ~/Library/Application Support/Code/User。退出 Code 和 Copilot 后逐工作区处理 workspaceStorage/<id>/chatSessions 和 chatEditingSessions，另查 globalStorage 下 emptyWindowChatSessions、github.copilot-chat 和用户目录 .copilot/session-state。保留工作区索引。新工作区需要重新盘点 |
| Oh My Pi | 支持 PI_NATIVES_DIR 时直接指向 DEV_CACHE_ROOT/omp/natives，保留版本子目录。19.8.6 的 PI_CODING_AGENT_SESSION_DIR 相当于指定 --session-dir，会覆盖默认项目会话目录，按项目分区时不要全局设置。保留 cc-switch 分发的 .omp/agent 根，分别检查 sessions、terminal-sessions、predict 和 cache，执行 omp --version 与 omp config path 并复查旧路径 |
| DSH NEXT | 核对 DSH_HOME 和各 profile。保留原根、密钥和 profiles。检查 sessions、attachments、storages。Windows 实测 electron-user-data 和 recovery 必须在 .dsh 下保留实体目录，联接会触发 Expected a real directory。启动后打开原会话，并检查本次启动的 desktop-next.log，主窗口出现仍可能有恢复目录错误。单独核对 .dsh/cache 的附件和连接器缓存，旧版 dsh-desktop 目录避免合并。区分桌面进程与后台 cua-mcp，涉及共享写入时全部停写。迁移无需调用 DSH 电脑控制 |
| Antigravity | 分开盘点桌面用户数据及 ~/.gemini/antigravity 下 conversations、brain、media_cas、annotations、sidecar_data、plugin_data。保留根级索引和登录信息，排除 builtin、技能和市场缓存。退出桌面、CLI 和语言服务后切换 |
| 钉钉 | Windows 可只读核对应用设置与 Roaming/DingTalk/redirectAppData.dat 指向的路径。另查升级、日志、崩溃转储和下载目录 |
| ima | 分开检查下载与导出目录、User Data 和本地数据库。只迁移已确认可再生的缓存，保留用户资料根和扩展 |
| JetBrains | 区分缓存、LocalHistory、Toolbox、插件和 Roaming 设置。清理前核查本地历史、重解析点和运行进程 |

### 日常 Chrome 远程调试

1. Windows 和 macOS 都在日常使用的 Chrome 窗口中新建标签页，在地址栏打开 `chrome://inspect/#remote-debugging`。先区分日常配置、便携版和 Chrome for Testing，避免连到独立测试实例。
2. 勾选「允许远程调试」（Allow remote debugging for this browser instance）。若已显示 Server running at，核对监听地址和所属进程，避免重复点击关掉开关。只使用本机回环地址，不把调试端口写入快捷方式或转发到网络。
3. 调试客户端可操作已登录标签页。仅在已确认授权的本机工具发起连接时，在 Chrome 弹窗中选择「允许访问」。来源不明时拒绝。需要操作界面时仅使用获准的电脑控制工具，保留 Chrome 的授权机制。
4. 仅验证连通性时，对当前实例做一次 WebSocket 握手后立即断开，无需读取其他标签页或登录数据。没有看到弹窗时以实际连接结果为准。核验连接关闭，保留日常窗口，不记录调试端点。以后连接若再弹窗，重新核对来源。不再使用时在同一页取消勾选。

### 配置方式速查

按具体数据类型选择入口。优先沿用包管理器、受支持的变量、配置文件或 CLI，其次用应用设置，缺少独立入口时使用链接。下表依据 Windows 实测整理，换机时重新发现版本、账号和真实路径。缓存、数据和备份分别以 `DEV_CACHE_ROOT`、`DEV_DATA_ROOT`、`DEV_BACKUP_ROOT` 为根，单项可覆盖。macOS 路径见 [macOS 指南](macos.md)。

| 范围 | 配置方式与检查重点 |
| --- | --- |
| Go、Rust、Python | 用 `go env` 检查 GOPATH、GOCACHE、GOTMPDIR、GOMODCACHE。rustup 的两个 Home 和 uv 缓存、托管解释器沿用 Scoop persist。UV_PYTHON 指向 Scoop Python current。详见 [Windows](windows.md) |
| Node、Java、编辑器 | nvm 管 Node，Corepack 按项目选择 pnpm 和 Yarn，分别核验各缓存。Maven settings.xml 的 localRepository 用 `${env.DEV_CACHE_ROOT}/mvn`，公共镜像与 私有仓库按仓库 ID 分流。VS Code Java 服务用扩展内置运行时，项目用 JAVA_HOME。见 [Node](node.md) 和 [编辑器](editor.md) |
| Docker、WSL、集群 | Docker 磁盘位置、WSL 的 swapFile 和发行版存储分别核实。集群按 [本地集群手册](local-clusters.md) 指定根，避免联接活动虚拟磁盘 |
| Codex、Claude | 保留 Codex 当前主目录时按会话、附件、归档、修复备份分项联接。桌面包 uv 和运行时另查。Claude Code 用 CLAUDE_CONFIG_DIR、CLAUDE_CODE_TMPDIR，Claude-3p 桌面数据单独核验联接 |
| WorkBuddy、Antigravity、VS Code Chat | WorkBuddy 按子目录联接。Antigravity 桌面和会话分开处理。VS Code 检查每个工作区、空窗口和 Copilot 会话入口。跳过 CC Switch 技能 |
| Oh My Pi、DSH NEXT | PI_NATIVES_DIR 配原生依赖，按项目保留会话路径并联接。DSH 的 sessions、attachments、storages、cache 和主运行时 dependencies 可分项联接。保留下文列出的实体目录例外 |
| Chrome、ima、钉钉 | 独立核查每个用户配置的 Cache 和 Code Cache。已有重定向的钉钉升级包随数据根走，另查 Local 网页缓存。三者均观察到联接目标新增写入 |
| 微信、企业微信 | 微信按账号区分 multitab 和 webview。两类缓存分别核实写入。企业微信文件和录制用客户端设置，upgrade 单独联接 |

### 缓存与历史目录复核

1. 先核对官方设置、配置文件、当前用户与子进程变量、实际写入目录。只有缺少独立配置入口时才对已停写的具体子目录做联接。保留 CC Switch 管理的技能。缓存、数据、备份分别使用 DEV_CACHE_ROOT、DEV_DATA_ROOT、DEV_BACKUP_ROOT，允许单项覆盖。检查目标盘权限，私有子目录限制为当前用户、SYSTEM 和管理员，避免继承其他用户的写权限。
2. Codex 桌面包和 Scoop 可能各有 uv 缓存。先用 `uv cache dir` 记录默认值，按已安装包定位 LocalCache/Local/uv/cache。仅当用户要求清理且有可回收内容时，确认 CACHEDIR.TAG、实体路径、锁和引用后用 `uv cache prune --cache-dir "$isolatedCache" --offline`，再核对默认值。不要全局覆盖 Scoop 设置。按 selected-framework、Get-AppxPackage、签名和占用确认旧 MSIX。保留当前运行时、插件、索引与用户数据库。
3. 对 Documents/Codex 中长期未写入、无活动项目引用的日期目录逐项核验。可归档至 DEV_BACKUP_ROOT/codex/workspaces/日期，原路径保留联接。避免整体迁移仍有任务写入的工作区。旧 dsh-desktop/harness 内有 profiles、会话、存储及链接，单独审计，禁止直接并入 DSH NEXT。
4. 钉钉的 redirectAppData.dat 不一定覆盖 Local 下的 DingTalk_*/Default。ima 另查 ima.copilot/User Data/Default。完全退出后按实际目录分别处理 Cache 和 Code Cache，目标可用 DEV_CACHE_ROOT 下的 dingding/web 和 ima。保留 Service Worker、IndexedDB、登录库、插件、会话和 Local Storage。启动后复查联接及目标盘新写入，未发生写入时不能认定已生效。浏览器先核实磁盘缓存设置和组织策略，避免重定位整个用户配置。企业微信 upgrade 可能含完整程序，按安装位置、版本、差异、更新状态与引用判断。
5. Windows 的 WSL 交换文件可在用户目录 .wslconfig 的现有 [wsl2] 段设置 swapFile。先备份并保留网络等设置，使用本机缓存根下的 wsl/swap.vhdx，写入绝对路径并将每个反斜杠转义为两个。待 WSL 完全停止再启动后验证新文件。不得为清理中断 Docker 或其他发行版，旧 VHDX 只有确认未挂载且无引用才可处理。
6. 切换前后分别比对相对路径、长度、SHA-256 与链接，复核原入口读写和实际应用状态。区分复制成功、应用已使用、登录与历史已验证、旧副本已删除四项结果。被拒绝或未验证的副本保留并报告路径，不计作已释放空间。

**Chrome 缓存**。Windows 优先检查 `DiskCacheDir` 和现有组织策略。无权设置时保留策略，正常退出日常 Chrome 并核对进程路径和用户目录。只将实际配置目录（如 `User Data/Default`）内的 `Cache`、`Code Cache` 分别联接到 `DEV_CACHE_ROOT/chrome` 下的对应子目录，多配置需分开存放。保留扩展、Cookie 和会话。用原程序恢复会话（可用 `--restore-last-session`），核对扩展数量、标签恢复和两个目标的新写入。独立指定 `--user-data-dir` 的测试实例不参与。

**DSH NEXT**。`DSH_DESKTOP_NEXT_HOME` 用于整个桌面主目录。只迁移运行时依赖时，从「应用 → 退出」停止桌面端，区分托盘与独立的 `cua-mcp` 进程。可单独联接 `dsh-runtimes/dsh-next-primary-runtime/dependencies`。保留 `profiles/desktop/node_modules` 实体目录，2.0.29-next 实测跨盘联接使 dsh-remote 和 univer 无法解析依赖。重启后在 `~/.dsh/logs/desktop-next.log` 从最近一次 `run.start` 核对 `plugins.summary`、`renderer.ready` 和历史会话。对比迁移前后的 active、enabled、failed、notLoaded、pending，异常时恢复原目录。

**WSL 换盘验证**。获准中断后，先用 `docker ps` 和 `wsl -l -v` 记录运行状态、容器与端口。执行 `docker desktop stop`、`wsl --shutdown`，复查发行版均已停止。按原状态恢复 Docker Desktop 和发行版，用 `wsl -d <发行版> -- cat /proc/swaps` 比对容量和目标盘新文件，再核对容器与端口。处理旧文件前核实 VHDX 与 Linux swap 签名、无配置引用且可独占打开，禁止按文件名批量删除。

**钉钉升级包与文档**。先在头像 → 设置中核对存储位置，再对照 `%APPDATA%/DingTalk/redirectAppData.dat`、运行参数和目录新写入。应用数据根可能同时存放聊天数据和升级包。单独核对 `DingTalkUpdate_v4_*` 下 `upgrade_manifest.json` 的 `from_version`、`to_version` 与安装目录 `main/current`、`main/current_new` 的可执行文件版本。保留当前版本、回退版本、在途升级、引用不明或包含链接的目录。钉钉文档可能另用 `%APPDATA%/dd-doc`，不要将 Service Worker、离线文档或同步目录作为普通缓存删除。

**微信与企业微信**。先核对系统文档目录中的 `xwechat_files` 和 `WXWork`，与 Roaming 下的组件和升级缓存分开判断。微信 `Tencent/xwechat/radium/web/profiles` 内各配置的 Cache 分开处理，目标按配置隔离，多账号不能合并。保留小程序用户数据、XPlugin、登录库。

1. 逐个枚举 profiles 的直接子目录，仅检查其 Cache。按完整配置名在本机匹配迁移记录、入口和同级 Cache.before-dev-move。新目标使用 DEV_CACHE_ROOT/wechat/匿名配置编号/类型/Cache，编号映射只在本机受限保存。已有目标即使只有类型名，也先核实唯一归属和最终路径，禁止其他配置复用。报告只列匿名编号和类型。
2. 记录切换时间和目标文件基线。分别在对应客户端功能自然使用后比较新增或变化的文件，排除复制和探针写入。空目录、最近访问时间、链接可达都不足以证明写入。
3. 按[副本清理条件](#验证后清理迁移副本)逐项处理。即使哈希全部相同，未发生应用写入仍保留副本。已写入但有差异时保留差异项及其依赖，无法确认独立性时保留整份。

企业微信优先在头像 → 设置中检查可调整范围，遇设备验证由用户扫码。不能依据安装版本相同就删除 `Tencent/WXWork/upgrade`，其中可能有独立的升级清单和补丁工具。若无独立路径选项，确认程序及更新器停止后完整保留目录结构和权限，逐文件校验。重启能打开客户端与实际升级成功分开验收。

### 配置和复核

切换 CLAUDE_CONFIG_DIR 时检查 settings.json 和 config.json，查明 cc-switch 管理的写入源。新目录缺少 settings.json 时优先对齐受管位置，避免复制后长期分叉。分别在新旧目录执行 claude auth status，只比较登录布尔值和认证方式，不输出凭据。桌面 Gateway、CLI 认证和实际模型访问分别核实。Claude Code 用 CLAUDE_CODE_TMPDIR 指向 DEV_CACHE_ROOT 下独立的 claude 目录，另核对用户主目录的 .claude.json 和新配置根下的配置读取位置。桌面端单独检查 Claude-3p 中的 Cowork 数据、虚拟磁盘和文件夹权限。Codex 迁移前检查 MCP 等子进程是否另设 CODEX_HOME，确保旧绝对路径仍指向同一份数据。单独修改 sqlite_home 或 log_dir 前核实原路径，避免生成空数据库或意外开启明文日志。

先按 [Windows](windows.md) 或 [macOS](macos.md) 核定 DEV_DATA_ROOT、DEV_BACKUP_ROOT 和 DEV_CACHE_ROOT。变量只提供路径，设置后不会自动搬迁。已有数据先完全退出相关应用和后台服务，另开独立终端复制并核对权限、配置和历史。先以进程级变量试运行一个客户端，核实原有登录、历史和新写入均正常，再持久化。不要在活动的 Codex 进程中搬迁自身数据。以下示例限命令行客户端，按需选择其中一项。

```powershell
if (!$env:DEV_DATA_ROOT) { throw '请先配置应用数据根' }
$key = 'CODEX_HOME'  # Claude Code 改为 CLAUDE_CONFIG_DIR
$leaf = @{CODEX_HOME='codex'; CLAUDE_CONFIG_DIR='claude-code'}[$key]
$target = Join-Path $env:DEV_DATA_ROOT $leaf
if (!(Test-Path -LiteralPath $target -PathType Container)) { throw '先准备并核验目标目录' }
Set-Item -Path "Env:$key" -Value $target
# 另行完成客户端试运行后才执行下一行
# [Environment]::SetEnvironmentVariable($key,$target,'User')
```

macOS 按需选择一行，验证后再加入个人 shell 配置。Dock 启动的应用另查实际数据路径。

```sh
export CODEX_HOME="${DEV_DATA_ROOT:?}/codex"
export CLAUDE_CONFIG_DIR="${DEV_DATA_ROOT:?}/claude-code"
```

- **Codex** 自建会话修复备份可归档到 DEV_BACKUP_ROOT/codex，先核对生成脚本是否仍向旧位置写入。Windows 单独检查 `%LOCALAPPDATA%\Packages\OpenAI.Codex_*\LocalCache\Local\uv\cache`，与 `uv cache dir` 对照。仅发现旧文件时无法断定仍在写入。不要删除活动环境或直接迁移应用包目录。
- **钉钉** 先读重定向文件并检查新写入。Windows 9.0.18 实测「存储空间」提供占用统计和清理，「软件更新」提供版本检测和自动升级，在这些页面、通用及高级中未见单独的补丁路径。已有数据目录即使名为 cache 也不得批量清空。只处理已核准的过期补丁，移入回收站后复查保留版本，空间统计区分移出目录和实际释放。
- **企业微信** Windows 5.0.16 实测「设置 → 存储管理 → 文档 / 文件管理」可分别修改文档、文件和通话录制位置，未见升级暂存位置。将 `%APPDATA%/Tencent/WXWork/upgrade` 联接到 `DEV_CACHE_ROOT/wxwork/upgrade`，不联接整个 WXWork。登录后曾观察到源目录文件降为零。若源已改变，隔离旧暂存副本，按最新源重新复制，保留空目录结构，禁止恢复过期升级包。

  确认客户端和升级器停写，目标卷固定在线且权限受限。核对源与目标后在原盘重命名源目录供回退，用 `New-Item -ItemType Junction -Path $source -Target $destination` 建立入口。失败时确认原路径未被重建再还原。核对 LinkType、Target，用唯一临时文件从两端分别写入并从另一端读取，清除探针。下一次真实升级后检查联接是否被替换、目标新写入和客户端版本。仅双向读写通过时标记真实升级待验。
- **Claude 桌面版、ima** 优先通过已核实的配置项修改，缺少文件或命令入口时再通过界面调整 Cowork 文件夹或下载、导出位置。用新文件验证。未提供完整数据迁移入口时，不改写内部数据库，不将下载目录变化算成整个应用迁移。
- **回退** 恢复原用户变量或 shell 配置，保留试运行期间新增数据，重启客户端后确认实际路径。未设置过的变量应移除临时覆盖。

### 桌面端存储入口与验收

- WorkBuddy 5.13.2 在设置 → 通用 → 存储显示系统缓存目录，提供打开目录。默认工作空间可更改，仅影响新任务和分组。电脑数据迁移用于从其他电脑导入。用原账号、最近任务和目标 logs/main.log 新写入核验。
- Claude Windows 5.11492.2 在 Settings → Cowork → Cowork files → Change 修改产物和定时任务目录。System → Storage → Manage 可查看分类和打开文件夹。Claude Code → Worktree location 控制工作树。分别检查 Gateway 身份、历史项目、Claude-3p/config.json 写入和模型可用性。
- Oh My Pi 切换 PI_NATIVES_DIR 后，用继承新变量的进程验证 omp config path、omp --version 和目标下版本目录，确认旧 natives 未重新生成。保留按项目划分的 sessions。
- Codex 离线迁移应区分桌面窗口和后台写入进程。Codex++ 可在托盘继续运行并保留 codex app-server。列出阻塞进程名和 PID，等待正常退出，超时或取消时保留原数据。预检遇到占用须返回非零状态。仅迁移会话和缓存时，独立运行的 cc-switch 无需退出，托管配置及 skills 保持原位。
- Windows 离线脚本使用独立 PowerShell 7 和可用的 Python，记录进程占用、失败路径和退出码。预检通过仍需停写。按目录保留回退副本和独立日志，重跑跳过已核实的同目标联接。遇到复制安全描述符失败时先检查目标权限，仅在目标继承已限制到用户、管理员和系统且无特殊子项权限要求时复制数据、属性和时间。含技能的目录单独跳过并报告。macOS 使用对应客户端的实际配置目录和符号链接，逐项验证沙箱访问权限。

- Codex++ 重启后用进程父子关系与 Windows Restart Manager 核对两个 app-server 是否打开同一份 state SQLite 索引。检查新增会话文件在目标盘写入。索引路径可能带长路径前缀，普通 JSONL 缺失时同时匹配追加 .zst 的压缩文件。对照迁移前文件，区分新增、追加和已有缺失，勿直接改写索引。
- 重跑迁移时排除所有 .before-dev-move 回退目录，先确认已有联接指向预期目标，再决定是否等待停写。全部已迁移时无需退出应用。


### 验证后清理迁移副本

- 先按迁移日志逐项匹配原路径、联接目标与旧副本。确认目标可读，账号和历史数据符合迁移前状态。VS Code 打开原工作区聊天面板并解析会话 JSONL。Antigravity 打开历史记录，对会话库执行只读 quick_check。Oh My Pi 用 omp config path 确认配置根；原会话为空时如实记录。无需发消息验证。
- 清理前解析绝对路径，复查所有父目录，跳过链接、skills 及未知来源。仅删除已验证的相同内容，追加式日志须核实旧内容是新文件的完整前缀。数据库和 WAL、SHM 作为一组处理。发现唯一内容或文件被占用时保留并列出，禁止用通配符批量删除。部分清理后的目录不再是完整回滚副本。
- 清理后再次检查联接、当前写入和启动日志。分别报告已删文件的逻辑大小和实际可用空间，排除跨盘统计、稀疏文件和并发写入造成的误差。
