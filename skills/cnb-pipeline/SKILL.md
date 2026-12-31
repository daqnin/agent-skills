---
name: cnb-pipeline
description: 编写、修改、审查 .cnb.yml，诊断构建失败并优化性能，分析长日志与 NPC 推理轨迹
requires:
  bins: [node]
  files: [scripts/expand-cnb-yml.mjs, scripts/vendor-js-yaml.mjs]
---

# CNB 流水线配置与诊断

> 项目有 `.cnb.yml` 既有约定、`CONTRIBUTING` 或其它明确说明时，一律以项目规定为准。

## 事实来源（重要）

**平台知识现查官方文档**。字段名、内置任务参数、事件适用性、变量清单、构建节点规格、插件用法，
一律用 `cnb-docs` skill 现查。

**判据留主干；模式、语法、插件、诊断的操作细节放 `references/` 按需读**，「模式判定」一节列每册的读取时机。

- **先看后写**：写 `.cnb.yml` 前先查文档，字段和事件名以文档原文为据。
- **以文档为准**：配置与本文不符时信文档。发现本文或分册与文档对不上，**回报给用户**，
  不动手改（改不改、改哪几份由用户定）。
- **取值都是占位**：文中镜像名、架构标签、插件名、内置任务参数都是示意，不是约定，
  落笔前按文档取实际值。

## 模式判定

按触发条件定位该走哪条流程、该读哪一册；主干只留判据，操作细节都在分册里。

- **写/改流水线** → 「配置工作流程」（主干）
- **这一步该用什么任务（脚本 / 插件 / 内置 / NPC）** → 「任务选型」（主干）→ `references/npc-tasks.md`
- **定时任务（crontab）配置与排查** → `references/crontab.md`（分支限定、同步机制、负责人、触发管控）
- **失败/报错/慢/优化** → 「诊断工作流程」（主干）→ `references/diagnose-guide.md`
- **耗时分析 / NPC 推理轨迹**（"时间花在哪 / 轨迹是否合理 / 有没有跑歪"，CI 日志 / 会话日志 / 慢命令）→ `references/log-duration-analysis.md`
  - 耗时取 `duration`、命令间隔按残差单列
  - 输出轨迹要素与可视化；先判合理性再归因，给出「合理 / 跑歪」结论
  - 有模型轮次时给三层占比
- **选节点/调度/自托管 Runner 排查** → 「自托管构建机」（主干）→ `references/self-hosted-runner.md`
- **管理员调整 Runner 工作区或节点容量**（`runner-config.json`、`maxWorkspacePerGit`、`usageLimit`）→ `references/runner-config.md`
- **流水线、阶段或任务互斥与排队**（`lock`）→ `references/syntax-reference.md`「锁与并发控制」
- **写 `type` 内置任务** → `references/builtin-tasks.md`
- **要 AI 干活 / 配 NPC 事件 / 写 `npc:go` / 审查·诊断·总结·判断类步骤** → `references/npc-tasks.md`
- **写 `env`/`imports`/`exports`/变量取值** → `references/env-variables.md`
- **字段易错点、结构骨架、三链语义取值** → `references/syntax-reference.md`
- **搜插件市场、生成插件任务配置** → `references/plugin-search.md`
- **复用、多模块编排、套现成模式** → `references/best-practices.md`

## 任务选型（写每个 Job 前先判）

**判据能预先写死 → 脚本；要看了才知道 → `npc:go`。**

入口是人的（Issue / PR 里提需求、问问题、要审查、要改代码）→ 不写业务脚本，配 NPC 事件 + `npc:go`，
角色定义放 `.cnb/settings.yml`，并默认异步：让人在评论区慢慢干，别塞进 `push` / `crontab` 同步跑。
平台内置任务、插件市场能解决的不上 NPC；无人值守、下游要接结果、批量跑这类才把 `npc:go`
放进流水线同步执行（给足 `timeout`）。

混合编排是常态：脚本做确定性部分，`npc:go` 做决策部分，别揉进一个长 `script`。

完整决策树、同步/异步对照、反模式表、何时不该用 NPC、三种入口写法、权限与安全红线，全在
`references/npc-tasks.md`，不在这里重写。

## 配置工作流程

按序执行（前四步**先看后写**，第五步**落笔**，落笔时每个平台事实都带文档出处）：

1. **先问需求** — 明确触发分支、事件、构建语言/环境、构建步骤、特殊需求。信息充足可直接生成。
   需求里带「审查 / 诊断 / 总结 / 判断 / 让 AI 看看」这类语义时，逐 Job 先走一遍「任务选型」。
