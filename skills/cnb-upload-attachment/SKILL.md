---
name: cnb-upload-attachment
description: 上传附件到 Issue 或 PR 的评论、正文
---

# 上传附件到 Issue / PR

把本地文件传到 CNB，拿回一个 Markdown 链接（`asset_link`），拼进评论或正文发出去。

## 第一步：上传拿链接

按文件类型选命令，两条差别只在返回的链接形态：`upload-image` 给 `![]()`（评论里内联显示），
`upload-file` 给 `[]()`（下载链接）。

```bash
cnb pulls upload-file  --file 文件路径   # 任意文件
cnb pulls upload-image --file 图片路径   # 图片
cnb issues upload-file  --file 文件路径
cnb issues upload-image --file 图片路径
```

四条都是快捷命令，`--file` 必填，`--repo` 可选（默认取 `CNB_REPO_SLUG`，跨仓库或不在仓库目录
下执行时显式传）。整个上传动作对仓库生效，跟后续把链接放进哪条评论、哪份正文无关。

`pulls` 两条按仓库维度上传，没有 `--number` 选项；传了不会报错，会被静默忽略。`issues` 两条走
评论上传接口，要 issue 编号（`--number`，默认取 `CNB_ISSUE_IID`），没有就报
`缺少 issue number（请确认 CNB_ISSUE_IID 是否已设置）`。

服务端按文件类型决定收不收：`upload-file` 收任意类型；`upload-image` 传 `.md`、`.txt` 会返回
`不支持的附件格式 .txt`。拿不准就用 `upload-file`。

## 第二步：写进评论

`asset_link` 本身就是 Markdown 链接，拼进 body 直接发：

```bash
cnb issues comment --body '截图 ![shot](/-/imgs/.../shot.png)'
```

## 第二步：写进正文

正文里的附件同样是先上传拿 `asset_link`，再写进 body。区别只有一处：**链接在上传那一刻就
定死了**，正文里已有的图片、附件那几行必须原样保留，改一个字就等于换链接。所以流程是「取正文 →
只在文字上改 → 整段回写」，图片附件行别动。

Issue 侧：

- 取正文：`cnb issues get`（快捷命令，仓库和编号默认取环境变量）
- 新建：`cnb issues create-issue --repo "$CNB_REPO_SLUG" --title 标题 --body-file 文件`（底层接口，
  `--repo` 必填，传环境变量而不是手打）
- 改已有正文：`cnb issues update-issue --repo "$CNB_REPO_SLUG" --number 编号 --body-file 文件`
  （底层接口，`--repo`、`--number` 都必传；编号取 `CNB_ISSUE_IID`，改的是别的 Issue 才手写）

PR 侧同理：

- 取正文：`cnb pulls get`（快捷命令，参数可省）
- 新建：`cnb pulls post-pull --repo "$CNB_REPO_SLUG" --base "$base_branch" --head 源分支 --title 标题 --body-file 文件`
- 改已有正文：`cnb pulls patch-pull --repo "$CNB_REPO_SLUG" --number 编号 --body-file 文件`

`--base` 取触发分支的目标（`base_branch` 按此口径先算好）：合并类事件（`CNB_PULL_REQUEST_IID` 有值）下是 `CNB_BRANCH`，
其余事件下该变量无值、`CNB_BRANCH` 是当前分支，得用 `CNB_DEFAULT_BRANCH`（详见 `cnb-code-commit` 的「触发源速查」）。

新建、改正文这四条是底层接口，`--repo`、`--number` 不会从环境变量兜底，漏了在参数解析阶段就报
`required option '...' not specified`。正文一律走 `--body-file`，长了容易在 shell 里被引号吃掉。

两点注意：

- 建 issue 带附件时，要先把上传拿到的链接拼进正文再提交，`create-issue` 只吃正文文本，不接受
  附件文件。
- `update-issue` / `patch-pull` 的 body 是**整段覆盖**不是追加。取正文和回写之间别插入其他
  正文改动，否则会把它覆盖掉。

## 传完就保存

上传接口返回 `asset_link` 即视为成功，**直接把它拼进评论 body 发出去**，到此结束。

附件内容是随评论（Issue/PR 正文、评论）发布后才对外可访问的。上传完立刻用 `curl`、
`fetch`、脚本或工具去 GET `asset_link`，拿到的一定是 404 —— 那是「还没发布」，
不是「上传失败」。回读探测只会在结果里制造一条假故障：

- 校验在上传命令的返回里完成，省掉第二次请求与轮询等 200；
- 回读失败只说明还没发布，结论由上传命令给出，源链接照常标为已上传；
- 确实需要读回时，读**已发布**的评论/正文里的链接。

判断成败只看命令输出：返回里有 `asset_link` 且命令未报错 = 成功；
命令本身报错（PUT 失败、接口返回错误体）才是真失败，此时把错误原文反馈给用户。
若在脚本/流水线里执行上传，成功判定同样只看上传命令的退出码与返回体。
