#!/usr/bin/env bash
# harness taskid-leak —— 架构规约 §5.3（任务编号不出任务文档域）的机器闸门
#
# 编号注册表：.harness/tasks/**/*.md 标题行「首 token」编号（`^#+ <ID>`，含至少一个数字；
#   裸 P0–P3 为通用严重度词汇内置跳过）。propose 侧契约：任务编号必须写成标题首 token。
#   已知覆盖边界（§5.3 同步声明，评审轴人工兜底）：非首 token 编号、AC/HC 条目号、
#   字母直拼 camelCase（TaskS4Handler）不进检测；边界拼接（S4FastForward）已覆盖。
# 精判形态（整行词边界匹配，大小写敏感；先判后截断，防截断处造出假边界）：
#   大写原形（注释前缀）+ 去分隔小写形（snake/文件名）+ `[非字母数字]ID[A-Z]` 拼接形。
#   core 形不用 -i：否则 s4 类短形误配十六进制/URL（结构性假红）。
# 扫描域：git tracked + untracked（不含 gitignored），排除任务文档域(.harness)/规则域(.pi)/
#   模板元文件(CHANGELOG/LICENSE/.gitignore)/构建与运行产物；本脚本自身排除（防自噬）。
#   路径取用强制 core.quotePath=false：CI runner 默认 true 会把非 ASCII 路径输出为带引号
#   八进制转义串，使排除前缀与命中匹配双双失配（本地绿/CI 红的跨环境误报根因）；
#   确定性不依赖运行者 git 配置。
# 豁免：.harness/taskid-allow.txt —— 裸行 `<ID>` = 全域豁免（长期领域撞名词）；
#   `ID<TAB>路径前缀` = 仅历史文件豁免（同 ID 新文件泄漏仍红）。理由写独立注释行。
# 性能：合并 alternation 一次全树粗筛候选，再逐编号精判（无泄漏仓毫秒级）。
# 非 git 仓 / 无任务文档 / 注册表空 / 无候选 → 静默通过（silent 口径：PASS 零输出）。
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 0
TASKS=".harness/tasks"
ALLOW=".harness/taskid-allow.txt"
[ -d "$TASKS" ] || exit 0
git rev-parse --git-dir >/dev/null 2>&1 || exit 0

EXCLUDE='^(\.harness/|\.pi/|\.github/|scripts/taskid-leak\.sh$|assets/|node_modules/|target/|dist/|build/|vendor/|logs/|\.wiki/)|^(CHANGELOG|LICENSE|\.gitignore)'

ids=$(grep -rh --include='*.md' -oE '^#{1,6}[[:space:]]+[A-Z][A-Za-z0-9-]*[0-9][A-Za-z0-9-]*' "$TASKS" 2>/dev/null \
  | sed -E 's/^#+[[:space:]]+//' | grep -vxE 'P[0-3]' | sort -u)

# 全域豁免（裸 ID 行；-F 防元字符整批误豁免；注释/空行/带 TAB 行不匹配裸 ID）
if [ -f "$ALLOW" ] && [ -n "$ids" ]; then
  ids=$(printf '%s\n' "$ids" | grep -vxF -f "$ALLOW" 2>/dev/null || true)
fi
[ -n "$ids" ] || exit 0

files=$( { git -c core.quotePath=false ls-files; git -c core.quotePath=false ls-files --others --exclude-standard; } 2>/dev/null | sort -u | grep -vE "$EXCLUDE" )
[ -n "$files" ] || exit 0

# 粗筛 alternation（-i 只为缩小候选集；精判规则见下）
alt=$(printf '%s\n' "$ids" | awk '{ id=$0; c=tolower(id); gsub(/[-_ ]/,"",c); print id; print c }' | sort -u | paste -sd'|' -)
content_cand=$(printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 grep -lIiE "(${alt})" 2>/dev/null || true)
name_cand=$(printf '%s\n' "$files" | grep -iE "(^|[^[:alnum:]])(${alt})([^[:alnum:]]|$)" || true)
cand=$(printf '%s\n%s\n' "$content_cand" "$name_cand" | grep -v '^[[:space:]]*$' | sort -u)
[ -n "$cand" ] || exit 0

