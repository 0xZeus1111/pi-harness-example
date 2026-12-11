#!/usr/bin/env bash
# harness baseline —— 开发前快照 / 开发后对比（阶段 2 防"改 A 弄坏 B"回归）
#
#   snap   改代码前拍快照：记录每条检查的通过态 + git HEAD
#   check  改完后对比：新增 FAIL 项（快照通过、现在失败）= 回归，阻塞交付
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
B=".harness/baseline"

case "${1:-}" in
  snap)
    mkdir -p "$B"
    if ! bash "$ROOT/scripts/verify.sh" --state > "$B/state.tsv"; then
      echo "❌ 状态异常（未配置检查项），未保存基线。请先配置 .harness/checks.tsv"
      rm -f "$B/state.tsv"
      exit 1
    fi
    git rev-parse --short HEAD > "$B/HEAD" 2>/dev/null || rm -f "$B/HEAD"
    echo "==> baseline 快照已保存：$(wc -l < "$B/state.tsv") 项检查（HEAD: $(cat "$B/HEAD" 2>/dev/null || echo 无)）"
    if grep -q $'\tFAIL' "$B/state.tsv"; then
      echo "    注意：快照含失败项（存量失败不阻塞，仅新增失败阻塞交付）"
    fi
    exit 0
    ;;
  check)
    [ -f "$B/state.tsv" ] || { echo "❌ 未找到基线，先运行：bash scripts/baseline.sh snap"; exit 1; }
    # --from <statefile>：复用调用方预计算的 verify --state 输出，不再重跑全量（deliver/qa 传自己的状态文件）。
    # 信任契约：调用方先自查文件内容（无 FAIL 行）再传入；缺失文件显式报错，不静默回退到重跑。
    STATE_FILE=""
    if [ "${2:-}" = "--from" ]; then
      STATE_FILE="${3:-}"
      [ -f "$STATE_FILE" ] || { echo "❌ --from 指定文件不存在：$STATE_FILE"; exit 1; }
      [ -s "$STATE_FILE" ] || { echo "❌ --from 指定文件为空（空状态文件会 fail-open 放行，已拒绝）：$STATE_FILE"; exit 1; }
    fi
    if [ -n "$STATE_FILE" ]; then
      TMP="$STATE_FILE"
    else
      TMP=$(mktemp); trap 'rm -f "$TMP"' EXIT
      bash "$ROOT/scripts/verify.sh" --state > "$TMP"
    fi

    echo "当前失败项："
    awk -F'\t' '$2=="FAIL" {print "   ❌ "$1}' "$TMP" | sed 's/^/  /' || true
    [ -s "$TMP" ] || echo "  （无检查项？请先配置 .harness/checks.tsv）"

    new=""
    # 单遍对拍（2026-11-27）：旧实现每行 fork 一次 awk（55 项≈55 次进程启动）；
    # 改一次 awk 同时读基线与当前状态，基线PASS ∩ 当前FAIL = 新增回归（语义与逐行版一致）
    new=$(awk -F'\t' '
      NR==FNR { if ($2=="PASS") ok[$1]=1; next }
      $2=="FAIL" && ($1 in ok) { out = out " " $1 }
      END { if (out != "") print out }
    ' "$B/state.tsv" "$TMP")

    if [ -n "$new" ]; then
      echo "==> 新增 FAIL 项（之前通过、现在失败），阻塞交付：$new"
      echo "    防'改 A 弄坏 B'式回归。修复后重跑 baseline check。"
      exit 1
    fi
    echo "==> 无新增回归，交付放行（exit 0）"
    exit 0
    ;;
  *)
    echo "用法: baseline.sh snap|check [--from <statefile>]"; exit 2 ;;
esac
