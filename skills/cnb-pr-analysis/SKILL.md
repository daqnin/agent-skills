---
name: cnb-pr-analysis
description: 获取 PR diff 变更并总结 PR 内容，概述主要改动点、生成变更说明
---

# PR 变更获取与分析

**取变更**（diff）与**总结变更**是一件事的前后半程，本 skill 内一次走完。

按意图选：

- **取变更**（要 diff / 文件列表 / 变更统计）→ 「变更获取」
- **总结变更**（概述改动内容、生成变更说明）→ 「变更获取」→「总结」
- **代码评审**（核对本次改动里的事实性错误）→ 用 `cnb-code-review`

## 变更获取

1. **定编号** -- PR 评论触发时取 `CNB_PULL_REQUEST_IID`；Issue/对话中引用 PR 时从输入解析（如 `!45`）。
2. **取 diff** -- 先 `--name-only` / `--stat` 看规模，再按需取具体文件；超过 20 个文件时先按模块归类，只详读核心模块。

> SHA 解析、ref 只做 transport、基线缺失即失败、变更过滤等细节见
> `references/fetch-diff.md`，进入本节前先读它。

## 总结

1. **分析变更** -- 按文件优先级筛选核心代码，从变更类型（feat / fix / refactor / perf / docs /
   chore）、影响范围、关键改动、破坏性变更四个维度分析；上下文不足时按 `fetch-diff.md` 的 SHA 读法读源文件。
2. **按格式输出** -- 输出格式与总结原则见 `references/summary-guide.md`；大型 PR 的拆读见
   `references/fetch-diff.md`「5. 大 diff 拆读」，先读再写。
