---
name: cnb-code-commit
description: 编写代码、提交并创建 PR，含 PR 标题/描述/提交规范
---

# 自动编码并提交推送

## 步骤

### 1. 理解需求

明确改动文件、功能/Bug 描述、PR base；必要时读工作区代码或 PR diff。

### 2. 准备分支

Issue 触发时**先记下 Issue 编号**（`CNB_ISSUE_IID`），用作 `Ref: #<编号>`。

### 触发源速查

分支与回帖都先看环境变量定触发源：变量为空就是「不是这个事件」，不必猜，也不用先查 API。

| 变量 | 有值说明 |
|---|---|
| `CNB_PULL_REQUEST_IID` | 合并类事件，值即 PR 编号 |
| `CNB_ISSUE_IID` | Issue 类事件，值即 Issue 编号 |
| `CNB_COMMENT_ID` / `CNB_COMMENT_TYPE` | 评论事件，**两种事件都可能带**：`note` 是普通评论，`diff_note` 是 PR 行级评审评论 |
| `CNB_PULL_REQUEST_BRANCH` | 合并类事件下的**源分支名**（不带 `refs/heads/`）；其余事件无值 |
| `CNB_BRANCH` | 合并类事件下是**目标分支名**，其余事件是当前分支名 |
| `CNB_DEFAULT_BRANCH` | 仓库默认分支，新分支的基线 |
| `CNB_COMMIT` | 构建对应的提交，随事件变；Issue 事件下是默认分支的提交，不是 PR 的源提交 |

PR 评论事件同时带 `CNB_PULL_REQUEST_IID` 和 `CNB_COMMENT_*`；Issue 评论事件只带 `CNB_ISSUE_IID`。
判真一律用 `[ -n "$CNB_PULL_REQUEST_IID" ]`，别拿事件名当条件：内置变量表只给有值事件写了含义，
其余事件取空串还是别的形式并没有统一写明，靠「等于某个字面量」判断会随平台漂移。
想直接要布尔量就用 `CNB_PULL_REQUEST` / `CNB_PULL_REQUEST_LIKE`，这两个的取值有明写的 `true` / `false`。

`CNB_PULL_REQUEST_BRANCH` 只在合并类事件下有值，Issue 事件要走「续用已有 PR」时，
源分支得从 `cnb pulls get` 的 `.data.head.ref`（`refs/heads/<分支名>`）取。

```bash
git fetch origin "$CNB_DEFAULT_BRANCH"
```

- **有 open 且源分支尚未并入默认分支的 PR** → 续用源分支
  （PR 评论触发即 `CNB_PULL_REQUEST_IID` 存在；Issue 触发先 `cnb pulls get` 查，
  再用 `git merge-base --is-ancestor <源分支> origin/"$CNB_DEFAULT_BRANCH"` 确认未并入）
  ```bash
  git checkout "$CNB_PULL_REQUEST_BRANCH"   # Issue 触发时换成该 PR 的源分支名
  git pull origin "$CNB_PULL_REQUEST_BRANCH"
  ```
  已并入默认分支的源分支另起新分支：它的基线比默认分支旧，改到同一批行上会让 PR 冲突。
- **其余情况**（无 PR、已合并/关闭、已并入默认分支）→ 从默认分支新开
  ```bash
  git checkout -b "auto/{关键词}-$(openssl rand -hex 2)" origin/"$CNB_DEFAULT_BRANCH"
  ```
  关键词 2~3 个词，描述改动本身（`i18n`、`cache-miss`），不是 Issue/PR 标题的照搬；
  整条分支名含 `auto/` 与随机后缀控制在 40 字符内。
- **读历史在选好分支之后**：续用源分支（checkout + pull）后 HEAD 即 PR head，用
  `git log "origin/$CNB_DEFAULT_BRANCH..HEAD"` 看本分支的提交。

### 3. 编写代码

直接改文件，遵循项目风格，确保 import/依赖完整。改 `.cnb.yml` 时参照 cnb-pipeline 技能。

代码由人长期维护，可读性与可维护性是与正确性同级的要求。写完按 `cnb-code-review` 的
「事实性错误」自检：逻辑、注释与文档是否与代码一致，有没有漏改的调用处。

### 4. 提交并推送

```bash
git add -A
git commit -m "<标题见「PR 规范 → 标题」>"
git push origin HEAD
```

提交注释与 PR 标题使用同一标题文本。

推送输出含 `There is already has pull request` → **已有 PR**，直接评论告知用户；
含 `Create a pull request` / `new branch` → **无 PR**，走第 5 步。

### 5. 创建或更新 PR

先算 `--base`：合并类事件下取目标分支，其余事件回落到 `CNB_DEFAULT_BRANCH`。`CNB_BRANCH` 只有合并类
事件下才是目标分支名（push、Issue、人工触发下是当前分支），所以不能直接拿它当 base。
这段必须在 `post-pull` **之前**执行，否则 `$base_branch` 为空：

```bash
if [ -n "$CNB_PULL_REQUEST_IID" ]; then base_branch="$CNB_BRANCH"; else base_branch="$CNB_DEFAULT_BRANCH"; fi

cnb pulls post-pull --repo "$CNB_REPO_SLUG" \
  --base "$base_branch" \
  --head "$(git branch --show-current)" \
  --title "<标题见「PR 规范 → 标题」>" \
  --body '<描述见「PR 规范 → 描述」>'
```

