#!/usr/bin/env bash
# harness confgate —— 闸门配置面证据对账（AGENTS.md 禁区 3 的机械化）
#
# 判据：禁区 3 所列五件配置面文件相对 HEAD 有改动时，current.md 的 Human Confirmation 节内
#   必须存在「已勾选 + 用户回复证据 + 点名该文件」的条目，否则 exit 1 交付阻塞。
#   理由：verify.sh 退出码是"完成"的唯一判据，而这些文件定义了判据本身——改考卷必须留
#   人类批准证据，与 HC「无痕自勾」同一防线思路。
# 清单与 AGENTS.md 禁区 3 同步（语义单源在 AGENTS.md，本脚本是其机械实现）：
#   checks.tsv / required-files.txt / forbidden.txt / append-only.txt / memory.tsv
# HC 勾选证据判定委托 scripts/tasklist.sh --confirm（与 --audit 同款单源口径，复刻判定 = 漂移源）。
# 口径声明（与 HC-GATE 一致）：拦无意非安全边界——bash 直接改文件属软约束不覆盖；
#   deliver 时阻塞不拦编辑（guard 放行 .harness/ 是有意设计，propose 段要写配置草案）。
# 仅对账 HEAD 里存在且被改动的文件（新形态钉：删除/改写/暂存三形态全覆盖——删考卷是最强篡改）；
# 从未入 HEAD 的文件不在基线面（无"篡改既有考卷"语义）；判据基准取 HEAD 而非 index：先 `git rm` 再对账
# 若按 index 口径会盲掉暂存删除形态。
# 非 git 仓 / 无 HEAD：静默 exit 0（无 diff 概念即过，不假红不假绿，同 hygiene 口径）。
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

git rev-parse --verify HEAD >/dev/null 2>&1 || exit 0

CONFIG_FILES=".harness/checks.tsv .harness/required-files.txt .harness/forbidden.txt .harness/append-only.txt .harness/memory.tsv"

changed=""
for f in $CONFIG_FILES; do
  git cat-file -e "HEAD:$f" 2>/dev/null || continue
  git diff --quiet HEAD -- "$f" 2>/dev/null || changed="$changed $f"
done
[ -z "$changed" ] && exit 0

missing=""
for f in $changed; do
  base=$(basename "$f")
  if ! bash "$ROOT/scripts/tasklist.sh" --confirm "$base"; then
    missing="$missing $base"
  fi
done

if [ -n "$missing" ]; then
  echo "❌ CONFIG-UNAPPROVED: 闸门配置面文件被改动，current.md HC 节无点名证据（勾选+用户回复）:$missing"
  echo "   改考卷 = 改证据链（AGENTS.md 禁区 3）。补救：与用户确认后在 current.md HC 节勾选并附「用户回复：<摘要>」且点名文件名，或回滚改动（git checkout -- <文件>）。"
  echo "   口径：拦无意非安全边界；本对账仅在交付时阻塞，不拦编辑（propose 段可写草案）。"
  exit 1
fi
exit 0
