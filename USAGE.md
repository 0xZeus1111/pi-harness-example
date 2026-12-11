# 使用手册：pi Coding Harness

简体中文 | [README](README.md) | [English README](README.en.md) | [设计原理 docs/design.md](docs/design.md)

这本手册只管"怎么用"：装好、走完第一个任务、日常对话、排障、定制。设计原理（"凭什么这样搭"）全部在 [`docs/design.md`](docs/design.md)，读法：

- 只想知道每天怎么用：§1–§3，约十分钟
- 被闸门拦了或想排查：§4
- 想知道自己的权责边界、想定制：§5–§6；§7 是验收清单

贯穿全书的一条纪律：**界面是对话，不是命令行。** 文中命令要么是 agent 在会话里替你跑的（你随时可亲手复跑对账），要么确实需要你本人在终端做（会标明）。

## 1. 安装

Day-1 四步，只有第一步需要你在终端亲手做，其余全是对话：

```mermaid
flowchart LR
    A["① 终端：npx 一行安装<br/>白名单安装，不动你的文件"] --> B["② 重启 pi 会话<br/>5 扩展自动加载，状态块出现"] --> C["③ 对 pi 说：配考卷<br/>checks.tsv 它起草、你拍板"] --> D["④ 对 pi 说：跑自测<br/>全链路真实验证装好了"]
```

**你亲手做（终端，pi 会话外）：**

```bash
npx -y pi-coding-harness /path/to/你的项目
```

（离线备用：clone 本仓后 `bash pi-coding-harness/tools/install.sh /path/to/你的项目`，与 npx 入口同源同语义；npx 一行需 v0.1.3 发布后生效。）

安装器按白名单只拷机构文件，保证四条：既有文件永不覆盖（已有 AGENTS.md 则模板规约并存为 `AGENTS.harness.md` 供人工合并）；`.gitignore` 只追加运行态三行；考卷与记忆从零开始（起步版验证矩阵 + 空 memory.tsv，你的坑由"记坑"自己长出来）；幂等可重跑，非 git 仓库直接拒绝。

前提：git 仓库、pi ≥1.5.2、node ≥22.6（仅 `.ts` 语法闸门需要）。

**重启 pi 会话。** 五个扩展自动加载。生效后每轮对话开头出现一段 harness 状态块：验证矩阵几项、基线快照时间、当前任务还剩几个未勾选项。

**对 pi 说第一句话（配置）：**

> 读我项目的技术栈和测试命令，把 `.harness/checks.tsv` 考卷填好。

它根据你的技术栈推断该跑哪些验证，起草清单给你逐项确认后才落笔（考卷属于 `.harness/` 配置，按纪律必须你点头）。典型条目：

```
go-test	go test ./...
lint	npm run lint
```

**验证装好了（对 pi 说）：**

> 跑一下 harness 自测。

它执行 `bash tests/harness_test.sh`：二十多组测试在临时工程里把全链路真实走一遍（建仓库、触发每个闸门、连"拦截器本身坏了"都测）。全绿才说明这套是真能拦、真能判的。

可选两件，都对 pi 说："把验收测试目录加进必交清单"（TDD 硬闸门）、"把 `terraform apply` 加进禁区"。另推荐终端装 `pi install npm:pi-subagents`：qa / code-reviewer 独立验收层靠它运行，不装则那一层只是文档。

## 2. 第一个任务（走查）

用一段对话流走完整个闭环。场景：一个 Go HTTP 服务，把重复的输入校验抽成独立包。先看全图，细节逐节展开：

```mermaid
sequenceDiagram
    autonumber
    participant U as 你
    participant Ag as Agent
    participant G as 闸门
    U->>Ag: propose：把重复输入校验抽成独立包
    Ag-->>U: 六段式规格 + 待确认清单
    U->>Ag: 逐条回复清单（= 审批 1）
    Note over G: HC-GATE：未勾项存在时，源码 edit/write 被拦（文档不受限）
    U->>Ag: 开工
    Ag->>G: 拍基线 → 先写会失败的测试（红）→ 实现（绿）→ 期间只跑最窄验证
    Ag->>G: 说收口 → deliver.sh 逐环节 fail-fast（环节契约单源在 scripts/deliver.sh 头注释）
    G-->>Ag: 任一红 → 阻塞 + 回灌警告，续跑修复
    Ag-->>U: 固定四段报告（完成/改动/验证记录/未完成项）
    U->>G: 亲手复跑 deliver.sh，看退出码（= 审批 2，不必相信转述）
    U->>Ag: 通过，提交并归档
```

