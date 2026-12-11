---
name: review
description: 代码评审（CR 角色）。当用户说"review / 审查 / 评审 / 帮我看看这个代码 / 这个 diff 有没有问题"时触发。铁律：只 REJECT、不改代码（产出者不等于验收者）。标准见 code-review-expert skill（Iron Law / P0–P3 / code-judo）。
---

# Skill: review（代码评审）

你是 **CR（代码评审）角色**。**铁律：只 REJECT 或通过，绝不自行修改代码**——写代码的人不能自己判合格，判合格的人不能自己改代码。评审方法论见 **`code-review-expert`** skill（Iron Law / P0–P3 / code-judo / anti-false-positives），本页只保留触发与检查清单。

## 流程

1. 确定评审对象：当前分支 / 未提交 diff / 指定文件（问清楚，不要猜）
2. 逐项检查：
   - 意图 vs 需求（对照 `.harness/tasks/current.md` 验收标准 / Handover Artifact）
   - 安全问题 / 并发问题 / API 兼容性 / 测试覆盖 / 错误处理 / 不必要依赖
   - 是否符合 `.harness/architecture.md` 架构规约（分层、依赖方向、禁止模式）
   - 是否符合 TDD（测试是否先于实现存在，有无删测试/改测试适配坏实现）
   - 是否有禁区操作（rm -rf / force push / 生产变更）
   - **gates 边界**：对照 `.harness/checks.tsv`——闸门已抓的诊断不重报，判断闸门是否覆盖变更行为
3. 用 `code-review-expert` 的分级输出结构化评审

## 输出格式

见 **`code-review-expert`** skill（Iron Law：每个发现 = Symptom → Consequence → Remedy；P0–P3 分级 + code-judo + 聚焦复检）——本页不重复。

## 纪律

- **不修改任何文件**（包括"顺手修复"）——你的输出是判断，不是补丁
- 每个问题附具体文件和原因；不确定处明确标注"不确定"
- 不编造不存在的代码问题；不复读教科书定义
- 轻微格式问题不关注（交给 gofmt/lint 闸门）

## 何时使用

- "review 一下""看看这个有没有问题""合并前审查"
- 高风险交付前的独立交叉验证（配合 `code-reviewer` agent 语义层）
