#!/usr/bin/env bash
# tasklist —— 从 .harness/tasks/current.md 提取未勾项（harness-status 注入的单一实现）
#
# 契约（tests/harness_test.sh T18 钉住）：
#   无文件 → 零输出 exit 0（Direct 模式零噪音）
#   有文件 → 首行 pending=N；随后 ≤TASKLIST_MAX 条原样行；截断时追加 omitted=K
#   条目判定与 harness-guard hcPending / deliver 同语义（禁止双实现漂移）：
#     `- [ ]` 全局计入；HC 节内 `- [x]` 且无「用户回复：<非空>」证据计入；非 HC 节 [x] 不计（执行自勾）
set -u
FILE="${1:-.harness/tasks/current.md}"
MAX="${TASKLIST_MAX:-12}"
LINE_MAX="${TASKLIST_LINE_MAX:-120}"
[ -f "$FILE" ] || exit 0

n=0
shown=0
buf=""
inHC=0

emit() {  # 单条过长截断（注入长度有界）
  local l="$1"
  [ "${#l}" -gt "$LINE_MAX" ] && l="${l:0:$LINE_MAX}…"
  if [ "$shown" -lt "$MAX" ]; then
    buf="$buf$l
"
    shown=$((shown + 1))
  fi
}

while IFS= read -r line || [ -n "$line" ]; do
  line=${line%$'\r'}
  # 节名 ASCII 大小写不敏感（grep -i 不涉 CJK，规避 C locale 多字节区间陷阱 M003）
  if printf '%s' "$line" | grep -qiE '^#{1,3}[[:space:]]*Human Confirmation'; then inHC=1; continue; fi
  case "$line" in \#*) inHC=0 ;; esac
  case "$line" in
    '- [ ] '*)
      n=$((n + 1)); emit "$line" ;;
    '- [x] '*|'- [X] '*)
      if [ "$inHC" = 1 ]; then
        case "$line" in
          *"用户回复："*) rest=${line#*用户回复：} ;;
          *"用户回复:"*)  rest=${line#*用户回复:} ;;
          *)             rest="" ;;
        esac
        # 证据 = 冒号后存在非空白字符（等价 hcPending 的 用户回复[:：]\s*\S）
        if [ -z "${rest//[[:space:]]/}" ]; then n=$((n + 1)); emit "$line"; fi
      fi ;;
  esac
done < "$FILE"

printf 'pending=%s\n' "$n"
printf '%s' "$buf"
[ "$n" -gt "$MAX" ] && printf 'omitted=%s\n' "$((n - MAX))"
exit 0
