# 开发工具与目录选择

## 按语言选装

先确定安装根和缓存根，它们可以位于不同磁盘。例如 `$dev-toolchains Windows 只安装 Java 和 Node，Scoop 放 <安装目录>，缓存放 <缓存目录>`。只配置所选语言对应的变量、工具和验收项。未指定语言时按当前项目清单推断并说明，空目录且无法推断时询问。编辑器和 Helm 可独立选择。

| 语言 | 默认 SDK 和工具 | 选择 VS Code 时 |
| --- | --- | --- |
| Go | Go SDK、go test、gofmt、gopls、goimports | golang.go |
| Java | 目标 JDK、javac、Maven，优先项目 Wrapper | redhat.java、vscjava.vscode-maven |
| Rust | rustup、stable、rustc、Cargo、rustfmt、Clippy | rust-lang.rust-analyzer |
| Python | Python 3、pip、venv、uv | ms-python.python |
| JavaScript / TypeScript | nvm、Node、npm、[Corepack、pnpm 和 Yarn](node.md)，TypeScript 使用项目版本 | 内置 JS/TS 支持 |

Java 语言服务默认使用 Red Hat Java 扩展自带的运行时，保留其 jre 目录。项目 JDK 和 Maven 独立配置，见[编辑器验收](editor.md#编辑器验收)。

Go 工具缺失时运行 `go install golang.org/x/tools/gopls@latest` 和 `go install golang.org/x/tools/cmd/goimports@latest`，已有锁版则沿用。Rust 仅用 rustup，重复安装按 [Windows 升级检查](windows.md#升级与重复安装) 处理。安装后执行 `rustup component add rustfmt clippy`。Node 选装必须完成 Corepack 配置。

## 目录约定

新机可指定一次 DEV_ROOT。只有系统盘时显式选择可用目录，集群另查数据盘要求。Windows 默认选已确认可用、权限合适的非系统固定盘下的 Dev 目录，多个候选按可用空间选择。macOS 默认用 ~/Developer/dev-tools。优先级为用户本次指定的具体位置、已有工具或分类配置、统一根目录下的默认子目录。只修改总根时先列出旧位置和拟迁移目标，已存在的数据须完成迁移才能改入口。以下变量是 Skill 的约定，需映射到各工具的实际设置。

| 分类 | 新机默认位置 | 单独指定方式 |
| --- | --- | --- |
| 工具 | DEV_ROOT/tools/scoop、tools/nvm | ScoopDir、NVM_DIR。Windows nvm 遵循 Scoop persist，Homebrew 保留原生前缀 |
| 缓存与依赖 | DEV_ROOT/cache | DEV_CACHE_ROOT。其下使用 go/{bin,build,pkg/mod,tmp,config}、cargo/{registry,git}、node/{npm,nvm,yarn,corepack,compile,pnpm-cache,pnpm-state}、pnpm、python/{pip,user} 和 mvn。非 Scoop 版 uv 可用 python/{uv,versions} |
| 集群 | DEV_ROOT/docker | DEV_CLUSTER_ROOT。其下按 docker-desktop、wsl、registry、k3s、crc/{bin,cache,machines,sockets,storage,downloads} 分开 |
| 本地应用数据 | DEV_ROOT/data/应用名 | DEV_DATA_ROOT 或应用自身的目录设置，见[应用边界](operations.md#应用数据与缓存) |
| 归档和迁移备份 | DEV_ROOT/backups/工具名/日期 | DEV_BACKUP_ROOT。限制访问权限，记录原位置、恢复方式和保留要求 |

区分用户缓存与项目缓存。排查仓库同级出现 .cache 时按[项目缓存位置](audit.md#项目缓存位置)核对启动目录和路径参数。

仅为选中的组件创建目录。缓存根也可能包含工具和配置，禁止整体清理。集群磁盘、应用数据、项目工作区、密钥与备份不得落在可清理的项目缓存内。工具只能使用系统位置时记录例外。迁移本地目录前先验证目标卷始终在线且权限不宽于原目录。

迁移后检查旧路径的实际占用，统计时跳过联接和符号链接，另查它们的最终目标。分别核验 Node 编译缓存与包缓存、uv 管理的解释器与下载缓存。保留 nvm 的入口和安全数据库。明确报告仍在系统盘的真实文件、用途和未验证项。
