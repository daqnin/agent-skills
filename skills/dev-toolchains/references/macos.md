# macOS 安装和更新

先执行 `uname -m`、`xcode-select -p`、`command -v brew` 和 `brew list --versions`。缺少命令行工具时运行 `xcode-select --install`。新机按 [Homebrew 官方说明](https://brew.sh/) 安装并按安装器提示将 shellenv 加入登录环境。用 brew --prefix 获取当前架构前缀，避免混用 Rosetta 与原生包。

## 安装

按需选择，示例使用 Temurin 21 和 Node 22。Maven 可能依赖自己的 OpenJDK，实际版本以 mvn -version 为准。已有 nvm 或 rustup 先核对来源，只保留一个活动入口。

```sh
brew install git
# Go
brew install go
# Rust
brew install rustup
# Node
brew install nvm
# Python
brew install python uv
# Java
brew install --cask temurin@21
brew install maven
# 可选
brew install helm
brew install --cask visual-studio-code
```

Homebrew 使用官方架构前缀，Apple Silicon 通常为 /opt/homebrew，Intel 通常为 /usr/local。不要硬搬 Cellar。先按下节确定缓存根，可在首个 brew install 前设置 `export HOMEBREW_CACHE="${HOMEBREW_CACHE:-${DEV_CACHE_ROOT:?}/homebrew}"` 指定下载位置。仅合并所选语言的配置段，按需选取分类根并同步裁剪校验列表。

## 每台机器独立设置

以下适用于新机 zsh。已有机器先迁移缓存并保留 Cargo 配置、凭据及已有 NVM_DIR。将下面的内容保存到个人配置文件，例如 ~/.config/dev-toolchains.sh，修改第一行。确保登录和交互式 shell 都能在 brew 初始化后加载它，可在 ~/.zprofile 和 ~/.zshrc 使用同一条带加载保护的命令 `[ -n "${DEV_TOOLS_LOADED:-}" ] || source "$HOME/.config/dev-toolchains.sh"`。保留既有配置，避免重复插入。

```sh
export DEV_ROOT="${DEV_ROOT:-$HOME/Developer/dev-tools}"
export DEV_CACHE_ROOT="${DEV_CACHE_ROOT:-$DEV_ROOT/cache}"
export DEV_CLUSTER_ROOT="${DEV_CLUSTER_ROOT:-$DEV_ROOT/docker}"
export DEV_DATA_ROOT="${DEV_DATA_ROOT:-$DEV_ROOT/data}"
export DEV_BACKUP_ROOT="${DEV_BACKUP_ROOT:-$DEV_ROOT/backups}"
for dir in "$DEV_ROOT" "$DEV_CACHE_ROOT" "$DEV_CLUSTER_ROOT" "$DEV_DATA_ROOT" "$DEV_BACKUP_ROOT"; do
case "$dir" in
  *:*) echo '根目录不能含冒号' >&2; return 1 ;;
  /*) ;;
  *) echo '请指定绝对路径' >&2; return 1 ;;
esac
done
# Go
export GOPATH="${GOPATH:-$DEV_CACHE_ROOT/go}"
export GOCACHE="${GOCACHE:-$GOPATH/build}" GOMODCACHE="${GOMODCACHE:-$GOPATH/pkg/mod}"
export GOTMPDIR="${GOTMPDIR:-$GOPATH/tmp}" GOENV="${GOENV:-$GOPATH/config/env}"
mkdir -p "$GOPATH/bin" "$GOCACHE" "$GOMODCACHE" "$GOTMPDIR" "$(dirname "$GOENV")" || return 1
export PATH="$GOPATH/bin:$PATH"
# Rust
export CARGO_HOME="${CARGO_HOME:-$DEV_CACHE_ROOT/cargo}"
rust_prefix="$(brew --prefix rustup)" || return 1
mkdir -p "$CARGO_HOME" || return 1
export PATH="$rust_prefix/bin:$CARGO_HOME/bin:$PATH"
# Node
export NVM_DIR="${NVM_DIR:-$DEV_ROOT/tools/nvm}"
export NPM_CONFIG_CACHE="${NPM_CONFIG_CACHE:-$DEV_CACHE_ROOT/node/npm}"
export NODE_COMPILE_CACHE="${NODE_COMPILE_CACHE:-$DEV_CACHE_ROOT/node/compile}"
export YARN_CACHE_FOLDER="${YARN_CACHE_FOLDER:-$DEV_CACHE_ROOT/node/yarn}"
export COREPACK_HOME="${COREPACK_HOME:-$DEV_CACHE_ROOT/node/corepack}"
mkdir -p "$NVM_DIR" || return 1
nvm_prefix="$(brew --prefix nvm)" || return 1
. "$nvm_prefix/nvm.sh" || return 1
# Python
export PIP_CACHE_DIR="${PIP_CACHE_DIR:-$DEV_CACHE_ROOT/python/pip}"
export UV_CACHE_DIR="${UV_CACHE_DIR:-$DEV_CACHE_ROOT/python/uv}"
export UV_PYTHON_INSTALL_DIR="${UV_PYTHON_INSTALL_DIR:-$DEV_CACHE_ROOT/python/versions}"
export PYTHONUSERBASE="${PYTHONUSERBASE:-$DEV_CACHE_ROOT/python/user}"
# Java
if [ -z "${JAVA_HOME:-}" ]; then JAVA_HOME="$(/usr/libexec/java_home -v 21)" || return 1; fi
export JAVA_HOME
mkdir -p "$DEV_CACHE_ROOT/mvn" || return 1
export PATH="$JAVA_HOME/bin:$PATH"
DEV_TOOLS_LOADED=1
```

首次加载后执行以下命令。若项目指定其他版本则按项目选择。用 `type -a node npm pnpm yarn` 检查优先级。Homebrew 管理 rustup 本身，rustup 管理 Rust 工具链。

```sh
rustup default stable
rustup component add rustfmt clippy
nvm install 22
nvm alias default 22
nvm use 22
```

选 Node 时先执行 [Corepack 配置](node.md)，再运行下列命令。

```sh
pnpm config set storeDir "$DEV_CACHE_ROOT/pnpm" --global
pnpm config set cacheDir "$DEV_CACHE_ROOT/node/pnpm-cache" --global
pnpm config set stateDir "$DEV_CACHE_ROOT/node/pnpm-state" --global
```

需要迁移 nvm 下载缓存时先用 `nvm cache dir` 查原路径。对原目录执行 `rsync -a "$src/" "$dst/"`，用 `rsync -anci "$src/" "$dst/"` 核对。仅在两端均已确认、原目录移至备份且原路径不存在时使用 `ln -s "$dst" "$src"`。不要将整个 .nvm 或 .rustup 当作临时缓存清理。Python 项目用 `python3 -m venv .venv` 或 `uv venv`，避免直接写 Homebrew 的全局 site-packages。

已有 uv 安装在修改变量前记录 `uv python dir`，保留版本别名和虚拟环境引用。把解释器放在持久目录，避免系统清理缓存时移除。切换后用 uv python list --offline --only-installed 与实际解释器交叉核对。统一用 Homebrew Python 时，先验证 "$(brew --prefix python)/bin/python3" 存在，再设置 UV_PYTHON 指向该文件、UV_PYTHON_PREFERENCE=only-system 和 UV_PYTHON_DOWNLOADS=never。项目必须用 3.12 且目标不存在时，运行 `UV_PYTHON=3.12 UV_PYTHON_PREFERENCE=only-managed UV_PYTHON_DOWNLOADS=automatic uv venv --python 3.12 .venv-312`，用 .venv-312/bin/python -V 验收。最后按 [Maven 和 VS Code](editor.md) 设置仓库和编辑器。先从已加载配置的终端执行 code .，再验证从 Dock 启动时的路径。
