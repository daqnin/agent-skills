# Windows 安装和更新

从技能根目录用 PowerShell 7 预览。按需选择分类，示例仅配置缓存。用户指定位置填入 $overrides，例如以 DEV_CACHE_ROOT 为键传入绝对路径。已有分类可独立使用，缺少 DEV_ROOT 无需补写。只有新机需要推导路径时才选盘，单盘机器可明确指定已核准的目录。检查磁盘、权限、加密和可用空间。

```powershell
$selected = @('DEV_CACHE_ROOT')
$overrides = @{}
$defaults = @{DEV_ROOT='';DEV_CACHE_ROOT='cache';DEV_CLUSTER_ROOT='docker';DEV_DATA_ROOT='data';DEV_BACKUP_ROOT='backups'}
function Resolve-DevSetting([string]$name) {
  if ($overrides.ContainsKey($name)) {
    $path = $overrides[$name]
    if (!$path -or ![IO.Path]::IsPathFullyQualified($path) -or $path.Contains(';')) { throw "请检查覆盖位置 $name" }
    return $path
  }
  $userValue = [Environment]::GetEnvironmentVariable($name,'User')
  $current = [Environment]::GetEnvironmentVariable($name,'Process')
  if ($userValue -and $current -and $userValue -ne $current) { throw "请核实进程与用户配置差异 $name" }
  if ($userValue) { return $userValue }
  if ($current) { return $current }
  return [Environment]::GetEnvironmentVariable($name,'Machine')
}
$baseDir = Resolve-DevSetting DEV_ROOT
$dirs = @{}
foreach ($name in $selected) {
  if (!$defaults.ContainsKey($name)) { throw "未知分类 $name" }
  $value = Resolve-DevSetting $name
  if (!$value) {
    if (!$baseDir) {
      $disk = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' |
        Where-Object { $_.DeviceID -ne $env:SystemDrive } |
        Sort-Object FreeSpace -Descending | Select-Object -First 1
      if (!$disk) { throw '请指定可用的数据根目录' }
      $baseDir = Join-Path ($disk.DeviceID + '\') 'Dev'
    }
    $value = if ($name -eq 'DEV_ROOT') { $baseDir } else { [IO.Path]::Combine($baseDir,$defaults[$name]) }
  }
  if (![IO.Path]::IsPathFullyQualified($value) -or $value.Contains(';')) { throw "请检查目录 $name" }
  $dirs[$name] = [IO.Path]::GetFullPath($value)
}
$dirs
```

已有机器先查应用配置和联接，保留分散路径。确认迁移完成后只持久化选中的新配置。机器级或临时配置无需写入用户层时从 $selected 中移除并重新预览。

```powershell
foreach ($name in $dirs.Keys) {
  [Environment]::SetEnvironmentVariable($name,$dirs[$name],'User')
  Set-Item -Path "Env:$name" -Value $dirs[$name]
  if ([Environment]::GetEnvironmentVariable($name,'User') -ne $dirs[$name]) { throw "写入失败 $name" }
}
```

