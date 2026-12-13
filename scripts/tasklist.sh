#!/usr/bin/env bash
# tasklist —— 从 .harness/tasks/current.md 提取未勾项（harness-status 注入的单一实现）
#
# 契约（tests/harness_test.sh T18 钉住）：
#   无文件 → 零输出 exit 0（Direct 模式零噪音）
#   有文件 → 首行 pending=N；随后 ≤TASKLIST_MAX 条原样行；截断时追加 omitted=K
#   条目判定全仓单源（本文件唯一实现，调用方禁复刻——fingerprint.sh 同款判例）：
#     `- [ ]` 全局计入；HC 节内 `- [x]` 且无「用户回复：<非空>」证据计入；非 HC 节 [x] 不计（执行自勾）
#   --audit [FILE]  判定模式（deliver 1/6 与 harness-guard HC-GATE 调用）：
#     输出 pending=<未勾数> / noreply=<无证据数> / 逐条违规原行；
#     exit 0=审批完整，exit 1=审批未完成（fail-visible 由调用方呈报文案）；无文件=pending=0/noreply=0/exit 0
#   --confirm <needle> [FILE]  点名证据判定模式（confgate.sh 调用）：HC 节内存在
#     已勾选 + 证据齐全（同 audit 口径）且含 needle 字串的条目 → exit 0；否则/无文件 → exit 1（fail-closed）
#   判定边界：未勾行匹配 `^- \[ \]` 不要求行内空格（畸形行 `- [ ]x` 同样计入，展示与判定同一口径，
#     闸门不被排版空格放松）
set -u
AUDIT=0
if [ "${1:-}" = "--audit" ]; then AUDIT=1; shift; fi
CONFIRM=""
if [ "${1:-}" = "--confirm" ]; then
  CONFIRM="${2:-}"
  [ -n "$CONFIRM" ] || { echo "用法: tasklist.sh --confirm <needle> [FILE]（needle 必填，fail-closed 不降级）" >&2; exit 2; }
  shift 2
fi
FILE="${1:-.harness/tasks/current.md}"
MAX="${TASKLIST_MAX:-12}"
LINE_MAX="${TASKLIST_LINE_MAX:-120}"
if [ ! -f "$FILE" ]; then
  [ -n "$CONFIRM" ] && exit 1   # 点名证据判定 fail-closed：无审批链即无证据
  if [ "$AUDIT" -eq 1 ]; then printf 'pending=0\nnoreply=0\n'; exit 0; fi
  exit 0
fi

nUn=0
nNo=0
shown=0
buf=""
norep=""
inHC=0
conf_ok=0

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
  # 节名 ASCII 大小写不敏感（grep -i 不涉 CJK，规避 C locale 多字节区间陷阱 M003）；
  # 仅标题行起 grep 子进程（热行零 fork——audit 每 tool_call 同步跑，2026-12-11 实测 220ms→<50ms）
  case "$line" in
    \#*)
      if printf '%s' "$line" | grep -qiE '^#{1,3}[[:space:]]*Human Confirmation'; then inHC=1; continue; fi
      inHC=0 ;;
  esac
  case "$line" in
    '- [ ]'*)
      nUn=$((nUn + 1))
      [ "$AUDIT" -eq 0 ] && emit "$line" ;;
    '- [x]'*|'- [X]'*)
      if [ "$inHC" = 1 ]; then
        case "$line" in
          *"用户回复："*) rest=${line#*用户回复：} ;;
          *"用户回复:"*)  rest=${line#*用户回复:} ;;
          *)             rest="" ;;
        esac
        # 证据 = 冒号后存在非空白字符（单源判定；旧 hcPending 的 用户回复[:：]\s*\S 等价形）
        if [ -z "${rest//[[:space:]]/}" ]; then
          nNo=$((nNo + 1))
          if [ "$AUDIT" -eq 1 ]; then norep="${norep}${line}
"; else emit "$line"; fi
        elif [ -n "$CONFIRM" ]; then
          # 点名证据：证据齐全的 HC 勾选行含 needle（字面子串匹配非正则，防病态 needle 注入判定面）
          case "$line" in
            *"$CONFIRM"*) conf_ok=1 ;;
          esac
        fi
      fi ;;
  esac
done < "$FILE"

if [ -n "$CONFIRM" ]; then
  if [ "$conf_ok" -eq 1 ]; then exit 0; else exit 1; fi
fi
if [ "$AUDIT" -eq 1 ]; then
  printf 'pending=%s\nnoreply=%s\n' "$nUn" "$nNo"
  printf '%s' "$norep"
  if [ "$nUn" -eq 0 ] && [ "$nNo" -eq 0 ]; then exit 0; else exit 1; fi
fi
n=$((nUn + nNo))
printf 'pending=%s\n' "$n"
printf '%s' "$buf"
[ "$n" -gt "$MAX" ] && printf 'omitted=%s\n' "$((n - MAX))"
exit 0
