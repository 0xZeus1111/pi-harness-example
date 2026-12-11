#!/usr/bin/env bash
# checkpoint —— 回合级工作区快照/恢复（快照机制的单一实现；harness-checkpoint 扩展与 /restore 薄封装引用本脚本）
#
# 契约（tests/harness_test.sh T21 钉住）：
#   snap [label]         临时索引全量快照（含未跟踪新建、遵 .gitignore）；树与末行快照相同 → skip 零新对象（AC2 字面=只比末行，评审 P1-2）
#                        输出含 "turn=N"；N=脚本自持单调序号——pi turnIndex 每 prompt 归零（评审 P1-1），只配当 label，索引键禁用它
#                        同步落跟踪集合 sidecar $D/tracked.N.lst（T-G3F①，T22 钉依赖该命名）；撞号：树同复用 skip、树异自增避让保旧（T-G3F②）
#   mark-fail <msg>      记录失败状态（fail-visible：list/status 可见，不冒充正常）
#   list                 可用快照表 + 上次快照状态
#   restore N [--yes]    无 --yes：呈报影响面（恢复计数 + 快照后新建文件清单）零改动；
#                        --yes：树驱动精确还原——ls-tree 清单 → git restore --source --worktree；
#                        索引已无的路径按快照 sidecar 分流（T-G3F①）：已跟踪→checkout 连索引登记（恢复到删除前态）；
#                        未跟踪→cat-file 内容找回保持未跟踪（P2-N2 收窄，git commit -a 不带工作垃圾）。
#                        严禁 `-- .` 全径 pathspec：按索引解析会删"索引有、树无"的文件=快照后已 staged
#                        新文件被静默删除（QA+评审双实证 P0）。commit 历史零影响；快照后新建只列不删（HC 保守裁决）；
#                        无 sidecar 老快照降级为旧行为（全连索引）并在汇总声明。
#   status               最近快照 ok/fail
# 保留：CHECKPOINT_KEEP（默认 20）超限截尾；prune 仅删不再被保留行引用的 ref（P3-6 一致性）；
#   refs 命名空间 refs/harness-checkpoint/* 零侵入用户分支；产物目录相对项目根，子目录手跑会建错位置（评审 P3-5：在项目根执行）
# 失败纪律（评审 P2）：链上任一步（write-tree/commit-tree/update-ref）失败即 rc≠0 + 不 mark_ok——禁"中段失败报 ok"假绿
# 依赖：git 仓库（B4，非 git 明确报错）；产物 .harness/checkpoints/ 已入 .gitignore（B5）
set -u
D=".harness/checkpoints"
REVS="$D/revs.tsv"
ST="$D/last-status"
KEEP="${CHECKPOINT_KEEP:-20}"
REFNS="refs/harness-checkpoint"

git rev-parse --git-dir >/dev/null 2>&1 || { echo "checkpoint: 当前目录不是 git 仓库（快照机制仅支持 git 项目）" >&2; exit 1; }
mkdir -p "$D"; [ -f "$REVS" ] || : > "$REVS"

cmd="${1:-}"; shift || true
now=$(date '+%Y-%m-%d %H:%M:%S')

mark_ok() { printf 'ok %s %s\n' "$1" "$now" > "$ST"; }