在普通用户 PowerShell 中工作。新机从 [Scoop 官方安装说明](https://scoop.sh/) 安装 Scoop，需要自定义安装位置时下载并审阅安装脚本，使用其 -ScoopDir 参数。已有 Scoop 用 `scoop prefix scoop` 定位。检查 scoop list 和 scoop bucket list。以下仅用于全新安装，路径可换，先审阅下载的脚本，确认后再运行最后一行。

```powershell
if (!$baseDir -or ![IO.Path]::IsPathFullyQualified($baseDir)) { throw '先选定 DEV_ROOT' }
$installer = Join-Path $env:TEMP 'scoop-install.ps1'
Invoke-WebRequest -Uri https://get.scoop.sh -OutFile $installer
Get-Content -LiteralPath $installer
& $installer -ScoopDir (Join-Path $baseDir 'tools\scoop')
```

## 指定根目录

新机按需选择语言。旧机先记录 go env GOENV 等实际路径，按[应用数据与缓存](operations.md#应用数据与缓存)停写、复制和校验，保留原 GOENV 文件及其中的项目设置。已有覆盖项和清单接管的变量从计划中排除。Java 按 [Maven 配置](editor.md#maven)设置，Rust 沿用 Scoop。

```powershell
$root = $env:DEV_CACHE_ROOT
if (!$root -or ![IO.Path]::IsPathFullyQualified($root) -or $root.Contains(';')) { throw '请指定绝对目录' }
$languages = @('Go')
$groups = @{
  Go = @{GOPATH='go'; GOCACHE='go\build'; GOMODCACHE='go\pkg\mod'; GOTMPDIR='go\tmp'; GOENV='go\config\env'}
  Node = @{NPM_CONFIG_CACHE='node\npm'; NODE_COMPILE_CACHE='node\compile'; YARN_CACHE_FOLDER='node\yarn'; COREPACK_HOME='node\corepack'}
  Python = @{PIP_CACHE_DIR='python\pip'; PYTHONUSERBASE='python\user'}
}
$vars = @{}
foreach ($language in $languages) {
  if (!$groups.ContainsKey($language)) { throw "未知语言 $language" }
  foreach ($entry in $groups[$language].GetEnumerator()) {
    if ($overrides.ContainsKey($entry.Key)) { $vars[$entry.Key] = Resolve-DevSetting $entry.Key }
    elseif (!(Resolve-DevSetting $entry.Key)) { $vars[$entry.Key] = Join-Path $root $entry.Value }
  }
}
$vars
```

沿用上节函数。核对预览后再写入，已配置的变量需迁移时逐项指定 $overrides 中的目标并在校验后单独切换。

```powershell
foreach ($key in $vars.Keys) {
  $v=$vars[$key]
  if (!$v -or ![IO.Path]::IsPathFullyQualified($v) -or $v.Contains(';')) { throw "请检查 $key" }
  $dir=if ($key -eq 'GOENV') { Split-Path $v -Parent } else { $v }
  [void][IO.Directory]::CreateDirectory($dir)
}
foreach ($key in $vars.Keys) {
  $v = $vars[$key]
  [Environment]::SetEnvironmentVariable($key,$v,'User')
  Set-Item -Path "Env:$key" -Value $v
}
```

## 安装 SDK 和工具

已有 bucket 跳过添加。先安装 Git，再添加缺失的 bucket。JDK 8 和 17 只在项目需要时安装。示例使用 JDK 21 和 Node 22。

```powershell
scoop install main/git
# Java
scoop bucket add java
scoop install java/temurin21-jdk main/maven
# Go
scoop install main/go
# Python
scoop install main/python main/uv
# Rust
scoop install main/rustup
rustup default stable
rustup component add rustfmt clippy
# Node
scoop install main/nvm
nvm install 22
nvm use 22
# 可选
scoop bucket add extras
scoop install extras/vscode main/helm
```

选 Node 时继续执行 [Corepack 配置](node.md)。用 nvm 随附的 npm。需要编译 MSVC 原生程序时检查 Visual Studio Build Tools 的 C++ 工作负载和 Windows SDK。gopls、goimports 优先复用 GOPATH/bin，缺失时用 VS Code 的 Go: Install/Update Tools 安装。新机按需安装 Helm YAML 服务 `npm install --global yaml-language-server`。切换 Node 后核对全局工具。

## 防止升级后缓存回到默认位置

逐项核对 scoop list 中已安装版本的 scoop-manifest.json 或 manifest.json、对应架构和当前 bucket 清单。检查 env_set、env_add_path、persist 和安装卸载脚本。比较进程、用户和机器变量及编辑器覆盖，避免照抄其他机器的路径。升级可能先清除旧变量再按新清单写入。不要在 Profile 中重复覆盖，也不要执行清单中的任意字符串。

- Scoop 版 uv 保留清单管理的 UV_CACHE_DIR、UV_PYTHON_INSTALL_DIR、UV_PYTHON_BIN_DIR、UV_TOOL_DIR 和 UV_TOOL_BIN_DIR。缓存及解释器实体目录位于 Scoop 根下 persist\uv\cache 和 persist\uv\python\versions。不要再为它们创建指向外部缓存的联接。只使用 Scoop Python 时在用户级设置 UV_PYTHON_PREFERENCE=only-system 和 UV_PYTHON_DOWNLOADS=never，核实 uv python find --offline 指向 Scoop。检查项目版本限制和 MCP 启动参数，验证 initialize、tools/list 后再移除旧解释器。将用户级 UV_PYTHON 设置为 Join-Path (scoop prefix python) python.exe，保留 current 路径。升级会跟随 Scoop 的 Python 版本变化。仅在项目需要时用下方独立虚拟环境。
- 保留清单声明的 CARGO_HOME、RUSTUP_HOME、NVM_HOME、GIT_INSTALL_ROOT、POSH_THEMES_PATH。需要统一 Rust 缓存时只处理 .cargo 下的 registry 和 git。Python 的 PATHEXT 属于共享列表，保留其他扩展。未被清单接管的 Go、pip、npm 和 Maven 缓存仍可单独配置。
- 多个 Temurin 包都可能写 JAVA_HOME。保留用户选定的默认 JDK，升级其他版本后核对 java、javac、mvn 和 VS Code。需要恢复时最后执行 scoop reset temurin21-jdk（按实际默认版本替换），在新终端复核 PATH 和 JAVA_HOME。不要设置 GOROOT。

从外部目录迁回时，先查进程、MCP、pyvenv.cfg、旧 %APPDATA%\uv\python 和短版本别名。复制到 persist 下的空暂存目录，跳过联接，比对文件和 SHA-256，再将已核实的入口换为实体目录。短版本别名指向新位置的完整版本。旧环境仍依赖的入口仅作兼容。确认清单与下列路径一致后，曾手动覆盖的用户安装可一次性恢复这两项。

```powershell
$base = Split-Path (Split-Path (Split-Path (scoop prefix uv)))
$paths = @{ UV_CACHE_DIR = "$base\persist\uv\cache"; UV_PYTHON_INSTALL_DIR = "$base\persist\uv\python\versions" }
foreach ($key in $paths.Keys) {
  $item = Get-Item -LiteralPath $paths[$key] -Force -ErrorAction Stop
  if (!$item.PSIsContainer -or $item.LinkType) { throw $item.FullName }
}
foreach ($key in $paths.Keys) {
  [Environment]::SetEnvironmentVariable($key, $paths[$key], 'User')
  Set-Item -Path "Env:$key" -Value $paths[$key]
}
uv cache dir
uv python dir
uv python list --only-installed --offline
```

验证旧项目解释器和依赖导入，核实旧进程退出后再清理已验证的外部副本。详见[升级验证](audit.md)。

## uv 默认解释器与项目例外

默认使用 Scoop 的 current 入口。UV_PYTHON 指向解释器文件，UV_PYTHON_INSTALL_DIR 仍由 Scoop 管理。

```powershell
$python = Join-Path (scoop prefix python) python.exe
if (!(Test-Path -LiteralPath $python -PathType Leaf)) { throw $python }
$policy = @{UV_PYTHON=$python; UV_PYTHON_PREFERENCE='only-system'; UV_PYTHON_DOWNLOADS='never'}
foreach ($key in $policy.Keys) { Set-Item -Path "Env:$key" -Value $policy[$key] }
$selected = uv python find --offline
if ($LASTEXITCODE -or $selected -ne $python) { throw "Check uv interpreter $selected" }
uv run --offline --no-project python -IB -c "import sys; print(sys.executable, sys.version)"
if ($LASTEXITCODE) { throw 'Check Python startup' }
foreach ($key in $policy.Keys) {
  [Environment]::SetEnvironmentVariable($key, $policy[$key], 'User')
}
```

current 随升级切换，不能锁定 3.15。主次版本改变后比较项目 requires-python、pyvenv.cfg 的 home 和 version_info，复测依赖导入与 [MCP 握手](audit.md#项目-mcp-与旧进程)。

仅在项目必须使用 3.12 时，在项目根执行下列命令。子进程临时允许 uv 下载所需基础解释器，保存在 uv 管理的版本目录，项目依赖放在 .venv-312。保留基础解释器直到环境停用。不要覆盖现有环境。

```powershell
pwsh -NoProfile -Command {
  if (Get-Item -LiteralPath .venv-312 -Force -ErrorAction SilentlyContinue) { throw 'Check existing .venv-312' }
  $env:UV_PYTHON = '3.12'
  $env:UV_PYTHON_PREFERENCE = 'only-managed'
  $env:UV_PYTHON_DOWNLOADS = 'automatic'
  uv venv --python 3.12 .venv-312
  exit $LASTEXITCODE
}
if ($LASTEXITCODE) { throw 'Check uv venv' }
& .\.venv-312\Scripts\python.exe -IB -c "import sys; assert sys.version_info[:2] == (3, 12); print(sys.base_prefix)"
if ($LASTEXITCODE) { throw 'Check project interpreter' }
uv python find --offline
```

在编辑器中选择该环境的 Scripts/python.exe。运行脚本直接调用该文件，安装依赖用 uv pip install --python .\.venv-312\Scripts\python.exe 指定目标并追加依赖参数，避免全局 UV_PYTHON 干扰。

## 升级与重复安装

Rust 只安装 rustup。用 Get-Command rustc,cargo -All 和 rustup which rustc 核对入口。确认没有依赖独立 rust 的应用且 rustup 工具链可用后，按授权执行 scoop uninstall rust、scoop cache rm rust。复查 cargo、rustfmt 和 Clippy，保留 persist/rustup。

旧父进程可能未继承用户变量。比较用户与进程值，优先重启启动器。必要时在 PowerShell CurrentUserAllHosts 配置中仅为缺失的 DEV_CACHE_ROOT、DEV_DATA_ROOT、DEV_BACKUP_ROOT 和 NODE_COMPILE_CACHE 读取用户变量，保留显式覆盖。将 PSReadLine、主题与补全初始化限制在交互控制台，变量补齐放在交互判断之前。先从加载配置的终端运行 `pwsh -NoProfile -Command { $env:DEV_DATA_ROOT; $env:DEV_BACKUP_ROOT; $env:DEV_CACHE_ROOT; $env:NODE_COMPILE_CACHE }` 验证继承，再检查启动器直接创建的无配置子进程。后者若缺失，需从已刷新环境完全重启启动器及其托盘进程。用新终端和 VS Code 扩展宿主日志分别验证。
