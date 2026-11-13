# PR Diff 获取

获取 PR 代码变更差异，用于代码评审、变更总结等场景。

## 1. 判断场景并获取 SHA

两端 SHA 都先读环境变量，读不到再查 API —— 能拿到的永远是同一对值，先取省一次调用。
`source` 指 PR 的源分支，diff 与读历史用的是 source 侧的提交：环境变量里是 `CNB_PULL_REQUEST_SHA`，
API 的 `.data.head.sha` 是同一个 commit。内置变量里没有 `SOURCE_SHA`，也没有 `TARGET_SHA`，
不要凭空拼变量名。

变量名一律照官方内置变量表拼，凭语义现编的（`SOURCE_SHA`、`BASE_BRANCH` 之类）取到的永远是空值。

### 场景 A：PR 评论触发（`CNB_PULL_REQUEST_IID` 存在）

直接从环境变量获取：source SHA 取 `CNB_PULL_REQUEST_SHA`，target SHA 取 `CNB_PULL_REQUEST_TARGET_SHA`。
ref 没有对应变量，按下面的规则拼。

```bash
pr_iid="$CNB_PULL_REQUEST_IID"
source_sha="$CNB_PULL_REQUEST_SHA"
target_sha="$CNB_PULL_REQUEST_TARGET_SHA"
head_ref="refs/pull/${pr_iid}/head"
base_ref="refs/heads/${CNB_BRANCH}"   # 目标分支 ref，仅用于 fetch，不参与读取
source_repo=""   # 源仓库，跨仓 PR 时与目标仓库不同，只能从 API 的 .data.head.repo.path 取
```

`CNB_BRANCH` 在合并类事件下就是**目标分支名**（`push` 事件下才是当前分支），拉 base 侧正好用它。

**跨仓 PR**：源分支不在目标仓库里，`refs/pull/<iid>/head` 与裸 SHA 都只在**源仓库**有货，
要在 `$source_repo` 上单独拉一次（见「确保本地有 commit」第 3 步）。源仓库没有环境变量可读 ——
内置变量表里没有「源仓库」这一项，只能查 API：拿 `.data.head.repo.path` 跟 `$CNB_REPO_SLUG` 比，
不同即跨仓。同仓时两者一致，`source_repo` 收口成 `$CNB_REPO_SLUG`，第 3 步因此不会触发。

### 场景 B：Issue 或其他场景引用 PR

1. 从用户输入解析 PR 编号（如 `!45`）
2. 先看环境变量：源 SHA 取 `CNB_PULL_REQUEST_SHA`，target SHA 取 `CNB_PULL_REQUEST_TARGET_SHA`
3. 环境变量为空再通过 API 查询 PR 详情（取 `.data.head.sha` / `.data.base.sha`）
4. 源分支的仓库用 API 返回的 `.data.head.repo.path`（是 `组织/仓库` 路径，可直接传给 `--repo`），
   跨仓 PR 才能拉到 source 侧
5. 确保本地有对应 commit

环境变量缺失是常态而不是异常：Issue 事件、`issue.comment@npc` 事件下 `CNB_PULL_REQUEST_SHA` 为空，
`CNB_COMMIT` 此时是默认分支的提交，拿它当 source 会把 PR 的 diff 算成「默认分支 vs 目标分支」。

### 环境变量取不到时的 API 兜底

`--verbose` 必带：默认输出是 TOON，`jq` 解不了。命令输出不要用 `2>&1` 合流：CLI 的报错会混进 JSON，
`jq` 报的错会指向 CLI 而不是接口。

`get-pull` 是底层接口，`--repo`、`--number` 都必填，**不会**从环境变量兜底，漏了在参数解析阶段就报
`required option '--repo <string>' not specified`。

```bash
# 只补空的那一端，已经拿到的不再覆盖。source_repo 环境变量里没有，必然为空，
# 所以场景 A 也会走一次 API —— 这是取源仓库的唯一途径，不是冗余调用
if [ -z "$source_sha" ] || [ -z "$target_sha" ] || [ -z "$source_repo" ]; then
  pr_info=$(cnb pulls get-pull --repo "$CNB_REPO_SLUG" --number "${pr_iid}" --verbose)
  source_sha=${source_sha:-$(echo "$pr_info" | jq -r '.data.head.sha')}
  target_sha=${target_sha:-$(echo "$pr_info" | jq -r '.data.base.sha')}
  source_repo=${source_repo:-$(echo "$pr_info" | jq -r '.data.head.repo.path // empty')}
fi
source_repo=${source_repo:-$CNB_REPO_SLUG}
```

**ref 只做 transport**：`base_ref` / `head_ref` 的唯一用途是把 commit 拉进本地 —— 部分服务器未开启
`allowAnySHA1InWant`，裸 SHA fetch 会被拒，ref 是唯一能穿透这层的入口。base 侧用 `refs/heads/${CNB_BRANCH}`，
source 侧用 `refs/pull/${pr_iid}/head`，两者都不依赖源分支名，也不需要 `CNB_PULL_REQUEST_BRANCH`。
两个 ref 都不能省，留空时 `git fetch origin "" ""` 退出码为 0 却只拉默认 HEAD，之后按 SHA 补拉那条
永远走不到。commit 一旦落地，读文件、读历史、取 diff 的输入全是 SHA，ref 拉错、分支名过期都不影响结果。

