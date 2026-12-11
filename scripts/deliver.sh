#!/usr/bin/env bash
# harness deliver —— 一条命令收尾
#
# 流程（2026-12-04 消费侧实测重写，2026-12-08 回灌上模；实测依据见各段注释）：
#   审批/合规秒级前置 fail-fast（HC 机械校验含 Diagnostics 声明 + append-only）→ 构建面（可选钩子）→
#   verify 单次全量（状态文件复用给回归对比）→ baseline check → 变更摘要 + 验证指纹缓存 → 退出码
#   0 = 可交付；1 = 阻塞（不声称完成）。闸门集合与判定语义与旧版完全一致，只改顺序与构建面。
# VERIFY-CACHE：全绿后记录工作区内容指纹（单一实现 scripts/fingerprint.sh，harness-stop.ts 同调此脚本，
#   双实现 = 漂移源），供 settle 闸门跳过重复全量 verify。只写成功结果；失败不刷新，缓存永不绕闸门。
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
TMP=$(mktemp); BUILD_LOG=""
trap 'rm -f "$TMP" "$BUILD_LOG"' EXIT

echo "== 1/6 审批与合规预检（秒级；不过则不浪费任何构建/测试时间）=="
# fail-fast 依据（2026-12-04 消费者项目实测）：旧版 HC/append-only 排在 verify/baseline 之后——
# 审批不完整时，先烧掉全量闸门（分钟级）才被阻塞。纯文本判定前置到构建与 verify 之前，零成本。
HC_FILE=".harness/tasks/current.md"
if [ -f "$HC_FILE" ]; then
  # ① 未勾选确认项 → 阻塞（审批未完成）
  if grep -qE '^- \[ \]' "$HC_FILE"; then
    echo "❌ .harness/tasks/current.md 存在未勾选的确认项（- [ ]）——审批未完成，不可交付。"
    echo "   请与用户逐条确认后勾选，或明确删除该任务文件。"
    exit 1
  fi
  # ② HC 节内已勾选但无「用户回复：」证据 → 阻塞（防“按建议值无痕自勾”；harness-guard HC-GATE 同步）
  #    仅限 Human Confirmation 节内：Verification 等其它节的 [x] 是执行自勾，不需回复证据
  NO_REPLY=$(awk '/^#{1,3}[[:space:]]*Human Confirmation/{hc=1; next} /^#/{hc=0} hc && /^- \[[xX]\]/ && !/用户回复[:：][[:space:]]*[^[:space:]]/' "$HC_FILE")
  if [ -n "$NO_REPLY" ]; then
    echo "❌ 存在无用户回复证据的勾选项（- [x] 行需含「用户回复：<摘要>」）——自勾不算审批。"
    printf '%s\n' "$NO_REPLY" | sed 's/^/   /'
    exit 1
  fi
  # ③ 只有勾选框、无任务规格正文 → 阻塞（审批查内容，不只查勾选）
  if ! grep -qiE '^#{1,3} *(Task|Scope|Acceptance|Verification)' "$HC_FILE"; then
    echo "❌ .harness/tasks/current.md 无任务规格正文（缺 Task/Scope/Acceptance Criteria 段）——只有勾选框不算审批。"
    echo "   请用 task-template 六段式写清规格（两个不同任务不应共用同一组勾选框）。"
    exit 1
  fi
  # DIAGNOSTICS-CHECK：④ Diagnostics 声明校验（诊断面前置，行为变更须留排查证据的声明）
  #   只判存在性、不判质量——质量由 code-review-expert「证据可定位性」轴兜底（规格 A2 裁决）；
  #   判定限节内（豁免字样在节外不算，T23 反例钉）；拦无意非安全边界，同 HC-GATE 口径；无 current.md 路径零改动。
  if ! grep -qE '^#{1,3}[[:space:]]*Diagnostics' "$HC_FILE"; then
    echo "❌ 任务规格缺 Diagnostics 节——行为变更须按节内要素填写，或列表行「- 豁免：无行为变更：<理由>」（要素与判据单源：.harness/tasks/task-template.md Diagnostics 节）。"
    exit 1
  fi
  DIAG=$(awk '/^#{1,3}[[:space:]]*Diagnostics/{dg=1; next} /^#/{dg=0; next} dg' "$HC_FILE")
  if ! printf '%s' "$DIAG" | grep -q '[^[:space:]]'; then
    echo "❌ Diagnostics 节为空——按 task-template Diagnostics 节填写，或列表行「- 豁免：无行为变更：<理由>」（判定限节内，节外提及不算）。"
    exit 1
  fi
  echo "  ✅ 审批完整（无未勾选项 + 勾选均有用户回复证据 + 有规格正文 + Diagnostics 声明）"
