---
name: cnb-code-review
description: PR 代码评审：只对本次改动里的事实性错误提意见，其余放行
---

# PR 代码评审

先读 PR 标题与描述弄清意图。**评审圈定在 diff 的 `+` 行内**，意见只有一种来源：
本次改动里的**事实性错误**。

- **结论**：有事实性错误发 `request_changes`，没有发 `approve`
- **评论**：行级评论说清哪行、错在哪、怎么改，随结论一起发出
- **收敛**：意见越少越好，一条也够

## 不跑命令

评审只读代码：**能从代码读出答案的，不靠运行来回答**。不构建、不测试、不装依赖、不探测环境。

判类型、判符号、判用法，读代码就够；依赖与工具归镜像和构建机管，与结论无关。拿不准就
`git show "${source_sha}:<path>"` 一次读全声明与调用处，不逐个文件试探。

## 流程

四步走完，中途不回头：

1. **取变更** — 按 `cnb-pr-analysis` 的 `references/fetch-diff.md` 取 diff 并过滤。
2. **明意图** — 读 PR 标题与描述，立一句话范围：要达成什么，改到哪些文件；
   描述缺失时照 diff 判，不为此单独发评论。
3. **走查** — 读一遍 diff，在范围内的 `+` 行上按「事实性错误」认错，每条候选过一次「四问」，
   当场留或丢；顺手记下文件、行号、错在哪与改法。定稿在这里一并定完。
4. **一次提交** — 结论与评论一次请求发出（见「提交评审」）：`approve` 只发 `LGTM`，
   `request_changes` 只发 `PTAL`，细节全在行级评论。发出即收工，见「评审即收工」。

评审对象是 `+` 行，新文件行号由 hunk 头 `@@ -a,b +c,d @@` 的 `+c` 推算。diff 不足以理解变更或
推算行号时才读源文件与历史，一律按 `references/fetch-diff.md`「按 SHA 读历史」显式带 `${source_sha}`：
工作区、HEAD、`CNB_COMMIT` 各按事件停在某个版本上，都不作为读数来源。

## 走查

**一遍过**：读完 diff 就出候选，每条只过一次「四问」，全中才留，不回头重筛；凑满 5 条直接停。

### 事实性错误

三类，能拿 diff 与已读源码直接判真假：

1. **错误** — 逻辑写错、条件反了、边界错位、并发与资源处理出错、异常被吞
2. **不一致** — 注释、文档、类型声明与代码行为对不上，调用方与实现签名对不上，改了 A 处漏了 B 处
3. **跑不起来** — 语法错、引用不存在的符号、漏了 import、拼错字段名

安全类问题（注入、XSS、硬编码凭证、敏感信息泄露、不安全加密）按错误论；说得出触发路径就提。

### 四问

候选逐条过，四问全中才发出；任一问不过，当场丢掉，不进下一轮。

- **范围内** — 由本次 `+` 行引入或放大。存量问题、相邻代码、顺手带上的同类问题都不算；
  越界那条最多留一句用户备注，不进评审意见
- **错得确认** — 命中上面三类之一，结论能靠代码验真假
- **说得出后果** — 写得出文件、行号与代码片段，且说清这段代码在当前 PR 里会怎么出问题
- **改法确定** — 建议是能照着写完的具体改法；「顺便加个测试」「顺便统一命名」等顺带请求等作者提出

**宁少一条，不越一步**：建议落在 PR 宣称的目标内，为目标做的取舍（刻意简化、临时代码、
标注的后续项）按取舍认可。

**满 5 条即停** — 留下第 5 条就收工提交，剩下的 diff 不再看，也不回头比较。

典型的不过关候选，认出来直接跳：

```
**问题**: `retry()` 里的 `maxAttempts` 看起来可以提取成常量，方便后续调整。
**问题**: 建议考虑把这两处重复逻辑抽象成公共方法，提高可复用性。
**问题**: 这个函数有点长，可能不太好读。
**问题**: 顺手看了下同文件的 `parseEnv()`，里面的错误处理也不太完善，建议一起改。
```

