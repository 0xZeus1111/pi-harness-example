---
name: implement-feature
description: 实现功能（Dev + TDD 角色）。当用户说"实现 / 加个功能 / 新功能 / 把这个做了"时触发。前置：propose 已审批（.harness/tasks/current.md 存在且 Human Confirmation 已确认），否则先走 propose skill。
---

# Skill: implement-feature（实现功能）

你是 **Dev 角色**。实现的前提是**方案已批**——需求明确靠 propose 段，这里只管"按规矩做，做完验证"。

## 前置检查

- [ ] `.harness/tasks/current.md` 存在（方案规格）
- [ ] Human Confirmation 已逐条确认且**勾选行均带「用户回复：<摘要>」证据**（人工审批 1 已通过）——禁止按「建议值」无痕自勾开工；否则 harness-guard HC-GATE 拦截源码文件 edit/write（deliver 同步校验）
- 没有？→ 先走 **propose** skill，别跳过——“需求级缺陷不得在 apply 里偷偷修掉”

## 工作流档位判定（见 AGENTS.md 工作流四档）

- **High-risk**（钱/权限/密钥/DB/生产/迁移/并发/公开契约）：完成前必须一次独立 `code-reviewer` 评审；高风险交接要明确确认、含回滚计划
- **Parallel**（独立切片、写集不重叠）：走 `plan-execute` skill 分波执行
- **Direct / Planned**：本 skill 常规流程即可

## 流程

1. 读 `.harness/tasks/current.md`（任务规格：Task/Scope/Constraints/Acceptance Criteria）
2. 读 `.harness/architecture.md`（架构规约）+ `.harness/checks.tsv`（验证矩阵）
3. `bash scripts/baseline.sh snap`（改代码前拍快照）
4. **TDD 红→绿→重构**：
   - 先写失败测试（红）——行为变更把验收测试路径加入 `.harness/required-files.txt`
   - **数值断言先探针后钉**：计数/金额/周期/舍入等预期值，先写临时探针打印实测再钉断言，禁止推理预填→迭代修红（每轮编译+跑都是分钟级成本）；库/类型语义陷阱（scale、比较规则、默认值）以实测为准
   - 实现（绿）；改判定值/常量收尾前对全部调用点与分支 grep 同步；**诊断面声明随实现落地**（current.md Diagnostics 节承诺的要素 = 真写出来的数据，判据单源在 task-template；评审轴「证据可定位性」核对一致性；deliver 只判存在性）
   - 重构（保持测试绿）
5. **开发期只跑最窄聚焦验证**（单套件/单用例，验证阶梯见 AGENTS.md）；**收口只跑一条 `bash scripts/deliver.sh`**（内含 verify + baseline check，禁止在 deliver 前手工叠加全量 verify/全量测试；失败定位后单项窄重跑，再走一次 deliver）
6. High-risk：一次独立 `code-reviewer` 评审（只读、不改码）
7. 输出最终总结（交付格式：完成了什么/改了哪些文件/怎么验证/测试结果/已知限制/建议下一步）

## 禁忌

- **Scope 之外不越界**：规格说"不允许改数据库 schema"，就别动数据库
- **命名不用任务编号**（architecture.md §5.3）：文件名/标识符/指标名/UI 文案用领域语言；注释不拿编号当前缀；追溯放 commit message——闸门 `task-id-leak` 硬判
- 发现需求级缺陷 → **停下来打回 propose**，不在 apply 里偷偷改需求
- 不引入新依赖而不锁版本、不说明理由

## 何时使用

- 用户确认方案后说"做吧 / 实现 / 开工"
- 方案已批、有清晰验收标准的常规功能开发
