#!/usr/bin/env bash
# harness verify —— 确定性交付闸门（阶段 2 的 Scripts 层）
#
# 读三个来源的检查项，逐一串行执行（行序 = 失败暴露速度序：快检查在前、慢检查垫底，
# 见 .harness/checks.tsv 顺序纪律注释），退出码硬判：
#   1. .harness/required-files.txt  必选文件/目录（E2E 强制先写用例）
#   2. .harness/checks.tsv          验证矩阵（每行：检查名<TAB>命令）
#   3. .harness/memory.tsv          踩坑记忆的 Detection 命令（阶段 3 自动防复发）
#
# 用法：
#   bash scripts/verify.sh           正常输出 + 退出码（0=全绿可交付 / 1=阻塞）
#   bash scripts/verify.sh --quiet   静默（供扩展调用：全静默，只留退出码）
#   bash scripts/verify.sh --state   只输出 name<TAB>PASS|FAIL（供 baseline 消费）
#   bash scripts/verify.sh --no-cache  强制重跑所有 mode=cache 项
#   bash scripts/verify.sh --test NAME 开聚焦：只跑该检查项，绕过缓存；无匹配 = exit 1
#   VERIFY_TIMING=1 …               逐项计时输出 stderr（慢要先量化，不要猜）
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

QUIET=0; STATE=0; NOCACHE=0; TEST=""
while [ $# -gt 0 ]; do
  case "$1" in
    --quiet) QUIET=1 ;;
    --state) STATE=1 ;;
    --no-cache) NOCACHE=1 ;;
    --test) shift; case "${1:-}" in ''|-*) echo "❌ --test 需要检查名参数（或写 --test=NAME）" >&2; exit 1 ;; *) TEST="$1" ;; esac ;;
    --test=*) TEST="${1#--test=}" ;;
  esac
  shift
done

pass=0; fail=0; total=0; failed_names=""; test_hit=0

# mode=cache —— 确定性检查按内容指纹复用上次 PASS（语言无关，与 silent/exit 正交）：
#   键 = scripts/fingerprint.sh 单一实现（tracked diff + untracked 内容；checks.tsv 属 tracked，改命令即改键）；
#   命中须工作区对 git 可见——cache 只能标给不读 gitignored 产物（dist/生成物）的确定性检查，
#   且 .gitignore 必须排除 .harness/verify-cache*（缓存产物自身不得进指纹域，否则永不命中）。
#   FAIL 永不缓存；--no-cache / --test 聚焦 / 非 git 仓（指纹空）一律绕过（fail-safe = 重跑，绝不静默放行）。
#   局限：工具链版本不进键——升级编译器/linter 后应 --no-cache 强制跑一次；
#   键含 HEAD 哈希（F1 已修，2026-12-02 裁决 B）：提交/切分支后指纹必变 → 首轮设意失效重跑，非缺陷。
CACHE_F="$ROOT/.harness/verify-cache.checks"
WS_FP=""; WS_FP_READY=0
ensure_fp() { # 惰性：仅当真的出现 cache 行才付一次全量指纹（baseline --state 在大仓不该白跑 diff）
  [ "$WS_FP_READY" -eq 1 ] && return 0
  WS_FP_READY=1
  local f; f=$(bash "$ROOT/scripts/fingerprint.sh" 2>/dev/null || true)
  [ "${#f}" -ge 40 ] && WS_FP="$f"
  return 0
}
fp_cached_state() { # $1=name → 命中的 PASS，否则空（miss）
  [ -n "$WS_FP" ] && [ -f "$CACHE_F" ] || return 0
  awk -F'\t' -v fp="$WS_FP" -v n="$1" '$1==fp && $2==n && $3=="PASS"{print "PASS"; exit}' "$CACHE_F" 2>/dev/null
}
fp_store() { # $1=name $2=state —— 先清同名旧条目（awk 字段精确匹配，防名含 ./* 误删邻居行）；仅 PASS 落盘
  [ -n "$WS_FP" ] || return 0
  touch "$CACHE_F"
  awk -F'\t' -v n="$1" '$2!=n' "$CACHE_F" > "$CACHE_F.tmp" 2>/dev/null || : > "$CACHE_F.tmp"
  mv "$CACHE_F.tmp" "$CACHE_F"
  if [ "$2" = "PASS" ]; then printf '%s\t%s\tPASS\n' "$WS_FP" "$1" >> "$CACHE_F"; fi
  return 0
}