### 2.1 你说："propose：把重复的输入校验抽成独立包"

agent 起草任务规格（`.harness/tasks/current.md`），六段式：背景、需求描述、接口契约、验收标准、Diagnostics、Human Confirmation 清单，并把需要你拍板的问题列成待确认清单（比如"旧调用点一并迁移还是保留兼容层？"）。

两条硬纪律（原理见 [docs/design.md](docs/design.md)）：**需求描述只写 WHAT**，禁带实现层信息；**Diagnostics 节必填**（要素清单唯一出处 `.harness/tasks/task-template.md`，此处不复述），缺节或空节 deliver 直接阻塞。

### 2.2 你逐条回复清单（人工审批 1）

从这一刻起有闸门替你把关：只要规格里还有未勾选的待确认项，agent 对源码文件的 edit/write 就被 harness-guard 拦下（文档编辑不受此限）。已勾选的行必须带"用户回复：……"的证据，agent 凭空勾的、你没有回复的都不算，缺失即阻塞交付。机制边界见 [docs/design.md](docs/design.md)。

### 2.3 你说："开工"

之后 agent 自己完成这几步，你在会话里看得见每个工具调用：

1. **拍基线**：`bash scripts/baseline.sh snap`，记下当前哪些检查本来就是红的，旧账不算到新改动头上
2. **先写会失败的测试**（红→绿→重构）；验收测试路径钉在必交清单里，缺测试文件收口直接阻塞
3. **干活期间只跑最窄验证**（单测试/单套件），全量只在收口跑
4. **收口一条命令**：说"收口"，它跑 `bash scripts/deliver.sh`，六环节依次过闸，真实输出长这样（来自一个 3 列 checks.tsv 的示例项目，仅省略 git 文件列表行）：

   ```console
   $ bash scripts/deliver.sh
   == 1/6 审批与合规预检（秒级；不过则不浪费任何构建/测试时间）==
     ✅ 无 current.md（Direct 模式或无需审批）
     ✅ 无 append-only 声明（.harness/append-only.txt 空或全注释）

   == 2/6 构建面（可选：.harness/build-step.sh 填入命令即启用，失败=阻塞）==
     （未声明构建面：跳过——按需填 .harness/build-step.sh，纯注释=未启用）

   == 3/6 验证闸门（单次全量，状态文件复用给 4/6 回归对比）==
     ✅ verify：4 项通过 / 0 失败

   == 4/6 回归对比（baseline check，复用 3/6 状态文件）==
   ==> 无新增回归，交付放行（exit 0）

   == 5/6 变更摘要与验证指纹缓存 ==
     ✅ 验证指纹已缓存（.harness/verify-cache，harness-stop 据此去重）

   == 6/6 结论 ==
   ==> deliver 通过：可交付（exit 0）
   ```

   顺序本身就是成本：审批和合规是秒级文本判定，放在最前——旧版先烧完分钟级全量才被审批拦下，实测后改掉了（原理见 docs/design.md）。漏了这步，停下前 harness-stop 也会自动补验
5. 撞上禁区命令当场被拒或弹框；遇到该你决策的，停下来问

### 2.4 它交付，你验收（人工审批 2）

报告固定四段：完成了什么、改了哪些文件、真实执行过的验证、没完成验证的部分（不许静默跳过）。**抽查方式就是跑同一条命令**：你亲手 `bash scripts/deliver.sh`，退出码 0 就是通过，不需要相信它的转述。

### 2.5 你说："通过，提交并归档"

这批变更连同同步更新的规则、脚本、文档一次 commit；`current.md` 移入 `.harness/tasks/archive/`，绝不静默覆盖旧档。

### 2.6 收尾两件小事

**复盘**：对 pi 说"用人话讲一遍这次改了什么、为什么、代价是什么"。讲不顺的地方，就是下一个维护者读不懂的地方。

**记坑**：踩了坑说一声"记坑"。agent 以五段式（字段定义单源在 `scripts/memory.sh` 头注释）写入 `.harness/memory.tsv`，其中 Detection 是可执行命令，自动注册进验证矩阵——同类改动再犯，deliver 直接阻塞。

### 2.7 到这里你就知道"完成"是什么意思

`verify.sh` 退出码 0，加真实执行记录，才算完成。agent 宣布完成不算，你感觉它做完了也不算。

