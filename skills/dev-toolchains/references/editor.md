# Maven 和 VS Code

## Maven

优先沿用用户 .m2/settings.xml 与安装目录 conf/settings.xml。先核实 DEV_CACHE_ROOT 已由命令行、编辑器与扩展宿主继承，再合并以下设置。变量未解析时停止构建，避免创建错误目录。只保留一份有效的 servers 认证配置，项目中不记录凭据。

```xml
<localRepository>${env.DEV_CACHE_ROOT}/mvn</localRepository>
```

复用现有仓库 ID、镜像、插件仓库、认证和快照策略。新机未指定镜像时保留 Maven 默认配置。引入私服时先核实组织策略，防止私有坐标发送到公共镜像。mirrorOf 按仓库 ID 匹配，不能按 groupId 路由。项目 Wrapper 另查实际加载的设置文件。

用无外部依赖的临时 POM 执行 mvn -o -X validate，只提取本地仓库、依赖及插件仓库顺序、构建结果。另行验证实际制品下载，离线通过不能证明认证可用。

## VS Code

用 Preferences: Open User Settings (JSON) 确认活动配置。Scoop 便携版优先检查 `(scoop prefix vscode)\data\user-data\User`，macOS 默认在 ~/Library/Application Support/Code/User。多 Profile 逐个确认。修改前备份，保留 JSONC 注释和无关设置。绝对路径仅写入本机配置，按需加入 settingsSync.ignoredSettings，不写入项目 .vscode。

## 按场景安装扩展

先用 `code --list-extensions --show-versions` 盘点。macOS 缺少 code 时从命令面板执行 Shell Command: Install 'code' command in PATH。指定 Profile 时给清单、安装和复查命令加同一 `--profile "名称"`。先确认 Profile 已存在。远程窗口另查扩展运行位置。

[扩展分组](../assets/extensions.json)保存直接选择的 ID。只选需要的组，按依赖补齐。可选 redhat.vscode-commons，用于 Red Hat 扩展公共设置，按需单独安装。先核对发布者和目标平台，市场中缺失或受限的扩展单列，避免随意替换。

| 组 | 使用方式 |
| --- | --- |
| base | 中文、Dracula、IDEA 键位、Git Graph、TODO Tree、Markdownlint。通过 Configure Display Language 选 zh-cn 后重启 |
| go、rust、python | 对应语言，Python 包含 Pylance、调试、环境管理与 autopep8。已有项目格式化器优先 |
| frontend、vue | JS/TS 用 ESLint 和 Prettier，Vue 项目叠加 vue。依赖由项目包管理器安装 |
| java、spring、javaExtras | Java 调试、测试、依赖、Maven、XML。Spring 在 java 上叠加。按需从 javaExtras 选 Java 反编译或 iBatisX。默认省略 Gradle 和通用反编译 |
| ops、kubernetes | YAML、Confetti、REST Client、容器。Kubernetes 在 ops 上叠加 Helm LS 与 Kubernetes 扩展 |
| powershell、make、quality | 按需启用 PowerShell、Makefile 或 Sonar。Makefile Tools 还需项目可用的 make，Sonar 不默认连接远端 |

在 Skill 根目录执行。PowerShell 7 示例只补缺失项，按需更换组名。

```powershell
$groups = Get-Content -Raw -LiteralPath ./assets/extensions.json | ConvertFrom-Json -AsHashtable
$selected = 'base','go','ops','kubernetes'
$installed = @(code --list-extensions)
if ($LASTEXITCODE) { throw '读取扩展失败' }
foreach ($group in $selected) {
  if (!$groups.Contains($group)) { throw "未知分组 $group" }
  foreach ($id in $groups[$group]) {
    if ($id -in $installed) { continue }
    code --install-extension $id
    if ($LASTEXITCODE) { throw "安装失败 $id" }
  }
}
```

macOS 已有 Node 时复用同一清单。未选 Node 可逐个执行 `code --install-extension 扩展ID`。

```sh
(
  ids=$(node -e 'const g=require("./assets/extensions.json"); for(const k of process.argv.slice(1)) for(const id of g[k]) console.log(id)' base go ops kubernetes) || exit 1
  installed=$(code --list-extensions) || exit 1
  printf '%s\n' "$ids" | while IFS= read -r id; do
    printf '%s\n' "$installed" | grep -Fxiq "$id" && continue
    code --install-extension "$id" || exit 1
  done
)
```

### Todo Tree 找不到 ripgrep

安装或恢复 `gruntfuggly.todo-tree` 后检查扫描结果。若启动时报 `Failed to find vscode-ripgrep`，先检查扩展所在环境的 `todo-tree.ripgrep.ripgrep`。报错中的 `todo-tree.ripgrep` 只是设置分组。自动发现正常时保留默认值。

Windows 优先复用独立安装的 ripgrep。用 `Get-Command rg -All` 核对来源，避免引用 VS Code 或 Codex 的版本目录。缺少独立安装且允许安装时执行 `scoop install ripgrep`。Scoop 用户用以下命令获取稳定路径并验证搜索：

```powershell
$rg = Join-Path (scoop prefix ripgrep) 'rg.exe'
& $rg --version
'// TODO check' | & $rg -n 'TODO|FIXME' -
$rg.Replace('\', '/')
```

将最后输出的绝对路径写入活动 Profile 用户设置的 `todo-tree.ripgrep.ripgrep`。回读后执行 `Developer: Reload Window`，确认启动不再报错，且 Todo Tree 能列出工作区中已知的 TODO。仅命令行测试通过时注明扩展尚未验证。

### 本地 Linux 配置语法

