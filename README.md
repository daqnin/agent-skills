# Agent Skills

可复用的 Agent 技能集合。每个技能都遵循 Agent Skills 目录规范，以独立的
`skills/<skill-name>/SKILL.md` 作为入口，并按需附带 `agents/`、`references/`、
`scripts/` 和 `assets/` 资源。

## 技能

| 技能 | 用途 |
| --- | --- |
| [`build-portable-chrome`](skills/build-portable-chrome/SKILL.md) | 从 Google 官方离线安装包制作 Windows Chrome 免安装版并生成 ZIP |
| [`build-portable-netsarang`](skills/build-portable-netsarang/SKILL.md) | 制作无需管理员权限的 Windows Xshell/Xftp 便携包，并验证数据隔离与完整性 |
| [`dev-toolchains`](skills/dev-toolchains/SKILL.md) | 按需配置 Windows 和 macOS 开发工具、编辑器、本机集群和 RustDesk 远程桌面，迁移缓存和应用数据 |
| [`itinerary-pdf-sheet`](skills/itinerary-pdf-sheet/SKILL.md) | 将多份行程单裁切、排序并拼成带十字裁切线的 A4 横向打印页 |
| [`tailscale-manual-start`](skills/tailscale-manual-start/SKILL.md) | 在 Windows 上将 Scoop 版 Tailscale 设为开机不自启、点击快捷方式按需启动，并在 Scoop 更新后保留设置 |
| [`firecrawl-knowledge-ingest`](skills/firecrawl-knowledge-ingest/SKILL.md) | 抓取多页文档站、帮助中心与 API Reference，并导出为本地 Markdown 或 JSON |
| [`cnb-api`](skills/cnb-api/SKILL.md) | 调用 CNB 平台 API，操作仓库、Issue、PR、流水线、制品库等资源 |
| [`cnb-docs`](skills/cnb-docs/SKILL.md) | 查询 CNB 平台官方文档 |
| [`cnb-repo-knowledge-base`](skills/cnb-repo-knowledge-base/SKILL.md) | 检索指定 CNB 仓库的知识库 |
| [`cnb-version`](skills/cnb-version/SKILL.md) | 查询 CNB 线上版本，解读版本号、构建提交和构建日期 |
| [`cnb-code-commit`](skills/cnb-code-commit/SKILL.md) | 按需求修改代码、提交推送并创建或修订 PR |
| [`cnb-code-review`](skills/cnb-code-review/SKILL.md) | 评审 PR 代码变更 |
| [`cnb-pipeline`](skills/cnb-pipeline/SKILL.md) | 编写、诊断和优化 CNB 流水线配置，分析构建日志和 NPC 推理轨迹 |
| [`cnb-npc-help-npc`](skills/cnb-npc-help-npc/SKILL.md) | 搜索并召唤 CNB NPC 角色协同工作，识别并读取未知链接 |
| [`cnb-upload-attachment`](skills/cnb-upload-attachment/SKILL.md) | 上传附件到 Issue 或 PR |
| [`cnb-text-path-converter`](skills/cnb-text-path-converter/SKILL.md) | 将 CNB 文本中的相对路径转换为绝对路径 |
| [`cnb-tapd-resource-fetcher`](skills/cnb-tapd-resource-fetcher/SKILL.md) | 获取 TAPD 需求、缺陷、任务和迭代 |

CNB 技能同步自 <https://cnb.cool/cnb/skills/cnb-skill>，初始整合时间为 2026-11-13，
当前对应上游 `main` 分支的提交 `603a7bc164936a25a5db452a7d73e4b2c9c8c283`（2026-12-28）。
Firecrawl 技能同步自 <https://github.com/firecrawl/firecrawl-workflows>，初始整合时间为
2026-12-16。
第三方归属和许可证见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

### CNB 技能前置条件

使用 `cnb` 命令的技能需要 CNB CLI。可通过 npm 安装。

```bash
npm install @cnbcool/cnb-cli -g
```

在本机可用 `cnb login` 登录，用 `cnb status` 检查登录状态。
`cnb-tapd-resource-fetcher` 直接使用 CNB 平台注入的 `CNB_API_ENDPOINT` 和 `CNB_TOKEN`。

`cnb-pipeline` 展开流水线配置和 `cnb-text-path-converter` 转换链接时需要 Node.js。
安装时请保留各自的 `scripts/` 目录。

### Firecrawl 技能前置条件