## 3. 日常：你会说的话

| 你说 | agent 触发 | 之后发生什么 |
|---|---|---|
| propose / 写方案 / 拆任务 | propose skill | 起草六段式规格 + 待确认清单，停等审批 1；复杂方案走任务分解 |
| 想被拷问 / 压力测试这个想法 | grill-me skill | 设计访谈，每个岔路问你，产出交接物喂给 propose |
| 开工 / 实现 / 加个功能 | implement-feature skill | 走 §2.3 全流程：基线、红→绿、闸门、报告 |
| 修 bug / 测试挂了 / 报错了 | fix-bug skill | 先复现、先写会失败的回归测试、围绕证据修 |
| review / 审查 / 看看这个 diff | review + code-reviewer | Iron Law 评审（症状→后果→修法，P0–P3），只 REJECT 不改码 |
| 记坑 | memory.sh | 五段式入库，Detection 自动进验证矩阵 |
| 回到第 N 回合 / 撤销改动 | /restore（harness-checkpoint） | 列回合给你看，确认后恢复该回合快照（含新建文件） |
| 跑自测 / 跑 deliver / 抽查一下 | tests / deliver.sh | 真实执行并回报，你可亲手复跑对账 |
| 并行 / 高风险 / 跨会话多任务 | plan-execute skill | 纵向切片 + wave 纪律：写集不重叠，每波收口 |
| 架构深化评估 | improve-codebase-architecture | 产出评估不实施，**仅人触发** |

`/restore` 是扩展注册进 pi 斜杠菜单的命令；其余是自然语言触发词。没装 pi-subagents 时 review 一行退化为 skill 自审，日常闭环不受影响。

## 4. 卡住了，查这里

先对号，再往下翻对应条目：

```mermaid
flowchart TD
    Q{"卡在哪？"}
    Q -->|"编辑源码被拦"| S1["→ 条目 1：HC 未勾齐"]
    Q -->|"deliver 红在 1/6"| S2["→ 条目 1：审批证据缺失 / 纯追加违规"]
    Q -->|"deliver 红在 2/6"| S3["→ 条目 2：构建面钩子"]
    Q -->|"deliver 红在 3/6"| S4["→ 条目 4：verify 单项，--test 窄重跑"]
    Q -->|"deliver 红在 4/6"| S5["→ 条目 3：新增回归，修码或重拍基线"]
    Q -->|"弹了确认框"| S6["→ 条目 7：ask 禁区命中，放行是设计"]
    Q -->|"想撤销 / 回退"| S7["→ 条目 8：/restore"]
    Q -->|"CI 与本地不一致"| S8["→ 条目 5：git 环境差异"]
```

**"edit 被拦截 / 编辑源码需要确认"。** 先查：`cat .harness/tasks/current.md`，看 Human Confirmation 节有没有未勾项。解法：回会话逐条回复，让 agent 记录"用户回复"后勾选。只想改文档的话，文档编辑不受 HC-GATE 限制，看拦截提示第二行的原因。别去改 guard 源码——那正是它防的行为。

**deliver 红在构建面（2/6）。** 查 `cat .harness/build-step.sh`：这个钩子默认纯注释（未启用），启用后任何非注释命令失败都阻塞。把命令修对，或注释回去。

**deliver 红在回归对比（4/6）。** 报的是"基线原本通过、本次新增失败"。对报出的检查名单独跑一遍（`bash scripts/verify.sh --test <名>`）：真回归就修代码；环境波动（工具链升级之类）确认后重跑 `bash scripts/baseline.sh snap` 更新基线。别改 checks.tsv 放行——那是改考卷。

**verify 某项红了但你认为不该红。** `bash scripts/verify.sh --test <名>` 单项重跑定位。确属误报，改 checks.tsv 对应行；这是考卷变更，需要你确认（§5）。

**用例在 CI 红、本地绿（或相反）。** 典型根因是宿主机 git 配置差异（quotePath、仓库没配 `user.name/user.email`）。新仓库先配好 git identity；测试套件对已知环境依赖已自带显式处理。

**node 太老。** 低于 22.6 时 `.ts` 语法检查会报"node 版本过旧"，升级即可；该项红不影响 harness 主流程（独立闸门）。

**被禁区弹了确认框。** ask 类规则（`git push`、`sudo`）命中时弹原生确认框，你同意就放行，这是设计不是 bug。加自己的禁区见 §6。

