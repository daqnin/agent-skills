# 开发工具验收与残留检查

按所选语言执行。只读排查先查文件、链接、变量和命令来源。下文的版本探测可能触发 shim 下载或缓存写入，构建还会执行项目代码。严格只读时跳过这些操作，记录未验证项。仅在安装、迁移或用户要求验证时，对可信项目做运行测试。

## Windows 路径核对

下面的 PowerShell 7 示例对比用户持久值和当前进程，列出 Node、uv 的常见入口与目标。只选部分语言时裁剪变量和路径。没有安装 uv 时允许缺少对应入口。

```powershell
$keys = 'DEV_ROOT','DEV_CLUSTER_ROOT','DEV_DATA_ROOT','DEV_BACKUP_ROOT','PI_NATIVES_DIR',
        'DEV_CACHE_ROOT','NODE_COMPILE_CACHE','COREPACK_HOME','UV_CACHE_DIR',
        'UV_PYTHON','UV_PYTHON_PREFERENCE','UV_PYTHON_INSTALL_DIR','UV_PYTHON_DOWNLOADS','PIP_CACHE_DIR','PYTHONUSERBASE'
$values = foreach ($key in $keys) {
  [pscustomobject]@{Name=$key; User=[Environment]::GetEnvironmentVariable($key,'User')
    Process=[Environment]::GetEnvironmentVariable($key,'Process')}
}
$values | Format-Table -AutoSize -Wrap
$root = [Environment]::GetEnvironmentVariable('DEV_CACHE_ROOT','User')
if (!$root) { $root = $env:DEV_CACHE_ROOT }
if (!$root -or ![IO.Path]::IsPathFullyQualified($root)) { throw '请先核实缓存根目录' }
$paths = @(
  $root, "$root\node", "$root\python", "$root\node\compile", "$root\python\versions", "$root\python\uv"
  "$env:LOCALAPPDATA\Temp\node-compile-cache", "$env:TEMP\node-compile-cache"
  "$env:APPDATA\uv\python", "$root\node\compile.previous", "$root\python\previous"
  foreach ($key in 'NODE_COMPILE_CACHE','UV_CACHE_DIR','UV_PYTHON_INSTALL_DIR') {
    [Environment]::GetEnvironmentVariable($key,'User')
    [Environment]::GetEnvironmentVariable($key,'Process')
  }
)
$paths | Where-Object { $_ } | Sort-Object -Unique | ForEach-Object {
  try {
    $item = Get-Item -LiteralPath $_ -Force -ErrorAction Stop
    $item | Select-Object FullName,Attributes,LinkType,Target
  } catch [System.Management.Automation.ItemNotFoundException] {
    Write-Output ([pscustomobject]@{FullName=$_.TargetObject; Attributes='路径不存在'; LinkType=''; Target=''})
  } catch { Write-Warning $_.Exception.Message }
} | Format-Table FullName,Attributes,LinkType,Target -AutoSize -Wrap
```

变量不同先重启父进程和终端，再查机器级变量、PowerShell Profile 和 IDE 覆盖。对现存路径可用已安装的 Python 执行 `python -I -B -S -c "import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve(strict=True))" "待查路径"`，识别父目录联接和多级跳转。缺失、断链、访问被拒分别记录。Scoop 的 persist 路径以实际安装根和清单为准。

| 可能的入口 | 期望的实体位置，未标明时相对 DEV_CACHE_ROOT |
| --- | --- |
| NODE_COMPILE_CACHE、旧临时目录下的 node-compile-cache | node/compile |
| UV_PYTHON_INSTALL_DIR、Scoop persist/uv/python/versions、旧 %APPDATA%\uv\python | Scoop 根下 persist/uv/python/versions，其他安装方式可用 python/versions |
| UV_CACHE_DIR、Scoop persist/uv/cache | Scoop 根下 persist/uv/cache，其他安装方式可用 python/uv |
| CARGO_HOME 和旧 ~/.cargo 下的 registry、git | cargo/registry、cargo/git |
| 旧 ~/go、%LOCALAPPDATA%\go-build、%APPDATA%\go | go、go/build、go/config |

只检查已有入口，不为通过检查创建旧目录。Scoop 版 uv 的两个目录须为 persist 内实体目录，检查旧联接是否仍落到外部盘。逐项列出入口 → 直接目标 → 最终位置。普通目录没有 Target，仍要排除祖先目录重定向。

## macOS 路径核对

在登录 shell、交互 shell 和编辑器中分别检查。替换工具列表，已有目录用物理路径核对挂载卷。