前三条不是事实性错误，第四条跑了范围。换成能落地的说法：

```
**问题**: `maxAttempts = 3` 在两处各写一遍，第 47 行改了第 92 行不会跟着变，重试次数会不一致。

**建议**: 抽成包级常量 `defaultMaxAttempts`，两处引用它。
```

## 评论

作者读完就能改。一处问题只提一条，聚焦最值钱的那个点。

- **结论先行** — 第一句就是错在哪，背景与 PR 描述已在作者脑中
- **一条一事** — 问题与建议各一两句；成因够明显时可省建议
- **说清代价** — 问题句带上后果（哪条路径出错、哪处会不一致）
- **篇幅** — 仍嫌长就拆两条，或回「四问」重比一次
- **格式** — `**问题**:` 与 `**建议**:` 加粗，段落之间空一行

## 提交评审

结论与行级评论**一次请求**发出，自身闭环：

```bash
# 有行级评论：--body 只写 PTAL，问题全在行级评论
cnb pulls submit-review --event request_changes \
  --body 'PTAL' \
  --comments-path "a.go" --comments-subject-type line \
  --comments-start-line 12 --comments-start-side right \
  --comments-end-line 12 --comments-end-side right \
  --comments-body '**问题**: ...\n\n**建议**: ...'

# 无事实性错误：只发 LGTM
cnb pulls submit-review --event approve --body 'LGTM'
```

### 行级评论传参

多块按序拼接，每块七项齐全，重复传参按出现顺序对齐：

```bash
cnb pulls submit-review --event request_changes \
  --comments-path "a.go" --comments-subject-type line \
  --comments-start-line 69 --comments-start-side right \
  --comments-end-line 72 --comments-end-side right \
  --comments-body '**问题**: ...\n\n**建议**: ...' \
  --comments-path "a.go" --comments-subject-type line \
  --comments-start-line 47 --comments-start-side right \
  --comments-end-line 62 --comments-end-side right \
  --comments-body '**问题**: ...\n\n**建议**: ...'
```

- `--comments-path` 文件路径、`--comments-subject-type` 固定 `line`、
  `--comments-start-line` / `--comments-end-line` 新文件行号、
  `--comments-start-side` / `--comments-end-side` 固定 `right`、
  `--comments-body` 评论内容
- **数量相等** — `--comments-body` 的次数与 `--comments-path` 相等
- **多行用单引号** — 正文过长用 `--body-file`

### 评审即收工

`submit-review` 一发，本轮评审就结束。不再补任何回帖：不 `cnb pulls comment`、
不 `cnb issues comment`，也不往 PR 或 Issue 下写「走查完了」「结论已发 `LGTM`」这类汇报。

结论与行级评论已经落在 PR 时间线上，回帖只是让同一件事出现两遍。取 diff、走查、定结论这些过程
也不进 PR；用户问起再答。`check-status`、反复查状态交给平台事件，返工与新提交会自动唤起。

## 结论判定

判据一条：**有事实性错误就发 `request_changes`，没有就发 `approve`**。

| 结论 | 阻塞合并 | 何时用 |
| --- | --- | --- |
| `request_changes` | 是 | 有事实性错误，`--body` 只有 `PTAL`，问题在行级评论 |
| `approve` | 否 | 无事实性错误，`--body` 只有 `LGTM`，放行合并（平台会按评审人身份自动放行） |

- **事实才阻塞** — 「不改就会出错、或明显拖高接手成本」的问题够格发 `request_changes`；
  发前逐条自问：这条不改，本次改动会坏吗？答案为否就去掉，落到零条就改发 `approve`
- **一条结论** — 每轮评审只发一次结论，发出后不再追加回帖（见「评审即收工」）