### 确保本地有 commit

CI 只 clone 触发分支，**PR 另一端的 commit 通常不在本地**，两个场景都要执行。
跨仓 PR 的 source 侧还得去源仓库取，第 3 步单独处理：

```bash
# 0. 校验 SHA 非空：为空说明 API 查询失败或环境变量缺失，直接终止，避免在空基线上下 diff
[ -n "$source_sha" ] || { echo "source_sha 为空，PR 查询失败" >&2; exit 1; }
[ -n "$target_sha" ] || { echo "target_sha 为空，PR 查询失败" >&2; exit 1; }

# 1. 先探测，本地已有就跳过。need 用空格分隔字符串以兼容 POSIX sh（bash 数组在 dash 下不可用）
need=""
git cat-file -e "${source_sha}^{commit}" 2>/dev/null || need="$need $source_sha"
git cat-file -e "${target_sha}^{commit}" 2>/dev/null || need="$need $target_sha"

# 2. 优先按 ref 拉取，ref 拉不到再降级为裸 SHA（探测命令的 2>/dev/null 是预期行为）
if [ -n "$need" ]; then
  git fetch -v --progress --force --no-recurse-submodules origin \
      "$base_ref" "$head_ref" 2>/dev/null \
    || git fetch -v --progress --force --no-recurse-submodules origin $need || true
fi

# 3. 只有跨仓 PR 才补拉：$head_ref 与裸 SHA 都在源仓库，目标仓库怎么拉都拉不到。
#    同仓走到这里说明第 2 步已经失败（服务器拒绝裸 SHA、网络抖动），再对 origin 重试同一个 ref
#    只是空转，报「源仓库拉取失败」还会把排障方向带偏 —— 直接给出真正的补拉方式。
#    跨仓地址用站点地址拼，不拿 origin 的 URL 做字符串替换：origin 可能是带凭据的 https
#    （token 会跟着进日志）或 SSH 地址，替换后未必是合法 URL，也没法去掉凭据。
if ! git cat-file -e "${source_sha}^{commit}" 2>/dev/null; then
  if [ "$source_repo" = "$CNB_REPO_SLUG" ]; then
    echo "source ${source_sha} 不在本地，第 2 步按 ref / 裸 SHA 拉取均失败" >&2
    echo "补拉：git fetch -v --progress origin ${head_ref} 或 git fetch -v --progress origin ${source_sha}" >&2
    exit 1
  fi
  source_remote="${CNB_WEB_ENDPOINT%/}/${source_repo}.git"
  # 报错打出来的就是这里的站点地址：它本身不带凭据，凭据走 credential helper，不会进日志
  git fetch -v --progress --force --no-recurse-submodules "$source_remote" "${head_ref}" \
    || { echo "源仓库 ${source_remote} 拉取失败（ref ${head_ref}），PR source ${source_sha} 无法落地" >&2; exit 1; }
fi

# 4. target 仍缺失时直接失败：基线只能来自 target_sha，缺失说明仓库不完整、
#    没有可比对的起点；硬失败并给出补拉命令，让人把目标 commit 拉全
if ! git cat-file -e "${target_sha}^{commit}" 2>/dev/null; then
  echo "target_sha ${target_sha} 不在本地，无法确定 diff 基线" >&2
  echo "补拉：git fetch -v --progress origin ${target_sha} 或 git fetch -v --progress origin ${base_ref}" >&2
  exit 1
fi
```

### 按 SHA 读历史

版本一律由 SHA 定：工作区与 HEAD 是哪个版本由 CI 决定（取决于 clone 了哪条分支），裸 `git log` /
`git blame` / `git show` 读到的可能是主干、也可能是任意一端。读历史与读文件一律显式带 SHA，不切分支。
`CNB_COMMIT` 也救不了：它按事件变（PR 事件取源分支、Issue 事件取默认分支、预合并工作区还有第三种版本），
不是 PR 的 source 提交。

```bash
# 守卫：PR source 不在本地时直接失败，不在主干上继续读
git cat-file -e "${source_sha}^{commit}" 2>/dev/null \
  || { echo "PR source ${source_sha} 不在本地，按「确保本地有 commit」补拉后再读历史" >&2; exit 1; }
```

| 目的 | 命令 |
|---|---|
| PR 的提交 / 作者 / 提交说明 | `git log "${target_sha}..${source_sha}"` |
| 提交人统计 | `git shortlog -sn "${target_sha}..${source_sha}"` |
| PR 版本的文件内容 | `git show "${source_sha}:<path>"` |
| 逐行归属 | `git blame "${source_sha}" -- <path>` |
| 文件历史（截至 PR source） | `git log "${source_sha}" -- <path>` |

