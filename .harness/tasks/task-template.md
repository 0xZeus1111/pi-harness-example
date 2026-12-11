# AI Engineering Task Harness（阶段 1 ①）

把模糊任务变成可执行规格。**Acceptance Criteria 与 Verification 两段绝不能省**。

```markdown
# Task
描述要完成的任务。

# Scope
允许修改：
- 

不允许修改：
- 

# Context / Inputs
- 项目路径：
- 相关文件：
- 相关文档：
- 错误日志：

# Constraints
- 
- 

# Acceptance Criteria
- 

# Diagnostics（诊断面，行为变更必填；判据唯一来源）
为上线后的排查留证据。软判据（供评审轴引用，不进 deliver 判定）：半年后 AI 只凭本次变更留下的数据 + 失败现场，能否重建决策 / 可聚合 / 可复现。
- 决策点：每条新增/修改的判断逻辑一条自包含记录 `{输入, 判定, 依据, 版本标识}`
- Reason code：新失败路径引用注册表码（封闭集合、可聚合；注册表未建时列出拟用码集）
- 对拍点："预期 vs 实际"交界落盘偏差 `{期望, 实际, 偏差, 输入引用}`（治静默算错）
- 复现命令：每条新失败路径的最窄触发命令 + 输入来源与确定性边界（确定性是契约不是愿望）
- 上线信号：上线后确认"正常/不再坏"的可查询数据（修复后确认恢复同用此信号）
- 关联键：同一案例的上述证据用一个 join key 串起（如 request/opportunity id）——无关联键 = 证据孤岛
观测资产（注册表/信号查询/告警）是代码：入库存审，禁止控制台手建。
纯文档/机械移动可在节内声明豁免（deliver 只判节内存在性）：
- 豁免：无行为变更：<理由>
- 

# Requirement Quality（需求质量，propose 段强制）
- 需求描述**禁止携带实现层信息**：写业务意图（"系统 SHALL 缓存用户会话"），不写实现（"用 Redis 缓存"）
- 验收标准**必须可验证**，倾向 GWT（Given-When-Then），可直接转测试，零翻译成本

# Required Workflow（三段式：propose → apply → archive；流程见 implement-feature skill / AGENTS.md，此处不重复细节）
- **propose**：本规格经用户确认（人工审批 1 通过前禁止碰源码；HC 逐项获用户回复才勾选）
- **apply**：改前 `baseline.sh snap` → TDD 红→绿（开发期只跑最窄聚焦验证）→ `deliver.sh` 全绿（内含 verify + baseline check，不手工叠加全量）；发现需求级缺陷**打回 propose**，不在 apply 内偷偷修
- **archive**：`deliver.sh` 通过 → 一次 commit → current.md 归档

# Human Confirmation（待人工确认，必填；不确定项暴露给人，不假装全懂）
- [ ] 需求我理解为：<一句话复述用户需求>
- [ ] 假设 1：<按此假设继续写的>
- [ ] 不确定项：<无证据支持、需用户确认的>

勾选格式（HC-GATE / deliver 机械校验）：`- [x] 假设 1 | 用户回复：<摘要>`；无「用户回复：」的勾选视同未确认。

# Verification
必须实际执行并报告真实结果（bash scripts/verify.sh 全绿 = exit 0）：
- bash scripts/verify.sh
- bash scripts/baseline.sh check（无新增失败）

# Final Response Format（单源无漂移：四段正文见 AGENTS.md「交付格式模板」，此处不另立）
按 AGENTS.md 交付格式模板输出（已完成 / 修改文件 / 验证（真实执行）/ 未能完成验证），并附：
5. 已知限制
6. 建议下一步
```