else
  echo "  ✅ 无 current.md（Direct 模式或无需审批）"
fi
APPEND_ONLY=".harness/append-only.txt"
if [ -f "$APPEND_ONLY" ]; then
  files=""
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    case "$f" in \#*) continue ;; esac
    files="$files $f"
  done < "$APPEND_ONLY"
  if [ -n "$files" ]; then
    # shellcheck disable=SC2086 —— 有意分词：append-only.txt 每行一个文件路径
    bash "$ROOT/scripts/compliance.sh" $files || exit 1
  else
    echo "  ✅ 无 append-only 声明（.harness/append-only.txt 空或全注释）"
  fi
else
  echo "  ✅ 无 append-only.txt（未声明纯追加文件）"
fi
echo

echo "== 2/6 构建面（可选：.harness/build-step.sh 填入命令即启用，失败=阻塞）=="
# 依据（2026-12-04 消费者项目实测，2026-12-08 上模为语言中立钩子）：重构建/预热的失败 = 无可交付物，
# 应在 verify 全量之前独立失败并打印末尾详情——与消费闸门同一构建面预热后，verify 内的构建变 no-op，
# 消除「两条构建命令互扫重编」的重复 pass。消费者项目把语言专属构建命令填进 .harness/build-step.sh
# 围栏；纯注释 = 未声明（同 append-only.txt 口径）；模板语言中立（lang-neutral 闸门），scripts/ 不嵌具体工具链命令。
# 启用判定容忍缩进：行首空白后的非注释命令同样算启用（评审 P1：只认行首非空白会让缩进命令静默跳过 = 假绿面）。
BUILD_STEP=".harness/build-step.sh"
if [ -f "$BUILD_STEP" ] && grep -qE '^[[:space:]]*[^#[:space:]]' "$BUILD_STEP"; then
  BUILD_LOG=$(mktemp)
  if ! bash "$BUILD_STEP" >"$BUILD_LOG" 2>&1; then
    echo "❌ 构建面失败（交付阻塞），末尾详情："
    tail -5 "$BUILD_LOG" | sed 's/^/   /'
    exit 1
  fi
  echo "  ✅ 构建面通过（.harness/build-step.sh）"
else
  echo "  （未声明构建面：跳过——按需填 .harness/build-step.sh，纯注释=未启用）"
fi
echo

echo "== 3/6 验证闸门（单次全量，状态文件复用给 4/6 回归对比）=="
if ! bash "$ROOT/scripts/verify.sh" --state > "$TMP"; then
  echo "❌ 状态异常（未配置检查项），不可交付。"
  exit 1
fi
# --state 恒 exit 0，须自查 FAIL 行判定（等价于正常模式的失败检测；cache 项在此路径落盘）
if grep -q $'\tFAIL' "$TMP"; then
  echo "❌ verify 失败项："
  awk -F'\t' '$2=="FAIL" {print "   ❌ "$1}' "$TMP"
  echo "   失败详情：bash scripts/verify.sh"
  exit 1
fi
passed=$(awk -F'\t' '$2=="PASS" {n++} END {print n+0}' "$TMP")
echo "  ✅ verify：$passed 项通过 / 0 失败"
echo

echo "== 4/6 回归对比（baseline check，复用 3/6 状态文件）=="
bash "$ROOT/scripts/baseline.sh" check --from "$TMP" || exit 1
echo

echo "== 5/6 变更摘要与验证指纹缓存 =="
FP=$(bash "$ROOT/scripts/fingerprint.sh" 2>/dev/null || true)
if [ -n "$FP" ]; then
  echo "$FP" > .harness/verify-cache
  echo "  ✅ 验证指纹已缓存（.harness/verify-cache，harness-stop 据此去重）"
fi
git status --porcelain 2>/dev/null | head -20 || true
echo

echo "== 6/6 结论 =="
echo "==> deliver 通过：可交付（exit 0）"
echo "    收口纪律：不要为「保险」再手跑 verify/全量测试——deliver 内部已含全量闸门（单次状态复用）"
echo "    提交纪律：同一批变更一次 commit（代码 + rules + 脚本 + 文档一起，不悬空）"
echo "    高风险变更建议先用 code-reviewer / qa agent 独立验收（产出者 ≠ 验收者）"
exit 0