**硬性要求**：

- **不留裸命令**：`git log` / `git blame` / `git show` / `git shortlog` 必须带上表里的 SHA 或范围；
  裸命令与工作区文件都可能读到任意版本
- **不切分支**：不执行 `git checkout` / `git switch`。本地同名分支可能落后于远端；跨仓 PR 的源分支
  不在 origin，同名分支会落到别的提交；工作区有改动时 checkout 会失败或把改动带过去。这几种情况都会
  静默读错，带 SHA 的读法天然免疫
- **带进度**：fetch 带 `--progress`。CI 非 tty 下进度默认不输出（走 stderr），静默时大仓可能被看门狗
  SIGKILL，`-v` 替代不了
- **输出直通**：`git fetch` 的输出保持原样（探测命令 `git cat-file -e` 与降级那次 fetch 除外），
  不接 `2>/dev/null`、`| tail`、`> log`
- **保持完整克隆**：裸 `git fetch` 与 CI 默认深度一致；`--depth` / `--deepen` 会写入 `.git/shallow`
  切断祖先链，让三点 diff 失败
- **定向拉取**：用 `git fetch origin <ref>` 指定目标；`|| git fetch origin` 这种全量兜底在大仓代价极高。
  降级为裸 SHA 只发生在 ref 拉取失败时，范围仍限 `$need` 里的 commit，不是仓库全量
- **失败即终止**：探测失败直接报错退出，不 `sleep` 重试

## 2. 获取 Diff

```bash
git diff --name-only "${target_sha}...${source_sha}"                    # 变更文件列表
git diff --stat "${target_sha}...${source_sha}"                         # 变更统计
git diff -U5 "${target_sha}...${source_sha}"                            # 完整 diff
git diff -U5 "${target_sha}...${source_sha}" -- path/to/file.ts         # 单个文件
```

`-U5` 的上下文里新旧两版并存：`-` 行是已删除的旧代码，`+` 行才是现役代码，行首空格的是未改动上下文。
一处改名成对出现时以 `+` 行为准；只看 `-` 行会读到废弃实现，行号与结论都会错位。评审场景按同一规则读：
意见只落在 `+` 行上，新文件行号由 hunk 头 `@@ -a,b +c,d @@` 的 `+c` 推算。

## 3. 变更过滤

`git diff` 不区分二进制，用 `--numstat` 判定：二进制文件的增删行数均为 `-`。

```bash
# 列出变更文件，并按 numstat 判定二进制
git diff --numstat "${target_sha}...${source_sha}" | awk '$1!="-" && $2!="-" {print $3}'
```

逐后缀维护清单必然漏（`.webp`、`.woff2`、`.wasm`、`.pdf` 等），漏掉的二进制文件仍会被拉进 diff
按文本解析，产生乱码或误判。含 NUL 字节的文件按二进制处理，极少数小体积二进制可能被判为文本，
此时按后缀兜底。

确需用 pathspec 排除时（**判据是「非文本」，只保留确定性路径与锁文件，后缀清单仅作补充**）：

```bash
git diff -U5 "${target_sha}...${source_sha}" -- . \
  ':!package-lock.json' ':!yarn.lock' ':!pnpm-lock.yaml' ':!go.sum' ':!Cargo.lock' \
  ':!dist/*' ':!build/*' ':!out/*' ':!node_modules/*' ':!vendor/*'
```

常见排除项：

- 锁文件：`package-lock.json`、`yarn.lock`、`pnpm-lock.yaml`、`go.sum`、`Cargo.lock`
- 构建产物：`dist/`、`build/`、`out/`、`target/`、`.next/`
- 依赖目录：`node_modules/`、`vendor/`、`.venv/`
- 压缩产物：`*.min.js`、`*.min.css`、`*.map`
- 图片、字体、压缩包、可执行文件：由 `--numstat` 判定，不依赖固定后缀清单

## 4. 使用建议

- **先看规模**：diff 过大时先 `--name-only` 看文件列表，再按需取具体文件。
- **评审从严**：代码评审排除锁文件、构建产物、二进制文件。
- **总结从宽**：变更总结可保留更多文件，但仍排除二进制与依赖目录。
- **不确定先判**：清单外的文件先按 `--numstat` 判定，确认是文本再纳入。
- **上下文够用**：默认 `-U5`，读时分清 `-` 旧行与 `+` 新行。

## 5. 大 diff 拆读

单文件或整体 diff 过大时，完整 diff 会超出单次可读范围，逐层收窄：

- **按文件取**：用 `git diff -U5 "${target_sha}...${source_sha}" -- <path>` 只取关心的文件，保持完整上下文。
- **按 hunk 定位**：仍然过长时先 `--stat` 找出变更量最大的文件，逐个取，避免一次性拉全量后再截断。
- **保持默认算法**：覆盖度靠过滤规则保证，`--unified=0` 这类压缩换行数的参数不参与。
- **记跳过**：明确记录哪些文件被跳过，输出时说明范围，而不是让读者以为覆盖了全部变更。