# run_check name cmd mode —— 执行命令，记录状态，按模式输出。
#   mode 缺省/"exit"：退出码 0 = 通过（原语义）
#   mode = "silent"：退出码 0 且 无任何输出 = 通过——治"退出 0 但没做判断"的假绿
#     （gofmt -l . 恒 exit 0、只打印待格式化文件名；这类检查应声明 silent：有输出即失败）
run_check() {
  local name="$1" cmd="$2" mode="${3:-}"
  local ok=0
  # cache 命中：跳过执行直接复用上次 PASS（--state 下同样报 PASS；键为内容指纹，局限见头部注释）
  if [ "$mode" = "cache" ] && [ "$NOCACHE" -eq 0 ] && [ -z "$TEST" ] && ensure_fp && [ "$(fp_cached_state "$name")" = "PASS" ]; then
    total=$((total+1)); pass=$((pass+1))
    if [ "$STATE" -eq 1 ]; then printf '%s\tPASS\n' "$name"; else [ "$QUIET" -eq 0 ] && echo "♻️ ${name} （cache：内容指纹命中上次 PASS）"; fi
    return 0
  fi
  total=$((total+1))
  local t0=$SECONDS
  # 首轮捕获输出写临时文件（2026-12-08 回灌：失败详情零重跑裁决，但换掉命令替换）：
  #   out=$(cmd 2>&1) 是管道，须等所有持写端 fd 的进程关闭才返回——闸门命令若泄漏
  #   不自行重定向的后台进程，verify 永久挂起；文件变体 bash -c 一退即取 rc，
  #   孤儿持 fd 不影响返回，失败详情仍零重跑（评审 P2-2，T24 leaky 用例钉）。
  local outf="" rc
  outf=$(mktemp "${TMPDIR:-/tmp}/harness-verify.XXXXXX" 2>/dev/null) || outf=""
  if [ -n "$outf" ]; then
    bash -c "$cmd" >"$outf" 2>&1; rc=$?
  else
    bash -c "$cmd" >/dev/null 2>&1; rc=$?
    # mktemp 失败（极端环境）：silent 判不了输出为空 → fail-safe 不放行，宁可假红不可假绿
    if [ "$mode" = "silent" ] && [ "$rc" -eq 0 ]; then rc=1; fi
  fi
  if [ "$rc" -eq 0 ] && { [ "$mode" != "silent" ] || [ ! -s "$outf" ]; }; then ok=1; fi
  [ "${VERIFY_TIMING:-0}" = 1 ] && [ "$QUIET" -eq 0 ] && [ "$STATE" -eq 0 ] && echo "   [$name] $((SECONDS-t0))s" >&2
  # 结果落盘：cache 项 PASS 才记。--state 路径同样落盘——deliver 的"单次 verify --state
  # + baseline check --from"依赖此预热逐项缓存，否则交付主路径永不填缓存（2026-12-03 回灌）
  if [ "$NOCACHE" -eq 0 ] && [ -z "$TEST" ] && [ "$mode" = "cache" ]; then
    if [ "$ok" -eq 1 ]; then fp_store "$name" PASS; else fp_store "$name" FAIL; fi
  fi
  if [ "$STATE" -eq 1 ]; then
    [ "$ok" -eq 1 ] && printf '%s\tPASS\n' "$name" || printf '%s\tFAIL\n' "$name"
    [ -n "$outf" ] && rm -f "$outf"
    return
  fi
  if [ "$ok" -eq 1 ]; then
    pass=$((pass+1)); [ "$QUIET" -eq 0 ] && echo "✅ $name"
  else
    fail=$((fail+1)); failed_names="$failed_names $name"
    if [ "$QUIET" -eq 0 ]; then
      echo "❌ ${name}"
      # 失败详情首轮捕获零重跑（文件已含 stdout+stderr；exit 与 silent 同路径）
      if [ -n "$outf" ] && [ -s "$outf" ]; then sed 's/^/   /' "$outf" | head -3; fi
    fi
  fi
  [ -n "$outf" ] && rm -f "$outf"
}

