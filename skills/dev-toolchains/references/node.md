# Node.js 与包管理器

Scoop 或 Homebrew 安装 nvm。nvm 管理 Node 和随附的 npm。Corepack 在当前 Node 版本内生成 pnpm、pnpx、yarn、yarnpkg 入口。默认不另装独立 Node、npm、pnpm 或 Yarn。

## 安装位置与版本

- Windows 由 Scoop 的 nvm 清单设置版本库，用 `nvm root`（若当前版本支持）和 `node -p process.execPath` 检查。新机指定 Scoop 根后，版本一般位于该根下的 persist/nvm/nodejs。不要改写 .nodejs 代理。Get-Command 可能返回用户目录中的代理，用 node -p process.execPath 确认实际版本位置。pnpm store path 在指定目录后追加 v11 等版本子目录属于正常情况。
- macOS 在第一次加载 nvm.sh 前指定 `export NVM_DIR="${NVM_DIR:-${DEV_ROOT:?}/tools/nvm}"` 或其他持久目录。已有安装先保留原路径。
- 先按平台文档设置 COREPACK_HOME 为根目录下的 node/corepack，保存下载的管理器版本。npm 的全局 prefix 沿用 nvm。不要用 npm prefix 改变依赖缓存。
- 切换 Node 后先查 `node -v`、`npm -v`、`corepack --version` 和命令来源。Node 22 官方发行版通常已带 Corepack，Node 25 起不保证随附。只有缺失时才用当前 npm 执行 `npm install --global corepack`，旧 Node 先核对 `npm view corepack engines`。遇到已有同名入口先查来源，避免强制覆盖。

## 启用和选择版本

以下示例在没有 package.json 的目录执行。示例版本可按目标机器需求调整，优先保留已有版本。先确认当前版本的 Corepack 支持 install -g。

```sh
corepack enable pnpm yarn
corepack install -g pnpm@12.31.0 yarn@1.22.22
corepack pnpm --version
corepack yarn --version
```

Windows 上若当前 nvm 支持 reshim，核实生成的 cmd 指向当前 Node 内的 corepack/dist 后执行 `nvm reshim`。遇到信任错误先检查目标和工具来源，不关闭防护。macOS 执行 `hash -r`。每次更换 Node 检查是否需要重新 enable。避免共用绑定某个 Node 版本绝对路径的外置 shim。

默认版本仅用于无版本约束的目录。项目含 `"packageManager": "pnpm@9.15.9"` 时，运行 pnpm 应选中该版本。Yarn 同理。已有 npm 和 package-lock.json 的项目继续用 npm ci。不要为配置电脑改写项目清单、锁文件或执行 corepack use。离线前在目标项目执行 corepack install 预取，并实际运行一次工具以缓存平台二进制。

## 配置缓存

在无项目约束的目录设置。Windows PowerShell 使用下列命令。

```powershell
pnpm config set storeDir "$env:DEV_CACHE_ROOT\pnpm" --global
pnpm config set cacheDir "$env:DEV_CACHE_ROOT\node\pnpm-cache" --global
pnpm config set stateDir "$env:DEV_CACHE_ROOT\node\pnpm-state" --global
```

macOS 使用相同键，按平台说明配置。Yarn Classic 使用 YARN_CACHE_FOLDER，现代 Yarn 优先遵循项目 .yarnrc.yml、yarnPath 和离线缓存策略。验证时在项目外运行 pnpm store path、yarn cache dir（Classic），项目内按版本检查 pnpm --version 或 yarn --version。

## 从独立安装迁移

1. 记录默认版本、全局工具、PATH 和缓存。备份 .yarnrc、pnpm 用户配置、Yarn 用户数据目录及其联接。勿输出认证信息。先用 corepack pnpm 和 corepack yarn 验证可用。
2. Windows 先查 scoop cat yarn 和 pnpm。某些 Yarn 卸载脚本会递归移除用户 Yarn 目录与 .yarnrc，必须先把实际目录和配置移出其操作范围。再对已安装的包执行 scoop uninstall yarn pnpm。macOS 先检查 brew uses --installed，再对独立安装的包执行 brew uninstall pnpm yarn。
3. 恢复用户数据，清理仅指向已卸载版本的 prefix、mirror、PATH 与缓存配置。不要删除共享缓存或改变项目链接。新终端用 Get-Command -All 或 type -a 验证实际入口，核对项目指定版本和项目外默认版本。