`--base` 不加 `:-` 兜底：赋值后必定非空，兜底只会掩盖漏执行那一步。
也别图省事写 `${CNB_BRANCH:-$CNB_DEFAULT_BRANCH}` —— 那等于直接用 `CNB_BRANCH`，
非合并类事件下 `base` 与 `head` 会指向同一个分支。

已有 PR 又重写了描述（如按反馈返工时），用 `cnb pulls patch-pull` 同步，让描述与代码一致。

### 6. 回帖

回复目标由触发源决定：用户在哪提问就回哪。

- **Issue 触发**（`CNB_ISSUE_IID` 存在，无 `CNB_PULL_REQUEST_IID`）→ 回源 Issue：
  PR body 带 `Ref: #<Issue 编号>`（Issue 页靠它关联 PR），`post-pull` 成功后在源 Issue
  下 `cnb issues comment` 回「做了什么 + PR 链接」。
- **PR 触发**（`CNB_PULL_REQUEST_IID` 存在）→ 回当前 PR 或原评审线程。

跨仓库时 `Ref: #<编号>` 取**本仓库**编号（`#416` 这种），源 Issue 的完整链接写正文 ——
Issue 事件流只认本仓库编号。

## PR 规范

> 以下为默认约定。项目有 `CONTRIBUTING`、`commitlint.config`、PR 标题检查流水线（如 `cnbcool/commitlint`、
> `cnbcool/git-pr-title-lint`）或其它明确说明时，一律以项目规定为准。

### 标题

```
{类型}: {简短描述}
{类型}({范围}): {简短描述}
```

- `{类型}`：`feat` / `fix` / `refactor` / `docs` / `chore` / `perf` / `test`；`(范围)` 可选，紧贴类型，
  括号里写模块名
- 50 字符以内为宜，72 为硬上限；陈述句收尾
- 标题说明改了什么，必要时点出为什么；「怎么改」交给描述
- 语言保持单一：中文描述用中文，专有名词（`OIDC`、`PR`）保留原写法
- 标题只装类型与描述，附加信息（pick 动作与目标、编号、日期、作者、版本号、分支名、
  「顺手做了什么」）写进描述；唯一例外是 `[WIP]`（大小写均可）——平台识别的草稿标记，
  `is_wip` 为真时自动加评审人与处理人的动作会跳过（`git:reviewer` 的 `skip_on_wip`），
  所以放在类型前，保留到评审完成

**正例**：`fix(cli): 修正参数解析` / `fix: 修正参数解析` / `feat(pipeline): 支持自定义构建缓存` /
`[WIP] feat(pipeline): 支持自定义构建缓存`

**反例**：

- `fix(cli): 修正参数解析（顺手改了文档）` —— 尾部括号写成了补充说明
- `fix: 修正参数解析（pick 到 1.28）` / `fix: 修正参数解析 pick 到 release` /
  `fix: pick 到 1.28 修正参数解析` —— pick 动作与目标混进标题，三种写法一样不合格
- `docs(云原生构建): 调整 OIDC 示例 cherry-pick 到 1.28 #31873` —— 合法 scope 后的描述里又夹了 pick 与编号
- `fix: 修正参数解析 #31858` / `... 2026-09-20` / `... @youkun` / `... 1.28` —— 编号、日期、作者、裸版本号占了标题位
- `fix(去掉括号): 修正参数解析` / `fix(1.28): 修正参数解析` —— 括号里放的是说明或版本号

反例移走附加信息即为正确写法：合法 `(scope)` 保留（如 `docs(云原生构建): 调整 OIDC 示例`），
其余都写成 `fix: 修正参数解析`，附加信息移进 PR 描述。

pick 场景的默认答案：标题就是**被 pick 那次提交的标题原文**，不加任何标记。

### 描述

各项用 `##` 小节承载（不写成「**现状问题**：……」这类行内加粗前缀）：

1. **现状问题**：现在有什么问题，为什么需要这次改动
2. **方案依据**：为什么这样改更好
3. **放弃方案**：考虑过但放弃的方案
4. **改动点**，**预期**：改了哪几处、会带来什么变化
5. **`Ref: #<ISSUE_ID>`**：Issue 触发时写在 body 末尾

最小骨架：

```markdown
## 现状问题
...

Ref: #123
```

- 多条并列内容用 `-` 列表，一条一行；一段话写完整，分段用空行
- 标题里放不下的附加信息写进描述

## 约束速查

- **只动功能分支**：改动落在第 2 步选出的功能分支上，默认分支保持原样
- **git 身份用环境默认**：环境已配好，直接 `git commit -m "..."`；仅当因缺失 identity 失败时
  才用 `git -c user.name=... -c user.email=... commit` 兜底，并在 PR 描述中说明
- **处理人按需指定**：常规提交留空 `--assignees` / `--reviewers`；用户点名时再传
- **推送用 `git push`**：用户明确要求覆盖时用 `--force-with-lease`
- **PR 交给平台合并**：本 skill 的交付物是 PR，合并按用户指示执行 `merge` / `cnb pulls merge`
- **推送后即收工**：CI 与评审状态由平台事件驱动，失败会自动唤起 NPC
- **`--body` 用单引号包真换行**：多行文本直接用**真换行**拼接，shell 转义交给引号
- **返工回原 PR**：推回**同一 PR 源分支**并同步更新描述，一个新 PR 对应一件事