# guard_empty name —— 结构性假绿防护：检查名存在但命令为空 = FAIL
# 原因：bash -c "" 恒 exit 0。空格/TAB 错位（要求 name<TAB>cmd，手写常写成空格分隔）会把整行读进 name、
#       命令为空 → 每项都"通过"，验证从未真正执行（假绿）。空命令必须显式 FAIL，不能静默放行。
guard_empty() {
  local name="$1"
  total=$((total+1))
  if [ "$STATE" -eq 1 ]; then
    printf '%s\tFAIL\n' "$name"
  else
    fail=$((fail+1)); failed_names="$failed_names $name"
    [ "$QUIET" -eq 0 ] && echo "❌ ${name} （命令为空——结构性假绿：bash -c \"\" 恒 exit 0。检查 checks.tsv / memory.tsv 是否 TAB 分隔、命令非空）"
  fi
}

# 1) 必选文件/目录（--test 聚焦时跳过：目标是单项检查）
if [ -z "$TEST" ] && [ -f .harness/required-files.txt ]; then
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    case "$f" in \#*) continue ;; esac
    name="required:$f"
    total=$((total+1))
    if [ -e "$f" ]; then
      if [ "$STATE" -eq 1 ]; then printf '%s\tPASS\n' "$name"
      else pass=$((pass+1)); [ "$QUIET" -eq 0 ] && echo "✅ $name"; fi
    else
      if [ "$STATE" -eq 1 ]; then printf '%s\tFAIL\n' "$name"
      else fail=$((fail+1)); failed_names="$failed_names $name"; [ "$QUIET" -eq 0 ] && echo "❌ ${name}（先写用例再实现）"; fi
    fi
  done < .harness/required-files.txt
fi

# 2) 验证矩阵（第三列 mode 可选：silent / cache）
if [ -f .harness/checks.tsv ]; then
  while IFS=$'\t' read -r name cmd mode; do
    [ -z "$name" ] && continue
    case "$name" in \#*) continue ;; esac
    if [ -n "$TEST" ]; then
      [ "$name" = "$TEST" ] || continue
      test_hit=1
    fi
    [ -z "$cmd" ] && { guard_empty "$name"; continue; }
    run_check "$name" "$cmd" "$mode"
  done < .harness/checks.tsv
fi

# --test 无匹配 = 名字打错，显式失败（防聚焦跑绿造成"已验证"假象）
if [ -n "$TEST" ] && [ "$test_hit" -eq 0 ]; then
  [ "$QUIET" -eq 0 ] && echo "❌ --test ${TEST} ：checks.tsv 无匹配检查项（名字打错？）"
  exit 1
fi

# 3) 踩坑记忆 Guardrail（Detection 自动注册为闸门；不允许 cache——guardrail 应恒为毫秒级快查）
if [ -z "$TEST" ] && [ -f .harness/memory.tsv ]; then
  while IFS=$'\t' read -r id sym rc fx gr det; do
    [ -z "$id" ] && continue
    case "$id" in \#*) continue ;; esac
    [ -z "$det" ] && { guard_empty "guardrail:$id"; continue; }
    run_check "guardrail:$id" "$det" ""
  done < .harness/memory.tsv
fi

# 空矩阵防空转：无任何检查项 = 虚绿不可交付
if [ "$total" -eq 0 ]; then
  if [ "$STATE" -eq 0 ] && [ "$QUIET" -eq 0 ]; then
    echo "❌ 未配置任何检查项（checks.tsv / required-files / memory 均空）——空矩阵虚绿不可交付。请先配置 .harness/checks.tsv"
  fi
  exit 1
fi

if [ "$STATE" -eq 1 ]; then exit 0; fi

# --quiet 全静默（供扩展调用）：只留退出码，汇总/失败行均抑制（harness-stop 只依赖退出码）
if [ "$QUIET" -eq 0 ]; then
  echo "==> verify：$pass 通过 / $fail 失败"
  if [ "$fail" -gt 0 ]; then
    echo "失败闸门：$failed_names"
  fi
fi
exit "$((fail > 0))"