```sh
type -a go cargo node npm corepack pnpm yarn python3 uv java mvn helm
for p in "$DEV_CACHE_ROOT" "$NODE_COMPILE_CACHE" "$UV_CACHE_DIR" "$UV_PYTHON_INSTALL_DIR"; do
  [ -n "$p" ] || continue
  ls -ld "$p"
  (cd -P "$p" && pwd -P && df -h .)
done
```

另查 ~/Library/Caches、~/.cache、~/.local/share/uv/python 及原来的 nvm、Cargo 和 Maven 路径。用 `du -shP` 核对普通目录，避免跟随符号链接。区分 Homebrew 前缀、Cellar 中的 SDK 和自定义缓存根。

## 逐项验收

Windows 用 `Get-Command -All` 加命令名，macOS 用 `type -a`。先记录来源和版本，再验证运行结果。命令在相应项目目录执行，离线依赖不足单列。记录测试前后目标和旧路径的文件变化，命中已有缓存时无需清空来制造写入。

| 组件 | 验证方法与通过条件 |
| --- | --- |
| Go | `go version`、`go env GOROOT GOPATH GOMODCACHE GOCACHE GOTMPDIR GOENV GOBIN`。SDK 来自所选管理器，逐项对照 [Windows](windows.md#指定根目录) 或 [macOS](macos.md#每台机器独立设置) 的路径配置。检查 gopls、goimports 的实际来源，执行可信包的 `go test -count=1 .`。检查旧 go-build、遥测目录及临时文件是否回流。 |
| Rust | `rustup show active-toolchain`、`rustup which rustc`、`cargo -V`、`rustup component list --installed`。确认 rustfmt、Clippy 和项目覆盖。在有锁文件的项目执行 `cargo check --offline --locked`。单列项目 target，保留 Cargo 配置和凭据。 |
| Java、Maven | `java -version`、`javac -version`、`mvn -version`，核对 JAVA_HOME 和实际 JDK。项目有 Wrapper 时也核对 Wrapper。运行 `mvn -o -X validate`，只提取 Using local repository 和构建结果，检查退出码。确认仓库为根下 mvn 或明确的项目覆盖，旧 ~/.m2/repository 中独有制品单列。 |
| Node、npm | `node -p process.execPath`、`npm config get prefix`、`npm config get cache`、`node -p "require('node:module').getCompileCacheDir?.()"`。检查实际版本目录、npm 缓存和编译缓存。返回 undefined 时查版本、禁用变量和目录权限。 |
| Corepack | 在无 package.json 的目录核对 `corepack --version`，比较 `corepack pnpm --version`、`corepack yarn --version` 与直接调用结果。进入指定 packageManager 的项目只验证对应工具，再退出核对默认版本。检查 `pnpm store path`、cacheDir、stateDir、COREPACK_HOME 和 Classic 的 `yarn cache dir`，现代 Yarn 查 `yarn config get cacheFolder`。切换 Node 后按 [Node 说明](node.md) 复核入口。 |
| Python | 按下一节分别验证系统解释器、项目解释器、pip 和 uv。 |
| Helm、VS Code | 选装时检查 `helm version --short` 的主版本为 4，确认编辑器指向同一入口。按[编辑器验收](editor.md)对比外部终端、集成终端与扩展实际选择。 |
| RustDesk | 按[所选角色](rustdesk.md)验收。主控端分别核对默认显示和已有设备覆盖；被控端分列服务、发现、切网刷新和内外网实测结果。 |

## Python 来源与旧版本

Windows 用 python，macOS 换成 python3。先在项目外退出虚拟环境，再分别检查项目的 .python-version、pyvenv.cfg、解释器路径和 VS Code 选择。

```sh
python -c "import sys; print(sys.executable, sys.version, sys.base_prefix)"
python -m pip --version
python -m pip cache dir
python -m site --user-base
uv cache dir
uv python dir
uv python list --only-installed --offline
uv python find --system --offline
```

- 用户选择由 Scoop 或 Homebrew 提供 Python 时，Windows 在变量建目录循环之外设置 `[Environment]::SetEnvironmentVariable('UV_PYTHON_DOWNLOADS','never','User')` 和 `$env:UV_PYTHON_DOWNLOADS='never'`。macOS 在个人 shell 配置中使用 `export UV_PYTHON_DOWNLOADS=never`。若只使用系统提供的解释器，同时设置 UV_PYTHON_PREFERENCE=only-system，Windows 写入用户变量，macOS 写入 shell 环境。仅禁用下载仍可能选中已安装的 uv 解释器。Scoop 用户按 [Windows 解释器配置](windows.md#uv-默认解释器与项目例外) 一次设置三个变量。用 uv python find --offline 核实最终路径。核对新终端中的值和实际 sys.executable。缺少项目指定版本时报告需求，避免擅自降级或切换。
- uv 列表可能包含其他项目、注册表记录和同一解释器的多个入口。按真实路径去重，核查进程、虚拟环境和版本别名。只在用户要求移除且范围明确时执行 `uv python uninstall --offline --install-dir "已核实的版本根" 完整版本号`。迁移备份单独核对，禁止按全局列表批量卸载。保留的 uv 版本直接运行对应完整版本目录的解释器做导入测试。配置 UV_PYTHON_PREFERENCE 后额外指定 --managed-python 可能产生参数冲突。
- 卸载后重跑清单、系统解释器、pip 和受影响项目检查。检查短版本别名是否断链。仅剩 .lock、.gitignore 或 .temp 时单独报告，不能据目录存在判断仍安装了 Python。
- 若旧版本重新出现，比较普通 python 和 uv 的选择，检查调用方是否显式指定版本。Windows 可用下列只读命令，不打印可能含密钥的完整参数。macOS 用活动监视器检查进程和父进程。父进程可能保留旧环境。先确认服务兼容的替代解释器，切换并验证重启后再卸载，避免删除在用版本。

```powershell
Get-Process -Name python,pythonw -ErrorAction SilentlyContinue | Select-Object Id,Path
Get-CimInstance Win32_Process -Filter "Name='uv.exe'" | ForEach-Object {
  [pscustomobject]@{
    Id=$_.ProcessId
    Parent=(Get-Process -Id $_.ParentProcessId -ErrorAction SilentlyContinue).ProcessName
    Version=[regex]::Match($_.CommandLine,'--python[= ]+[0-9.]+').Value
  }
}
```

### 项目 MCP 与旧进程

- 仅在存在 Python MCP 服务时，按实际宿主配置定位启动命令、脚本依赖和 requires-python。检查项目版本约束和 uv 选择结果。勿输出完整参数、环境变量或认证配置。
- 仅对可信的本地标准输入输出服务做握手。发送 JSON-RPC initialize，收到响应后发送 notifications/initialized 和 tools/list，检查所需工具后关闭输入，设置超时并检查退出码。无需调用远端工具。
- 分开核验原宿主和新进程。Codex 或 Codex++ 可能仍带旧参数。检查 uv cache dir 下 environments-*/server-*/pyvenv.cfg 的 home 和 version_info，结合进程启动时间与命令行复核。磁盘配置已更新不代表旧进程已切换。宿主未重启时只记录新进程验证结果。
- 分开核对 Scoop persist、旧缓存根的 python/uv 与 python/versions、%APPDATA%\uv\python 和桌面应用包缓存。短版本联接可能已断开或经过另一条联接指向新盘。即使 uv 已卸载旧版本，也要单独核算迁移副本。先退旧进程，再按下节处理。

## 项目缓存位置

1. 以 git rev-parse --show-toplevel 确认仓库根，分别检查根内和父目录的 .cache 是否存在、是否经由链接重定向。记录命令实际工作目录、参数和执行前后变化。不要为检查创建父目录缓存，也不要删除可能属于相邻项目的内容。
2. 检查启动脚本、包管理器和构建命令如何推导项目根与输出目录。对比工作目录切换、显式路径参数和默认路径，检查是否有跨项目写入。使用项目自带的路径测试；需要运行构建时先确认项目可信并隔离输出。

## 残留、清理和升级

1. 盘点旧路径、隐藏文件、临时目录和迁移备份（previous、*.previous、*.old*）。Windows 逐层枚举，遇到 ReparsePoint 记录入口并跳过整个子树。按真实目录去重，分列普通文件数、逻辑字节数及读取错误。联接下能看见的文件不能算成系统盘副本。
2. Node 编译缓存可再生，停止写入后按授权清理内容，保留仍被引用的目录。python/versions 可能含运行时。保留 nvm 代理和安全数据、工具配置、凭据、项目环境及未合并制品。备份经核对且用户授权后才删除。只解除已确认的失效链接，禁止沿链接递归删除。
3. 升级前后用相同项目复核版本、路径和测试。漂移时先查清单、persist、PATH、项目覆盖及进程继承。回退时保留新增数据，恢复原变量、配置和入口。未实际升级时只报告当前状态。
4. 交付按组件列出版本与来源、配置值、最终路径、运行结果、旧目录占用和处理状态。区分已通过、失败、未验证与不适用。清理后回读真实路径，受阻或未扫描的部分明确列出。Windows 实测与 macOS 静态检查分别记录。
