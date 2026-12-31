# CNB 流水线语法参考

> 本文件只写**易错点**：哪里容易配错、配错了会怎样。
> 字段全表、事件全表、默认值一律用 `cnb-docs` 现查官方文档。

## 结构骨架

配置层级：**分支 → 事件 → Pipeline → Stage → Job**。字段全表查官方语法手册（`cnb-docs`）。
骨架只列形状，事件名、节点规格、插件参数等取值现查文档：

```yaml
<branch>:                          # main / "feature/*" / "$"(兜底)
  <event>:                         # 事件名与适用场景查官方触发规则文档
    - name: <pipeline-name>
      # runner:                    # 可选；默认核数与可选节点规格查官方构建节点文档
      #   cpus: 8
      #   namespace: group         # 自托管构建机：与 tags 成对配置（见 self-hosted-runner.md）
      #   tags: [mac, arm64]
      docker:
        image: node:20             # 或 build (Dockerfile) 或 devcontainer
      services:
        - docker                   # Docker-in-Docker
      env:
        KEY: value
      imports:
        - https://cnb.cool/<org>/<secret-repo>/-/blob/main/secrets.yml
      stages:
        - name: step1
          script: echo hello       # 脚本任务
        - name: step2
          type: <分类:任务名>       # 内置任务，如 cnb:trigger
          options: { ... }
        - name: step3
          image: plugins/docker    # 插件任务
          settings: { ... }
      failStages: [...]            # stages 失败时执行
      endStages: [...]             # prepare 成功后，无论 stages 成功或失败均执行
```

### Stage 执行语义（三条链）

- **`stages`（主链）**：顺序执行，任一失败即中断，跳转 `failStages`；**影响流水线状态**。用于构建、测试、部署。
- **`failStages`（失败链）**：仅当 `stages` 有失败时执行；**影响流水线状态**。用于失败通知、回滚、清理。
- **`endStages`（收尾链）**：`prepare` 成功后，无论 `stages` 成败均执行（在 `stages`/`failStages` 之后）；
  **不影响最终状态**。用于清理临时文件、归档日志。

成功/失败要发不同消息时：失败通知放 `failStages`，「仅成功时才发的通知」放 `stages` 末尾，
成功通知放 `stages` 最后一个任务。`endStages` 失败时也会执行，不放通知。

### Pipeline 字段易错点

- **`runner` 默认即可**：默认 8 核 16G；需要指定架构/核数时才写。
  节点标签与核数范围以官方文档为准。
- **`runner.namespace: group` 与 `runner.tags` 成对配置**，见 `self-hosted-runner.md`。
- **`docker` 三选一**：`image` / `build`（Dockerfile，自动缓存）/ `devcontainer`；
  不写则用平台缺省镜像，缺省值以官方文档为准。
- **`lock`**：先按需要保护的范围选择 Pipeline、Stage 或 Job，见下方「锁与并发控制」。
- **`imports`**：密钥仓库走 https 绝对路径；Pipeline 级对全部 stages 生效，Stage 级只对当前 Stage 生效——
  只有某个 Stage 要用的密钥在 Stage 级引用。
- **分支与事件的归属**：`issue.*` / `tag_push` / `tag_deploy.*` / `vscode` / `auto_tag` 与分支无关，
  写在 `$` 兜底分支下；`crontab` 写在具体分支名下；`issue.comment@npc` / `pull_request.comment@npc`
  按角色名写在 `$` 或具体角色名下。

### Stage 字段易错点

- **缩进一律空格**；分支名含特殊字符时用引号包裹，如 `"feature/*"`。

- `image` **只覆盖镜像**，不覆盖 `build`/`devcontainer` 等其他构建环境写法。
- `retry`、`timeout`、`allowFailure`、`ifModify`、`ifNewBranch`、`if` 都可写在 Stage 上；
  其中 `ifModify`、`allowFailure` 支持变量替换。
- **`scripts` 不等于 `script`**：脚本任务用 `script`（单条或多行），多命令写在一个 `script` 里即可。

### jobs 写法

同一个 Stage 下 `jobs` 可用**数组**（每项 `name` + 任务体）或**对象**（key 即 job 名），
两种写法语法上都成立，各自的执行顺序以官方语法手册为准。

> **Job 并行按需取用**：本 skill 聚焦串行配法，
> 有并行诉求时按「诊断」一节先确认瓶颈，再照官方文档落笔。

### 锁与并发控制

选能覆盖共享操作的最小范围：整条流水线互斥用 [Pipeline](https://docs.cnb.cool/zh/build/grammar.html#pipeline-lock)，多个任务必须一起互斥用 [Stage](https://docs.cnb.cool/zh/build/grammar.html#stage-lock)，只锁一个任务用 [Job](https://docs.cnb.cool/zh/build/grammar.html#job-lock)。字段、默认值、单位和完整语法见对应官方文档。

- **按共享目标选 `key`。** 同仓库的竞争方显式用同一个键；不同仓库不能靠这把锁协调。父层持锁时，子层不要再申请同一个键，避免等自己释放。锁的有效期应覆盖受保护操作。长操作先核对部署版本支持的有效期上限；若上限覆盖不了操作，不要只靠增大 `expires` 保证互斥。
- **`wait` 默认 `false`，锁被占用时直接失败。** 需要排队时显式写 `wait: true`，并按需配 `timeout`；Pipeline、Stage、Job 三层一致。
- **部署不能中断时，不开 `cancel-in-progress`。** Pipeline 层只有在旧部署允许被替代时，才用 `wait: true` 和 `cancel-in-wait: true` 丢弃排队项；如果每次都必须执行，就等待但不丢弃。不要把流水线级的取消配置套到 Stage 或 Job。

**Job 锁：构建可并发，只让写入同一个目标的发布任务互斥。**

```yaml
main:
  push:
    - name: build-and-publish
      stages:
        - name: build
          script: ./build.sh
        - name: release
          jobs:
            - name: publish
              lock:
                key: publish-shared-target
                wait: true
              script: ./publish.sh
```

### include 与 !reference

- **合并规则**：数组追加，对象同名键后者覆盖，本地优先（细节见官方简化配置文档）。
- **引用源 key 以 `.` 开头**（如 `.docker-config`），否则会被当成分支名。
- **`!reference` 只取值**，不支持 `<<:` 合并展开；要合并展开只能用同文件内的 YAML 锚点 `&`/`*`。
- `!reference` 可多级取值：`!reference [.wecom, warrior_robot]`。
- 实战模式（`.ci/` 拆分、模板继承、跨仓库 include）见 `best-practices.md`「复用机制」「多模块编排与 Monorepo」两节。

### 数据卷缓存

`docker.volumes` 支持写时复制 / 读写 / Pipeline 内共享 / 只读几种模式。
**模式后缀与「能不能并发」以官方缓存文档为准**，并发流水线下最容易暴露问题。

### 变量替换

支持 `$VAR` 的字段清单见 `env-variables.md`「变量替换」；用 `\$` 阻止替换。