case "$cmd" in
  snap)
    label="${*:-manual}"
    IXH="$D/index.tmp"          # 固定路径复用（评审 P3-1）：超时被杀也自愈（本行先清）
    rm -f "$IXH"
    GIT_INDEX_FILE="$IXH" git read-tree --empty
    # 条件 exclude（P2-N1 修正）：$D 已被 ignore 时 add 本就跳过它，且 exclude 指向被忽略路径会让 git add 报错；
    # 仅在未 ignore 时挂 exclude——两种环下快照产物都不入树（AC2 增量双保险）
    if git check-ignore -q "$D/revs.tsv" 2>/dev/null; then
      GIT_INDEX_FILE="$IXH" git add -A -- . || { rm -f "$IXH"; echo "checkpoint: 临时索引构建失败" >&2; exit 1; }
    else
      GIT_INDEX_FILE="$IXH" git add -A -- . ":(exclude)$D" || { rm -f "$IXH"; echo "checkpoint: 临时索引构建失败" >&2; exit 1; }
    fi
    tree=$(GIT_INDEX_FILE="$IXH" git write-tree)
    rm -f "$IXH"
    [ -n "$tree" ] || { echo "checkpoint: write-tree 失败（对象库异常？）" >&2; exit 1; }
    last=$(awk -F'\t' 'END{if (NF>=3) print $1"\t"$3; else print ""}' "$REVS")
    last_turn="${last%%$(printf '\t')*}"; last_tree="${last#*$(printf '\t')}"
    if [ -z "$last_turn" ]; then turn=0; else turn=$((last_turn + 1)); fi
    if [ -n "$last_tree" ] && [ "$tree" = "$last_tree" ]; then
      mark_ok "skip"
      echo "snap skip（工作区与末行快照 turn=${last_turn} 一致，零新对象）"
      exit 0
    fi
    # 撞号守卫（T-G3F②，评审 P2-1 修正）：候选撞存活 ref——树同=复用（revs 手删后自愈）；树异=自增避让。
    # 复用不再提前 exit：与新建路径共用尾部（sidecar 刷新/revs append/KEEP 裁剪），防裁剪契约在此分支破洞
    note=""; commit=""
    while :; do
      ref_tree=$(git rev-parse -q --verify "$REFNS/$turn^{tree}" || true)
      [ -z "$ref_tree" ] && break
      if [ "$ref_tree" = "$tree" ]; then
        commit=$(git rev-parse -q --verify "$REFNS/$turn")
        note="（撞号同树：复用存活 ref，零新对象）"
        break
      fi
      turn=$((turn + 1))
      note="（撞号自增避让，旧快照保留）"
    done
    # quotePath=false（评审 P2-3）：路径清单不被 C-转义引号化，中文/非 ASCII 名在默认 git 配置机器上分类/找回不失配
    if [ -z "$commit" ]; then
      head=$(git rev-parse -q --verify HEAD)
      if [ -n "$head" ]; then
        commit=$(printf 'harness checkpoint turn %s (%s)' "$turn" "$label" | git commit-tree "$tree" -p "$head")
      else
        commit=$(printf 'harness checkpoint turn %s (%s)' "$turn" "$label" | git commit-tree "$tree")
      fi
      [ -n "$commit" ] || { echo "checkpoint: commit-tree 失败" >&2; exit 1; }
      git -c core.quotePath=false ls-files > "$D/tracked.$turn.lst" || { echo "checkpoint: 跟踪清单 sidecar 写入失败" >&2; exit 1; }   # P3：先清单后 ref，失败不留"有 ref 无清单"半态
      git update-ref "$REFNS/$turn" "$commit" || { rm -f "$D/tracked.$turn.lst"; echo "checkpoint: update-ref 失败" >&2; exit 1; }
    else
      git -c core.quotePath=false ls-files > "$D/tracked.$turn.lst" || { echo "checkpoint: 跟踪清单 sidecar 刷新失败" >&2; exit 1; }   # P2-1：复用时清单刷新到本次快照时点
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$turn" "$commit" "$tree" "$now" "$label" >> "$REVS"
    total=$(wc -l < "$REVS" | tr -d ' ')
    if [ "$total" -gt "$KEEP" ]; then
      tail -n "$KEEP" "$REVS" > "$REVS.tmp" && mv "$REVS.tmp" "$REVS"
      # 存活集合外的 ref 才删（revs 现行为唯一真相）
      for old in $(git for-each-ref --format='%(refname)' "$REFNS" | sed "s|^$REFNS/||"); do
        awk -F'\t' -v t="$old" '$1==t{found=1} END{exit !found}' "$REVS" || { git update-ref -d "$REFNS/$old" 2>/dev/null || true; rm -f "$D/tracked.$old.lst"; }
      done
    fi
    mark_ok "turn $turn"
    echo "snap ok turn=$turn commit=$commit label=$label${note}"
    ;;
  mark-fail)
    printf 'fail %s %s\n' "${1:-unknown}" "$now" > "$ST"
    echo "status: 已记录失败（fail-visible）"
    ;;
  list)
    if [ -s "$REVS" ]; then
      awk -F'\t' '{printf "  turn %-4s %s  %-20s %s\n", $1, $4, substr($2, 1, 8), $5}' "$REVS"
    else
      echo "  （无快照：turn_end 未触发或全被保留上限裁剪）"
    fi
    bash "$0" status
    ;;
  restore)
    n="${1:-}"
    [ -n "$n" ] || { echo "usage: checkpoint.sh restore <turn> [--yes]" >&2; exit 1; }
    commit=$(git rev-parse -q --verify "$REFNS/$n") || {
      echo "checkpoint: 快照 ${n} 不存在或已被保留上限裁剪" >&2
      echo "可用回合: $(awk -F'\t' '{printf "%s ", $1}' "$REVS")（详见 list）" >&2
      exit 1
    }
    st=$(git -c core.quotePath=false diff --name-status "$commit")
    # 快照后新建 = diff 的 A + R/C 行新路径（git mv 产物，T-G3F③报数对账）+ 未跟踪（diff 不列，ls-files --others 补）
    added=$( { printf '%s\n' "$st" | awk -F'\t' '$1 ~ /^A/ {print $2}; $1 ~ /^[RC]/ {print $3}'; git -c core.quotePath=false ls-files --others --exclude-standard; } | sort -u | grep -v '^$' || true )
    nadd=$(printf '%s\n' "$added" | grep -c . || true)
    nres=$(printf '%s\n' "$st" | grep -cE '^(M|D|T|R|C)' || true)
    LST="$D/tracked.$n.lst"
    sidecar="有"; [ -s "$LST" ] || sidecar="无"
    # 零半程预扫（评审复检 P0）：git restore --worktree 遇"树内文件路径、工作区为目录"会删整个目录（含目录内未跟踪内容）换文件且 rc=0——销毁点在分流/守卫之前，必须最先拦。
    # 预扫与销毁侧同用 -z NUL 清单（终检 P2：quotePath=false 只豁免非 ASCII，含 " \ 的病态名仍被 C-引号化→行读失明，围栏拦截集必须=销毁集）
    CONF="$D/.conflict.tmp"; : > "$CONF"
    git -c core.quotePath=false ls-tree -r -z --name-only "$commit" | while IFS= read -r -d '' p; do
      [ -d "$p" ] && printf '%s\0' "$p" >> "$CONF"
    done
    nconf=$(tr -dc '\0' < "$CONF" | wc -c | tr -d ' ')
    if [ "$nconf" -gt 0 ]; then
      [ "${2:-}" = "--yes" ] && exec 1>&2    # 执行失败时指引走 stderr（评审 P3：扩展 catch 只读 stderr，否则用户看不到冲突原因）
      echo "restore 预览 turn=${n}：⚠ 类型冲突 ${nconf} 处——快照里是文件、工作区现在是目录（restore 会删目录换文件，违背只列不删）："
      tr '\0' '\n' < "$CONF" | head -20 | sed 's/^/  冲突 /'
      echo "请人工处置冲突路径后重试（未做任何改动）"
      rm -f "$CONF"
      [ "${2:-}" = "--yes" ] && exit 1
      exit 0
    fi
    rm -f "$CONF"
    if [ "${2:-}" != "--yes" ]; then
      echo "restore 预览 turn=${n}：${nres} 处改动/删失将还原；${nadd} 个快照后新建（含改名产物/已 staged/已 commit）不会被删除："
      [ -n "$added" ] && printf '%s\n' "$added" | head -20 | sed 's/^/  保留 /'
      [ "$nadd" -gt 20 ] && echo "  …（仅列前 20，共 ${nadd} 个）"
      if [ "$sidecar" = "有" ]; then
        echo "找回分流：快照时已跟踪→连索引登记；快照时未跟踪→按未跟踪找回（不入索引）"
      else
        echo "找回分流：跟踪清单缺失（老快照）→降级为全部连索引登记找回"
      fi
      echo "确认后加 --yes 执行（不影响 commit 历史；索引仅用于找回被 git 移除的文件）"
      exit 0
    fi
    git ls-tree -r --name-only -z "$commit" | git restore --source="$commit" --worktree --pathspec-from-file=- --pathspec-file-nul || { echo "checkpoint: restore 执行失败（零半程承诺：请检查后重试）" >&2; exit 1; }
    # 索引缺失路径按 sidecar 分流（T-G3F①）：已跟踪→checkout 连索引；未跟踪→cat-file 纯内容找回（不触索引）
    MISS="$D/.revive.tmp"; UNTR="$D/.untracked.tmp"
    : > "$MISS"; : > "$UNTR"
    git -c core.quotePath=false ls-tree -r --name-only "$commit" | while IFS= read -r p; do
      git ls-files --error-unmatch -- "$p" >/dev/null 2>&1 && continue
      if [ "$sidecar" = "有" ] && ! grep -Fxq -e "$p" "$LST"; then printf '%s\n' "$p" >> "$UNTR"; else printf '%s\n' "$p" >> "$MISS"; fi
    done
    nrevive=$(grep -c . "$MISS" || true)
    if [ "$nrevive" -gt 0 ]; then
      git checkout "$commit" --pathspec-from-file="$MISS" || { rm -f "$MISS" "$UNTR"; echo "checkpoint: 找回被删文件失败" >&2; exit 1; }
    fi
    nuntr=0
    if [ -s "$UNTR" ]; then
      while IFS= read -r p; do
        mkdir -p "$(dirname "$p")"
        [ -L "$p" ] && rm -f "$p"    # 禁穿写：重定向跟随符号链接会改到链接目标（T21 真实血案：fakebin/bash 差点写系统 bash）
        mode=$(git ls-tree "$commit" -- "$p" | head -1 | awk '{print $1}')
        if [ "$mode" = "120000" ]; then
          [ -d "$p" ] && { rm -f "$MISS" "$UNTR"; echo "checkpoint: 路径现为目录，不能以符号链接找回" >&2; exit 1; }   # 评审 P2-2：ln -s 遇目录会在目录内建链假报成功
          [ -e "$p" ] && rm -f "$p"
          tgt=$(git cat-file blob "$commit:$p") && ln -s "$tgt" "$p" || { rm -f "$MISS" "$UNTR"; echo "checkpoint: 未跟踪符号链接找回失败" >&2; exit 1; }
        else
          git cat-file blob "$commit:$p" > "$p" || { rm -f "$MISS" "$UNTR"; echo "checkpoint: 未跟踪找回失败" >&2; exit 1; }
        fi
      done < "$UNTR"
      nuntr=$(grep -c . "$UNTR" || true)
    fi
    rm -f "$MISS" "$UNTR"
    tail_msg="重新登记被 git 移除的 ${nrevive} 个（快照时已跟踪，含索引）"
    [ "$nuntr" -gt 0 ] && tail_msg="${tail_msg}；按未跟踪找回 ${nuntr} 个（快照时未跟踪，不入索引）"
    [ "$sidecar" = "无" ] && tail_msg="${tail_msg}（无跟踪清单：降级为全部连索引找回，老快照行为）"
    echo "✅ 已恢复到快照 ${n}：还原 ${nres} 处改动/删失；保留快照后新建 ${nadd} 个（未删除）；${tail_msg}"
    ;;
  status)
    if [ -f "$ST" ]; then
      case "$(head -c 3 "$ST")" in
        ok\ ) echo "最近快照: 正常（$(cat "$ST")，无失败）" ;;
        *)    echo "最近快照: $(cat "$ST")" ;;
      esac
    else
      echo "最近快照: 无记录（视为无失败）"
    fi
    echo "保留上限: ${KEEP}（现存 $(wc -l < "$REVS" | tr -d ' ') 个快照）"
    ;;
  *)
    echo "usage: checkpoint.sh <snap|list|restore|status|mark-fail> [args]" >&2
    exit 1
    ;;
esac
