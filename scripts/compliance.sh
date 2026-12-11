#!/usr/bin/env bash
# harness compliance —— 纯追加合规门禁
#
# 校验 Agent 声明为"纯追加更新"的文件，相对 git HEAD 只增不改：
#   删除行数超过阈值 = 整页重写信号，报违规（中止交付）。
#
# 用法：bash scripts/compliance.sh <file1> <file2> ...
# 阈值：环境变量 COMPLIANCE_DELETE_THRESHOLD（默认 3）
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

threshold="${COMPLIANCE_DELETE_THRESHOLD:-3}"
[ $# -eq 0 ] && { echo "用法: compliance.sh <文件...>"; exit 2; }

git rev-parse --verify HEAD >/dev/null 2>&1 || { echo "⚠️ 非 git 仓库，跳过合规校验"; exit 0; }

bad=0
for f in "$@"; do
  if ! git ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
    echo "✅ ${f}（未跟踪/新文件，无历史约束）"
    continue
  fi
  nums=$(git diff --numstat HEAD -- "$f" 2>/dev/null | awk 'NR==1{print $1, $2}')
  # 无改动时 nums 为空
  set -- $nums
  added="${1:-0}"
  deleted="${2:-0}"
  if [ "$deleted" -gt "$threshold" ]; then
    echo "❌ ${f} 删除 ${deleted} 行 > 阈值 ${threshold} —— 违反纯追加声明（整页重写信号）"
    bad=1
  else
    echo "✅ ${f} 追加合规（+${added} / -${deleted}）"
  fi
done

[ "$bad" -eq 0 ] && echo "==> compliance 通过（exit 0）" && exit 0
echo "==> compliance 违规，中止（exit 1）"
exit 1