2. **先读现状** — 修改场景下先读 `.cnb.yml` 与 `.ci/` 目录；带 `include` 或 `!reference` 时用脚本展开成完整配置再看：

   ```bash
   node scripts/expand-cnb-yml.mjs --repo <组织/仓库> [--ref <分支>] [--path .cnb.yml]
   ```

   文件按当前登录 cnb 的个人权限加载（跨仓库 include 同样按个人权限），未处理 `allow_` 系列属性。
   脚本只做静态展开（`include` + `!reference`，合并规则：先合入被引入文件、自身配置覆盖、数组拼接），
   不解析变量、分支/事件命中与插件默认参数；没有脚本时按同样规则手动读文件并逐层展开 `!reference`。
   展开结果与预期不符时，**以 CNB 官方文档说明为准**（用 `cnb-docs` 查证），
   最终以流水线实际配置为准。
3. **查文档** — 事件名、字段、变量、节点规格这类平台事实，先让 `cnb-docs` 现查官方文档，
   **拿不准就查，写之前先有文档原文**。
4. **插件查证** — 需要插件任务（`image` + `settings`）时按 `references/plugin-search.md` 走：
   搜索插件市场 → 读插件 README → 生成配置片段，`settings` 参数以插件 README 为准现取。
5. **套骨架生成** — 按 `references/syntax-reference.md`「结构骨架」生成完整可运行的配置。
   字段名、事件名、变量名、插件 `settings` 参数都取自第 3、4 步查到的文档原文，不凭记忆写；
   不确定的那个值在落笔前补查一次，写完不回头核对。
6. **解释要点** — 简要说明关键部分。

## 诊断工作流程

两种模式：**🔧 失败诊断**（根因分析 + 修复）｜**⚡ 性能优化**（瓶颈分析 + 加速）。
失败 + 慢并存时，先诊断失败，再附耗时分析。依赖 `cnb-api` 查构建状态、下载日志。

1. **取数据** — 失败诊断用 `cnb pulls get-ci-logs`（自动定位失败构建，可用 `--sn` 指定）；
   性能优化先取 Stage 耗时与慢 Stage 日志（如 `cnb pulls get-ci-timing`）。
   需指定构建号时，取 `cnb pulls check-status` 的 `target_url` 末段作为 `--sn`，
   也可从构建链接的 `/-/build/logs/{sn}` 片段取，或 `cnb build get-build-logs` 查历史构建。
   只有构建链接、没有 PR 时 `pulls get-ci-logs` 用不了，走 `build get-build-status` → `build get-build-stage`；
   单段日志被平台截断（102400 上限）时用 `build build-runner-download-log` 取全量。
2. **先判后修** — 对照失败构建实际使用的提交和配置定位根因；没有失败 Stage 时，先看构建详情的配置或准备阶段报错。
   配置相关问题用 `cnb-docs` 查官方文档。**修根因，不降低检查要求**：不得为让 CI 变绿而新增 `allowFailure`、
   用 `ignoreError` 跳过失败引用、跳过检查或吞掉退出码。确认目标文件缺失后，若能唯一确认替代文件就只修引用并校验；
   否则保留失败，在 PR 评论里给出构建链接、引用位置和目标路径，请维护者确认新地址或是否应删除引用。
   报错索引、排查步骤和评论示例见 `references/diagnose-guide.md`。
3. **顺手沉淀** — 诊断发现可改进项时，只完善与本次失败直接相关的现有 skill，且须用户明确要求；
   项目里已有该 skill 不等于自动授权。不新建、不跨主题扩张，新建 skill 单独走任务。
4. **推送即收工** — 修复 CI 报错并推送后**立即结束**，不 `sleep`、不轮询 `check-status`；CI 失败由平台事件唤起 NPC。

**失败类型判定**（关键词对照表）、**性能优化要点**
（瓶颈日志特征、并行空间判断）、**报告模板**与**注意事项**，见 `references/diagnose-guide.md`。
多 Stage 失败时先追最早的相关报错，不把下游汇总当根因；长日志从末尾查起，必要时向前回溯
（耗时分析按 `references/log-duration-analysis.md` 全量读）。

---

## 自托管构建机

自定义构建机把自有物理机/虚拟机接入平台作为构建节点。**接入后的配置限制、平台识别与问题排查
见 `references/self-hosted-runner.md`**；新增节点等一次性接入操作用 `cnb-docs` 查官方文档。

排查前先从构建日志的 `Platform detection results:` 认出 Runner 类型。

---