需要 AppArmor、Valkey/Sentinel 或 strongSwan 时，审阅[本地扩展清单](../assets/linux-conf-syntax/package.json)和三份语法文件。在命令面板执行 Developer: Install Extension from Location，选择包含该 package.json 的 linux-conf-syntax 目录，重载窗口。也可以先用 `code --extensionDevelopmentPath="扩展目录的绝对路径"` 临时验证。此扩展只提供语法高亮和行注释，换机时单独恢复。打开 apparmor-supervisor.conf、valkey.conf、sentinel.conf、swanctl.conf 核对语言模式。

### 设置与快捷键

按已选扩展从[用户设置示例](../assets/settings.example.json)逐键合并。保留用户已有保存、删除确认、Git 提交和同步行为。只在装好相应字体后启用 JetBrainsMono Nerd Font。Windows 可选合并[快捷键](../assets/keybindings.windows.json)，F4 在资源管理器定位文件，Alt+F1 在侧栏定位。先确认 Git diff 中的命令可用。IDEA 扩展自带 Windows Ctrl+Alt+L 和 macOS Cmd+Option+L，检查 Format Document 的提供器及冲突，保留 Ctrl+Shift+L 原行为。

- ESLint 自动定位工作目录，JS/TS、JSX/TSX、Vue 分别指定 Prettier。Rust 选 rust-analyzer，确认 rustfmt 来源。Python 和 Java 通过 Format Document With 选项目约定的提供器。
- YAML 用 Red Hat，两空格。Helm 模板关闭保存格式化。Confetti 只匹配特定 Nginx、systemd、MongoDB 和 PostgreSQL 路径，不能把全部 .conf 绑到同一语言。若 mongod.conf 需要 YAML 校验，检查实际语言模式。
- yaml.schemas 中 Kubernetes 只匹配清单目录。按当前工作区实际存在的 `charts/*/values.schema.json` 添加映射，例如 `"./charts/example/values.schema.json": "**/charts/example/values.yaml"`。避免把模板或 values 当 Kubernetes 资源校验。项目专属映射仅在对应工作区使用。
- 按[运维工具](operations.md)核对 PowerShell、Helm 4、kubectl 和 YAML 服务。路径型设置在本机解析，按需合并 settingsSync.ignoredSettings。跨机恢复后复查扩展状态、键位和设置冲突，不复制 globalStorage、认证或完整 Profile。

### SDK 路径

| 设置 | 本机取值 |
| --- | --- |
| java.jdt.ls.java.home | 优先使用插件内置运行时。redhat.java 1.59.0 要求语言服务 JDK 25+。项目可独立使用 JDK 21，避免用项目 JDK 覆盖语言服务 |
| java.configuration.runtimes | 数组项如 `{"name":"JavaSE-21","path":"JDK_HOME","default":true}`，按已安装版本加入 JavaSE-17 和 JavaSE-1.8，默认只设一个 |
| java.configuration.maven.userSettings、maven.settingsFile | 默认使用用户 .m2/settings.xml，仅在非标准位置时显式指定 |
| java.configuration.maven.globalSettings | 默认沿用 Maven 的 conf/settings.xml，覆盖前先检查 Wrapper |
| maven.executable.preferMavenWrapper | true，保留空的 maven.executable.path，项目有 Wrapper 时优先使用，其他项目从 PATH 找 mvn |
| maven.terminal.customEnv | `[{"environmentVariable":"JAVA_HOME","value":"JDK_HOME"}]`，并合并 terminal.integrated.env.windows 或 terminal.integrated.env.osx 的 JAVA_HOME |
| python.defaultInterpreterPath | 取 Scoop current 下 python.exe 或 brew --prefix python 下 bin/python3。已有项目用 Python: Select Interpreter 核实 .venv。3.12 例外选择 .venv-312 下的 Scripts/python.exe 或 bin/python，再比较集成终端的 sys.executable 和扩展运行结果 |
| go.alternateTools | go 用稳定 shim 或 brew 前缀下的 bin/go，gopls 指向实际存在的 GOPATH/bin 工具 |
| Rust、Node | 从扩展宿主可见的 PATH 解析 cargo、rustc、node 和 npm。不要固定具体 Node 版本目录 |
| vscode-kubernetes.helm-path-windows | 已使用 Kubernetes 扩展时指向 Scoop 的 helm.exe shim。macOS 检查 helm version --short |

## 编辑器验收

使用带运行时的平台版 redhat.java，默认留空 java.jdt.ls.java.home。升级前后核对用户、Profile、工作区和远程设置，不手删扩展内的 jre，也不为语言服务另装一套 JDK。仅缺少内置运行时的平台或 Universal 包才按插件要求配置外部 JDK。检查扩展清单的版本与要求，运行其 jre 下的 java -version；打开可信项目后从进程路径、命令行中的 JDT LS 标识和扩展日志确认语言服务使用的运行时。XML 和 SonarLint 也可能启动 Java，不能仅根据进程名判断。用 javac -version、mvn -version 和项目构建结果另验项目 JDK。

完全退出并重新启动 VS Code，在集成终端和外部新终端对比结果。使用 Java: Configure Java Runtime、Maven 视图和 Python 状态栏确认项目选择。可用测试项目执行 Maven validate、Go 测试和 Rust 检查。离线验证须预先具备依赖。输出只记录实际路径、版本和结果，避免打印完整调试日志。

按[逐项验收表](audit.md)复核。终端结果一致后仍需检查扩展实际选择的 SDK、工作区设置、Profile 和任务环境。只检查了 settings.json 时记录为配置核对，不能据此确认扩展已加载。

用一次性工作区打开 pom.xml 和各语言源文件，核查 exthost.log 激活与错误、语言服务进程、Python Environments 选择及 Maven 导入。仅列出插件无法证明激活成功。wx-chevalier.google-java-format 0.0.1 实测缺少 sax，默认复用 Red Hat Java 格式化。
