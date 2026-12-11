#!/usr/bin/env bash
# harness memory —— 工程记忆（阶段 3）
#
# 五段式：Symptom（症状）→ RootCause（根因）→ Fix（修复）→ Guardrail（防复发）→ Detection（检测命令）
# 规则：踩过才写、一次通过不写；Detection 命令自动被 verify.sh 注册为闸门（防复发自动化）。
#
#   memory.sh add --symptom .. --root-cause .. --fix .. --guardrail .. --detection ..
#   memory.sh list
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
MEM=".harness/memory.tsv"
mkdir -p "$(dirname "$MEM")"
[ -f "$MEM" ] || : > "$MEM"

cmd="${1:-}"
case "$cmd" in
  add)
    shift
    sym=""; rc=""; fx=""; gr=""; det=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --symptom)   sym="${2:-}"; shift 2 ;;
        --root-cause) rc="${2:-}"; shift 2 ;;
        --fix)       fx="${2:-}"; shift 2 ;;
        --guardrail) gr="${2:-}"; shift 2 ;;
        --detection) det="${2:-}"; shift 2 ;;
        *) echo "❌ 未知参数：$1"; exit 2 ;;
      esac
    done
    if [ -z "$sym" ] || [ -z "$rc" ] || [ -z "$fx" ] || [ -z "$gr" ] || [ -z "$det" ]; then
      echo "❌ 五段式必须完整：--symptom --root-cause --fix --guardrail --detection"
      exit 1
    fi
    n=$(grep -c '^M' "$MEM")
    id=$(printf 'M%03d' "$n")
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$sym" "$rc" "$fx" "$gr" "$det" >> "$MEM"
    echo "==> 已记录 ${id}（五段式完整；Detection [${det}] 已注册为 verify 闸门）"
    ;;
  list)
    if [ ! -s "$MEM" ]; then
      echo "（暂无踩坑记忆——踩过才写，一次通过不写）"
      exit 0
    fi
    awk -F'\t' '{printf "%s | %s → %s → %s → %s → %s\n", $1, $2, $3, $4, $5, $6}' "$MEM"
    ;;
  *)
    echo "用法: memory.sh add|list"; exit 2 ;;
esac
