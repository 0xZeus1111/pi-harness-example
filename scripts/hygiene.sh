#!/usr/bin/env bash
# harness hygiene —— 流程坐标增量卫生闸（architecture.md §5.3 的未机械覆盖带：非任务编号的
# 决策号/评审对话号/任务域指针渗入新增注释）
#
# 判据（自查问句，§5.3）：删掉编号这条注释还剩什么？注释必须自包含领域语言，追溯放
#   commit message / 任务文档 / CHANGELOG（记录域，不在扫描面）。
# 口径：只扫**本次变更新增行**（git diff vs HEAD 的 + 行；未跟踪新文件全量），存量债不误伤——
#   存量清理走后续票，清完后本闸天然升级为全域有效。
# 扫描域：scripts/ tests/ tools/ .pi/extensions/（代码资产）；记录域（CHANGELOG/.harness/tasks）不扫。
# 未跟踪全量面仅模板仓自身启用（package.json name 判定）：安装器/测试沙箱拷出的机构副本
#   未 commit 前会整批落进未跟踪域——那不是本批新增，扫了必撞存量债（消费者沙箱假红实锤）。
#   边界：消费者仓的新建文件不在未跟踪面（tracked 文件 diff 面照常守），依赖本仓纪律 + 评审轴。
# 豁免：行含 `hygiene-ignore` 标记的行跳过（钉这些形态的测试必须能写出违例样本，属测试资产）。
# 已知边界：高置信字面形态才报（语义化转述如"评审结论是…"不判）——治无意渗漏，不防刻意绕路。
# --full：扫域内全部行（存量清零后由测试钉升级为全局有效；非 git 也可跑）。
# 非 git 仓 / 无变更 → 静默 exit 0（silent 口径：输出即失败）。
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 0
git rev-parse --git-dir >/dev/null 2>&1 || exit 0

PAT='评审[[:space:]]*P[0-9]|审批裁决|裁决格|见规格|规格 [ADHC][0-9]|回灌'
DOMAIN='^(scripts/|tests/|tools/|\.pi/extensions/)'
SELF="scripts/hygiene.sh"

added_lines() { # 输出 "file:line" 形态的候选新增行
  git rev-parse --verify HEAD >/dev/null 2>&1 || return 0   # 无 HEAD（初始提交前）：tracked 域无从 diff，跳过
  for f in $(git diff HEAD --name-only --diff-filter=ACMR 2>/dev/null | grep -E "$DOMAIN"); do
    git diff HEAD -U0 -- "$f" 2>/dev/null | grep '^+' | grep -v '^+++' | sed "s|^|$f:|"
  done
  is_template_repo() { grep -q '"name": *"pi-coding-harness"' package.json 2>/dev/null; }
  is_template_repo || return 0
  for f in $(git ls-files --others --exclude-standard | grep -E "$DOMAIN"); do
    [ "$f" = "$SELF" ] && continue   # 自排除：本脚本携带形态字面量（taskid-leak 防自噬同款）
    grep -nE "$PAT" "$f" | sed "s|^|$f:|"
  done
}

if [ "${1:-}" = "--full" ]; then   # 全域模式：存量清零后升级用——扫域内所有文件全部行（非仅本批新增）
  bad=$( { find scripts tests tools .pi/extensions -type f 2>/dev/null | grep -vxF "$SELF" | while read -r f; do
            grep -nE "$PAT" "$f" 2>/dev/null | sed "s|^|$f:|"
          done; } | grep -v 'hygiene-ignore' || true )
else
  bad=$(added_lines | { grep -E "$PAT" || true; } | grep -v 'hygiene-ignore' || true)
fi
if [ -n "$bad" ]; then
  printf '%s\n' "$bad"
  exit 1
fi
exit 0