TAB=$(printf '\t')
# 注册表小写集（含 core 形）：扫短编号时命中的整词若本身就是在册编号（如扫 S1 实际命中在册的 S1F 整词），
# 交给该编号自身精判，防短编号把长编号的每次出现误报成拼接形
reglower=$(printf '%s\n' "$ids" | awk '{ print tolower($0); c=tolower($0); gsub(/[-_ ]/,"",c); print c }' | sort -u | tr '\n' ' ')
rc=0
for id in $ids; do
  core=$(printf '%s' "$id" | tr 'A-Z' 'a-z' | sed 's/[-_ ]//g')
  [ -n "$core" ] || core="$id"
  pat="(^|[^[:alnum:]])(${id}|${core})([^[:alnum:]]|$)"
  name_hits=$(printf '%s\n' "$name_cand" | grep -E "$pat" | sed "s|^|FILE${TAB}|" | head -6)
  body_hits=$(printf '%s\n' "$cand" | tr '\n' '\0' | xargs -0 grep -IHnE "$pat" 2>/dev/null \
    | sed "s|^|BODY${TAB}|" | sort -u | head -6)
  camel_hits=$(printf '%s\n' "$cand" | tr '\n' '\0' | xargs -0 grep -IHnoE "[^A-Za-z0-9]${id}[A-Za-z0-9]+|^${id}[A-Za-z0-9]+" 2>/dev/null \
    | awk -v reg=" ${reglower}" -v id="$id" '{ m=$0; sub(/^.*:[0-9]+:/,"",m); sub(/^[^A-Za-z0-9]/,"",m); l=tolower(m);
        if (index(reg, " " l " ") > 0) next;
        rest=substr(m, length(id)+1); if (rest ~ /^[0-9]+$/) next;   # 纯数字延续（A12/U128 型）=数值不是任务编号拼接；字母延续才报
        print }' \
    | while IFS= read -r m; do f=${m%%:*}; ln=$(printf '%s' "$m" | cut -d: -f2); tok=$(printf '%s' "$m" | sed 's/^[^:]*:[^:]*://'); sub=$(printf '%s' "$tok" | sed 's/^[^A-Za-z0-9]//'); printf '%s\n' "$f:$ln:拼接形命中: $sub"; done \
    | sed "s|^|CAMEL${TAB}|" | sort -u | head -6)
  hits=$(printf '%s\n%s\n%s\n' "$name_hits" "$body_hits" "$camel_hits" | grep -v '^[[:space:]]*$' || true)
  [ -n "$hits" ] || continue

  # 路径限定豁免：`ID<TAB>前缀` 只豁免该路径前缀下的命中行，其余照常红
  if [ -f "$ALLOW" ]; then
    while IFS="$TAB" read -r a_id a_path || [ -n "${a_id:-}" ]; do
      [ "${a_id:-}" = "$id" ] || continue
      case "${a_path:-}" in ''|'#'*) continue ;; esac
      hits=$(printf '%s\n' "$hits" | awk -F"$TAB" -v p="$a_path" '{
        if (NF < 2) { print; next }
        if (index($2, p) != 1) print }')
    done < "$ALLOW"
  fi
  hits=$(printf '%s\n' "$hits" | grep -v '^[[:space:]]*$' || true)
  [ -n "$hits" ] || continue

  rc=1
  echo "❌ [${id}] 任务编号出了任务文档域（architecture.md §5.3：命名用领域语言，追溯放 commit message）"
  printf '%s\n' "$hits" | sed "s|^FILE${TAB}|    文件名: |; s|^BODY${TAB}|    |; s|^CAMEL${TAB}|    |" | cut -c1-180 | head -8
  echo "    处置：重命名为领域语言；确属撞名领域术语/历史资产则在 .harness/taskid-allow.txt 加一行（裸 ID=全域；ID+TAB+路径前缀=仅历史文件；文件不存在则新建）"
done
exit $rc