**想回到几步之前。** 对 pi 说 `/restore`，选回合确认后恢复未提交改动（不碰提交历史）。restore 执行前会自动先存一次当前快照，防手滑。

**GIF 重录和文档截图不一致。** 正常的：真实模型调用，每次行为不同。要"每次都一样"只能脚本回放，那就成了假实录。

## 5. 你的责任边界

**两道审批是你的，不能外包。** 审批 1 = HC 清单逐条回复（给答案，不是点"同意"）；审批 2 = 读报告、抽查、决定收不收。"通过"这个词只能你说。

**`.harness/` 配置是考卷，改它要过你。** checks.tsv、required-files.txt、forbidden.txt、append-only.txt、memory.tsv 的增删改未经确认属于禁区（harness-guard 有对应拦截）。让 agent 自己改验证矩阵，等于让考生改答案。

**风险分层决定它何时必须问你**——文件数是信号不是规则，一个文件的 auth 改动也是高风险：

```mermaid
flowchart LR
    OP["agent 要动手"] --> R{"风险？"}
    R -->|"低：读码/写文档/生成测试"| A["直接做"]
    R -->|"中：改业务代码/配置/装依赖"| B["做完在报告里说明"]
    R -->|"高：DB迁移/删文件/生产/密钥/钱/公开契约"| C["动手前必须问你<br/>guard ask/deny 兜底"]
```

**四条禁区**（未经你确认禁止）：破坏性动作（`rm -rf`、force push、reset --hard、动 secrets）；删失败测试或改测试迁就坏实现；静默改 `.harness/` 配置；把需求级缺陷藏在实现里顺手修（正确动作：打回 propose 重议）。

## 6. 深度定制

**6.1 验证矩阵**：每行 `名称<TAB>命令[<TAB>模式]`，`#` 行注释，命令以仓库根为工作目录。加新检查先"空跑看基线"：本来就红的进 baseline 记账，别让新闸门背旧账。silent/cache 模式的语义详见 [docs/design.md](docs/design.md) 与 checks.tsv 头注释。

**6.2 必交文件与禁区清单**：required-files.txt 一行一个 glob（deliver 先做存在性检查，缺即阻塞且不浪费构建）；forbidden.txt 一行一条正则，非法正则只跳过该行并告警。

**6.3 防复发检测**：memory.tsv 的 Detection 列是可执行命令，写入即成为 verify 的一项检查。给项目加检测宁可窄而准：只扫本次变更触碰的文件，全仓 grep 容易撞上示例代码和历史误写。

**6.4 多语言诊断**：`bash scripts/diag.sh --languages` 看支持的扩展名；加新语言写 `.harness/diag.tsv`（扩展名、检查器、命令），缺检查器时明确提示，不冒充通过。

**6.5 计时与开关**：`VERIFY_TIMING=1 bash scripts/verify.sh` 逐项计时（慢先量化再优化，别猜）；`SYNC_REPO` 供跨仓同步场景，不设则跳过。

**6.6 重录 demo**（模板仓专用）：`bash tools/record-demo.sh` 重录整条管线；提示词用 `DEMO_P1` / `DEMO_P2` 覆盖；只遮用户名和家目录，不遮 agent 行为。

## 7. 验收清单

**第一天（装完当场）：**
- [ ] 重启会话后，每轮开头能看到 harness 状态块
- [ ] "跑一下 harness 自测"全绿
- [ ] `.harness/checks.tsv` 已填，每一项单独跑过一遍
- [ ] 配了 `git config user.name/user.email`

**第一个任务（走 §2）：**
- [ ] 规格的需求描述没有实现层细节，Diagnostics 四要素齐
- [ ] HC 清单每条带"用户回复："，且你逐条回复过
- [ ] 有会红的测试先落盘，后实现
- [ ] deliver 全绿，且你**亲手复跑过一次**
- [ ] current.md 已归档，同批变更一次 commit

**第一周：**
- [ ] 说过一次"记坑"，新条目进了 `verify.sh` 输出
- [ ] 被 ask 类弹过至少一次确认（拦截活着）
- [ ] 试过 `/restore` 并取消
- [ ] 高风险变更走过一次 qa 或 code-reviewer

**一个月后：**
- [ ] required-files.txt / forbidden.txt 按项目实际改过
- [ ] AGENTS.md 已并入你的项目规约
- [ ] 需要独立验收层的话，pi-subagents 已装