`firecrawl-knowledge-ingest` 需要设置环境变量 `FIRECRAWL_API_KEY`，用于调用 Firecrawl
托管服务抓取和导出文档站。

## 目录规范

```text
.
├── README.md
└── skills/
    └── <skill-name>/
        ├── SKILL.md
        ├── agents/
        ├── references/
        ├── scripts/
        └── assets/
```

技能名使用小写字母、数字和连字符；`SKILL.md` 的 YAML frontmatter 必须包含与目录名一致的
`name`，以及能明确说明能力和适用场景的 `description`。详细流程放入按需读取的
`references/`，确定性操作放入可执行的 `scripts/`。

## 使用

将需要的技能目录复制到所用 Agent 的技能目录。例如，对项目级 Codex 技能：

```powershell
Copy-Item -Recurse .\skills\build-portable-chrome .agents\skills\
```

使用前先阅读对应技能的 `SKILL.md`。涉及第三方软件、许可证或本机数据的技能，应遵守技能内
定义的边界，不要把厂商二进制、个人注册信息或本机连接配置提交到此仓库。

## 作为技能仓库导入

本仓库按 `skills/<skill-name>/SKILL.md` 组织，`SKILL.md` 的 YAML frontmatter 至少包含单行
`name` 与 `description`，也可以按需增加 `requires` 等兼容字段。这套结构同时被 CC Switch 与
Codex 识别，**目录和核心元数据本身不需要改造**；差别在于两者如何把仓库拉下来。

### CC Switch（添加自定义仓库）

| 字段 | 值 |
| --- | --- |
| Repository URL | `daqnin/agent-skills` |
| Branch | `main` |
| Skills path | 留空（CC Switch 递归扫描归档里所有 `SKILL.md`） |

一键导入深链：

```text
ccswitch://v1/import?resource=skill&repo=daqnin/agent-skills&branch=main
```

若界面要求填写子目录，填 `skills`。

**仓库必须是公开的**：CC Switch 用
`https://github.com/{owner}/{name}/archive/refs/heads/{branch}.zip` 直接下载归档，请求不带任何认证头，
私有仓库会被 404 拒绝。保持私有时，改用 Skills 页面的「从 ZIP 安装」或「从本机导入」。
另外归档体积有上限，所以大体积产物不要提交：`releases/` 已由 `.git/info/exclude` 本地排除。

### Codex / Codex++

Codex++ 是 Codex 桌面端的增强启动器，技能仍由 Codex 从 `$CODEX_HOME/skills/<skill-name>/`
（默认 `~/.codex/skills/`）读取。官方 `skill-installer` 支持从仓库安装，**包括私有仓库**：

例如，安装全部 CNB 技能：

```powershell
$env:GITHUB_TOKEN = "<你的 GitHub PAT>"
python "$HOME\.codex\skills\.system\skill-installer\scripts\install-skill-from-github.py" `
  --repo daqnin/agent-skills `
  --path skills/cnb-api skills/cnb-code-commit skills/cnb-code-review `
  skills/cnb-docs skills/cnb-npc-help-npc skills/cnb-pipeline `
  skills/cnb-repo-knowledge-base skills/cnb-tapd-resource-fetcher `
  skills/cnb-text-path-converter skills/cnb-upload-attachment skills/cnb-version
```

它经 `api.github.com/repos/{repo}/contents/...` 取文件，读取 `GITHUB_TOKEN` 或 `GH_TOKEN`；公开仓库
可省略 token。也可以在 Codex 对话里直接给出路径
`https://github.com/daqnin/agent-skills/tree/main/skills/build-portable-netsarang` 让安装器处理。

手动方式：把每个技能目录整体复制到 `~/.codex/skills/`（目录内必须**直接**含 `SKILL.md`），重启
Codex++ 后生效。

### 兼容性约束

- 每个技能目录直接含 `SKILL.md`；CC Switch 扫到含 `SKILL.md` 的目录即停止向下一层，不要再嵌套技能。
- frontmatter 的 `name` 与目录名一致、≤ 100 字符；`description` 单行、≤ 500 字符。缺失时
  CC Switch 会用目录名兜底。
- 仓库根目录不要放 `SKILL.md`，否则递归扫描会在根目录就结束。
- 不要把凭据、厂商二进制、他人授权字段或大体积产物提交进仓库（归档会被两个工具整体下载）。

## 校验

新增或修改技能后，检查目录名、frontmatter、引用链接和脚本语法，并确认仓库中没有临时产物、
凭据或私有数据。
