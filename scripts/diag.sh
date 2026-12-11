#!/usr/bin/env bash
# diag —— 单文件诊断原语（检查命令与受检判定的单一实现：harness-diag 扩展与 checks.tsv syntax-ts 共用）
#
# rc 契约（tests/harness_test.sh T19/T20 钉住）：
#   exit 0 = 通过（零输出；含"不受检"文件——零诊断命令执行）
#   exit 1 = 检查失败（stderr 输出报错 ≤20 行）
#   exit 2 = 诊断未完成（fail-visible：检查器缺失 / 文件不存在 / diag.tsv 坏行）
# 覆盖裁决单源 = 本脚本：先 .harness/diag.tsv（消费项目声明，表优先覆盖内置），无匹配再内置（.sh/.bash/.ts）
# 表格式（对齐 checks.tsv）：`glob<TAB>命令模板`，# 注释；执行 = FILE=<path> sh -c '<命令> "$FILE"'
#   （文件名经环境变量尾参传递，不进命令字符串——diag.tsv 信任级 = checks.tsv，不另加转义层）
# 表命令语义：rc=127 → 2；rc=0 但输出非空 → 1（"输出即失败"同 checks.tsv silent 模式，治 gofmt -l 类假绿）；其余非零 → 1
# 同文件多行命中 → 表序首行生效（D4）；坏行（缺 TAB/空命令/空 glob）→ 该行跳过且本轮降 2 标注行号，其余规则照常（fail-safe）
# glob 语义 = bash 模式匹配：`*` 跨 `/`（`src/*.go` 含子目录，评审 P2-4 注明）
# 依赖不变式：仅 bash 与 node（pi 运行环境自带），不含语言专属命令——专属命令属消费项目的表内容，不属模板
set -u
f="${1:?usage: diag.sh <file>}"
TABLE=".harness/diag.tsv"

result=0
badlines=""
matched_cmd=""

emit_limited() {  # 报错截断至 20 行（纯 bash 内建，空 PATH 可用）；空入参零输出（评审 P3-2 防噪音空行）
  [ -n "$1" ] || return 0
  local i=0 l
  while IFS= read -r l || [ -n "$l" ]; do
    i=$((i + 1))
    [ "$i" -gt 20 ] && break
    printf '%s\n' "$l"
  done <<EOF
$1
EOF
}

fail_with_name() {  # rc1 统一出口：文件名为头 + 截断报错（评审 code-judo 收敛三连重复）
  echo "$f:" >&2
  emit_limited "$out" >&2
  result=1
}

# ── 1) 读表：收集坏行号 + 首个匹配行的命令（表序即优先级） ──
if [ -f "$TABLE" ]; then
  ln_no=0
  while IFS= read -r row || [ -n "$row" ]; do
    ln_no=$((ln_no + 1))
    case "$row" in ''|'#'*) continue ;; esac
    case "$row" in
      *$'\t'*) ;;
      *) badlines="${badlines:+$badlines,}$ln_no"; continue ;;
    esac
    g="${row%%$'\t'*}"
    c="${row#*$'\t'}"
    case "$g" in *[![:space:]]*) ;; *) badlines="${badlines:+$badlines,}$ln_no"; continue ;; esac
    case "$c" in *[![:space:]]*) ;; *) badlines="${badlines:+$badlines,}$ln_no"; continue ;; esac
    if [ -z "$matched_cmd" ] && [[ $f == $g ]]; then
      matched_cmd="$c"
    fi
  done < "$TABLE"
fi

# ── 2a) 表命中：执行声明命令（不跑内置——表优先仲裁；文件不存在同内置语义 rc2，评审 P3-1） ──
if [ -n "$matched_cmd" ]; then
  if [ ! -f "$f" ]; then
    echo "诊断未完成：文件不存在 $f" >&2
    result=2
  else
    out=$(FILE="$f" sh -c "$matched_cmd \"\$FILE\"" 2>&1); rc=$?
    if [ "$rc" -eq 127 ]; then
      echo "诊断未完成：表命令的检查器缺失（${matched_cmd}）" >&2
      emit_limited "$out" >&2
      result=2
    elif [ "$rc" -ne 0 ] || [ -n "$out" ]; then
      fail_with_name   # 非零 rc，或 rc0 但输出非空 = 输出即失败（gofmt -l 类）
    fi
  fi
else
  # ── 2b) 无表匹配：内置分派。逐字节兼容声明（AC2/评审 P1-1）：
  #   .sh 失败输出 = 9b8905c 原样（bash -n 报错自带文件名，不另缀）；.ts 带文件名为 G1 评审 P2 既定 ──
  case "$f" in
    *.sh|*.bash)
      if [ ! -f "$f" ]; then echo "诊断未完成：文件不存在 $f" >&2; result=2
      elif out=$(bash -n "$f" 2>&1); then result=0
      else emit_limited "$out" >&2; result=1
      fi ;;
    *.ts)
      if [ ! -f "$f" ]; then echo "诊断未完成：文件不存在 $f" >&2; result=2
      elif ! command -v node >/dev/null 2>&1; then
        echo "诊断未完成：缺检查器 node（.ts 语法检查依赖 pi 运行环境自带的 node）" >&2
        result=2
      elif out=$(node -e 'const m=require("node:module"),fs=require("node:fs");
if(typeof m.stripTypeScriptTypes!=="function"){console.error("node "+process.version+" 过旧：.ts 检查需 ≥22.6（与 pi 运行环境要求一致）");process.exit(1)}
const {stripTypeScriptTypes}=m;
const src=fs.readFileSync(process.argv[1],"utf8");
try{stripTypeScriptTypes(src,{mode:"strip"})}catch(e){
  if(/strip-only/.test(String(e.message))){try{stripTypeScriptTypes(src,{mode:"transform"})}catch(e2){console.error(String(e2.message));process.exit(1)};process.exit(0)}
  console.error(String(e.message));process.exit(1)}' "$f" 2>&1); then result=0
      else fail_with_name
      fi ;;
    *) result=0 ;;
  esac
fi

# ── 3) 坏行叠加提示（不击穿其余规则；把坏配置变可见） ──
if [ -n "$badlines" ]; then
  if [ "$result" = 0 ]; then
    echo "诊断未完成：diag.tsv 坏行已跳过（第${badlines}行），该行未生效，其余规则照常执行" >&2
    result=2
  else
    echo "注意：diag.tsv 另有坏行已跳过（第${badlines}行）" >&2
  fi
fi

exit "$result"
