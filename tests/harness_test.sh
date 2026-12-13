#!/usr/bin/env bash
# harness 小测试 —— 在临时工程跑通 verify/baseline/memory/compliance，断言退出码。
# 用法：bash tests/harness_test.sh
# cache 前提约定（真仓 checks.tsv 把本套件标了 mode=cache）：新增用例禁止引入对 gitignored
#   输入的行为依赖——缓存键只覆盖 git 可见内容，漏依赖 = 假绿方向。
set -eu
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

cp -r "$ROOT/scripts" "$ROOT/.harness" "$T/"
cd "$T"
# 封闭性：清掉项目真配置（required-files/memory/current.md 是部署时填的，测试不依赖它们）
: > .harness/required-files.txt
: > .harness/memory.tsv
rm -f .harness/tasks/current.md
rm -rf "$T/.harness/checkpoints"   # 真仓 turn_end 自动快照产物会随 cp 入沙箱并被 git add -A tracked（T15 同坑教训）——套件级隔离，非测试逻辑修改

# 配置面释放（deliver 配置面对账为 HEAD 口径：考卷须在 HEAD 诞生前排除，且 checkpoint restore 按
# sidecar 连索引找回+定点 commit 会把它们带回基线——故按段重申「摘除并 commit 固化」；只提交摘除，
# 不 add -A（T22 残骸嵌套仓会让 add 全量 fatal）。tracked 改动拦截强度由 T33 自仓实测）
release_gate_configs() {
  git rm -r --cached -q --ignore-unmatch -- .harness/checks.tsv .harness/required-files.txt .harness/forbidden.txt .harness/append-only.txt .harness/memory.tsv >/dev/null 2>&1
  git commit -qm harness-release-gate-configs >/dev/null 2>&1 || true
  # 红线：本函数用全 index 提交，新调用点必须保证入口无无关 staged 残留（现有三处均段首调用，成立）
  return 0
}

echo "== T1: verify 全绿 =="
printf 'smoke\ttrue\n' > .harness/checks.tsv
bash scripts/verify.sh --quiet && echo "  ✅ PASS verify-ok"

echo "== T2: baseline 新增失败阻塞 =="
bash scripts/baseline.sh snap >/dev/null
printf 'smoke\tfalse\n' > .harness/checks.tsv
if bash scripts/baseline.sh check >/dev/null 2>&1; then
  echo "  ❌ FAIL baseline 未阻塞"; exit 1
else
  echo "  ✅ PASS baseline-blocks-new-failure"
fi

echo "== T3: 踩坑记忆 → Guardrail 自动进 verify =="
printf 'smoke\ttrue\n' > .harness/checks.tsv
bash scripts/memory.sh add --symptom 症状 --root-cause 根因 --fix 修复 --guardrail 防复发 --detection true >/dev/null
out=$(bash scripts/verify.sh)
echo "$out" | grep -q "guardrail:M000" || { echo "  ❌ FAIL guardrail 未注册（应为 guardrail:M000）"; exit 1; }
echo "$out" | grep -q "通过 / 0 失败" || { echo "  ❌ FAIL verify 未全绿"; exit 1; }
echo "  ✅ PASS memory-guardrail-registered"

echo "== T4: memory 五段缺段报错 =="
if bash scripts/memory.sh add --symptom only >/dev/null 2>&1; then
  echo "  ❌ FAIL 缺段未拦截"; exit 1
else
  echo "  ✅ PASS memory-requires-five-segments"
fi

echo "== T5: compliance 拦截删除 =="
git init -q . && git config user.email t@t && git config user.name t
seq 1 6 > app.md && git add app.md && git commit -qm init
COMPLIANCE_DELETE_THRESHOLD=0 bash scripts/compliance.sh app.md >/dev/null || { echo "  ❌ FAIL 无删除应通过"; exit 1; }
echo "  ✅ PASS compliance-append-ok"
tail -n 2 app.md > app2.md && mv app2.md app.md   # 删除 4 行（可移植，不依赖 BSD/GNU sed）
if COMPLIANCE_DELETE_THRESHOLD=0 bash scripts/compliance.sh app.md >/dev/null 2>&1; then
  echo "  ❌ FAIL compliance 未拦截删除"; exit 1
else
  echo "  ✅ PASS compliance-blocks-deletion"
fi

echo "== T6: TDD 闸门——required-files 缺验收测试即阻塞 =="
printf 'smoke\ttrue\n' > .harness/checks.tsv
printf 'acceptance/run.sh\n' > .harness/required-files.txt
if bash scripts/verify.sh --quiet >/dev/null 2>&1; then
  echo "  ❌ FAIL 缺验收测试应阻塞"; exit 1
else
  echo "  ✅ PASS tdd-gate-blocks-missing-acceptance-test"
fi
printf 'acceptance/run.sh\n' > .harness/required-files.txt
mkdir -p acceptance && touch acceptance/run.sh
bash scripts/verify.sh --quiet >/dev/null 2>&1 || { echo "  ❌ FAIL 测试就位后应放行"; exit 1; }
echo "  ✅ PASS tdd-gate-passes-when-test-exists"

echo "== T7: 空矩阵防空转（未配置检查项应阻塞）=="
: > .harness/checks.tsv
: > .harness/required-files.txt
: > .harness/memory.tsv
if bash scripts/verify.sh --quiet >/dev/null 2>&1; then
  echo "  ❌ FAIL 空矩阵应阻塞"; exit 1
else
  echo "  ✅ PASS empty-matrix-blocks"
fi

echo "== T8: deliver 一条命令收尾 =="
printf 'smoke\ttrue\n' > .harness/checks.tsv
bash scripts/baseline.sh snap >/dev/null
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 健康状态 deliver 应通过"; exit 1; }
echo "  ✅ PASS deliver-ok"
printf 'smoke\tfalse\n' > .harness/checks.tsv
if bash scripts/deliver.sh >/dev/null 2>&1; then
  echo "  ❌ FAIL 引入失败后 deliver 应阻塞"; exit 1
else
  echo "  ✅ PASS deliver-blocks-on-failure"
fi

echo "== T9: 空命令假绿防护（空格分隔 / 空命令应 FAIL 而非假绿）=="
printf 'smoke false\n' > .harness/checks.tsv
if bash scripts/verify.sh --quiet >/dev/null 2>&1; then
  echo "  ❌ FAIL 空格分隔应阻塞（bash -c \"\" 恒 0 假绿，验证从未真跑）"; exit 1
else
  echo "  ✅ PASS space-separated-blocks"
fi
printf 'smoke\t\n' > .harness/checks.tsv
if bash scripts/verify.sh --quiet >/dev/null 2>&1; then
  echo "  ❌ FAIL 空命令应阻塞"; exit 1
else
  echo "  ✅ PASS empty-command-blocks"
fi
printf 'smoke\ttrue\n' > .harness/checks.tsv
bash scripts/verify.sh --quiet >/dev/null 2>&1 || { echo "  ❌ FAIL 正常 TAB 行应放行"; exit 1; }
echo "  ✅ PASS valid-tab-passes"
printf 'a\ttrue\nbroken\t\nc\ttrue\n' > .harness/checks.tsv
out=$(bash scripts/verify.sh) || true
printf '%s\n' "$out" | grep -qx '✅ c' || { echo "  ❌ FAIL 空命令行后续检查仍须被执行（旧版 set -u 崩溃中断路径回归钉）"; exit 1; }
printf 'M000\tsym\troot\tfix\tgr\t\n' > .harness/memory.tsv
if bash scripts/verify.sh --quiet >/dev/null 2>&1; then
  echo "  ❌ FAIL memory Detection 为空应阻塞"; exit 1
else
  echo "  ✅ PASS memory-empty-detection-blocks"
fi

echo "== T10: silent 模式（退出 0 但有输出 = 假绿，应阻塞）=="
: > .harness/memory.tsv
printf 'noisy\techo issue\tsilent\n' > .harness/checks.tsv
if bash scripts/verify.sh --quiet >/dev/null 2>&1; then
  echo "  ❌ FAIL silent 模式有输出应阻塞"; exit 1
else
  echo "  ✅ PASS silent-output-blocks"
fi
printf 'clean\ttrue\tsilent\n' > .harness/checks.tsv
bash scripts/verify.sh --quiet >/dev/null 2>&1 || { echo "  ❌ FAIL silent 模式无输出应放行"; exit 1; }
echo "  ✅ PASS silent-clean-passes"
printf 'gofmt-style\tprintf "bad.go"\tsilent\n' > .harness/checks.tsv
if bash scripts/verify.sh --quiet >/dev/null 2>&1; then
  echo "  ❌ FAIL 模拟 gofmt -l 输出应阻塞"; exit 1
else
  echo "  ✅ PASS silent-gofmt-style-blocks"
fi

echo "== T11: Human Confirmation 机械校验（deliver 硬闸门）=="
: > .harness/memory.tsv
printf 'smoke\ttrue\n' > .harness/checks.tsv
bash scripts/baseline.sh snap >/dev/null
mkdir -p .harness/tasks
printf '# Human Confirmation\n- [ ] 假设 1 未确认\n' > .harness/tasks/current.md
if bash scripts/deliver.sh >/dev/null 2>&1; then
  echo "  ❌ FAIL 未勾选 HC 应阻塞 deliver"; exit 1
else
  echo "  ✅ PASS deliver-blocks-unchecked-hc"
fi
printf '# Human Confirmation\n- [x] 假设 1 | 用户回复：同意\n' > .harness/tasks/current.md
if bash scripts/deliver.sh >/dev/null 2>&1; then
  echo "  ❌ FAIL 空壳 current.md 应阻塞（已勾选但无任务规格正文，弱点③）"; exit 1
else
  echo "  ✅ PASS deliver-blocks-empty-shell-hc"
fi
printf '# Task\nGET user by id\n# Scope\n只改 handler\n# Human Confirmation\n- [x] 假设 1 已确认（无回复证据）\n' > .harness/tasks/current.md
if bash scripts/deliver.sh >/dev/null 2>&1; then
  echo "  ❌ FAIL 无痕自勾应阻塞（- [x] 无「用户回复：」证据 = 不算审批）"; exit 1
else
  echo "  ✅ PASS deliver-blocks-traceless-selfcheck"
fi
printf '# Task\nGET user by id\n# Scope\n只改 handler\n# Diagnostics\n- 复现命令：bash tests/harness_test.sh\n# Human Confirmation\n- [x] 假设 1 | 用户回复：同意按此实现\n' > .harness/tasks/current.md
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 完整审批应放行 deliver"; exit 1; }
echo "  ✅ PASS deliver-passes-complete-hc"
rm -f .harness/tasks/current.md

echo "== T12: deliver 集成 append-only 合规 =="
printf 'smoke\ttrue\n' > .harness/checks.tsv
bash scripts/baseline.sh snap >/dev/null
seq 1 6 > app2.md && git add app2.md && git commit -qm add-app2
printf 'app2.md\n' > .harness/append-only.txt
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 合规声明（无删除）下 deliver 应通过"; exit 1; }
echo "  ✅ PASS deliver-with-append-ok"
tail -n 2 app2.md > app3.md && mv app3.md app2.md   # 删除 4 行 = 整页重写信号
if bash scripts/deliver.sh >/dev/null 2>&1; then
  echo "  ❌ FAIL 声明文件被重写应阻塞 deliver"; exit 1
else
  echo "  ✅ PASS deliver-blocks-append-violation"
fi
rm -f .harness/append-only.txt

echo "== T13: deliver 写验证指纹缓存（供 harness-stop 去重；缓存不绕闸门）=="
printf 'smoke\ttrue\n' > .harness/checks.tsv
bash scripts/baseline.sh snap >/dev/null
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 健康状态 deliver 应通过"; exit 1; }
[ -s .harness/verify-cache ] || { echo "  ❌ FAIL deliver 全绿后应写 .harness/verify-cache（工作区内容指纹）"; exit 1; }
FP1=$(cat .harness/verify-cache)
printf 'smoke\tfalse\n' > .harness/checks.tsv
if bash scripts/deliver.sh >/dev/null 2>&1; then
  echo "  ❌ FAIL 缓存不应让失败闸门假绿"; exit 1
fi
[ "$(cat .harness/verify-cache)" = "$FP1" ] || { echo "  ❌ FAIL deliver 失败时不得刷新缓存"; exit 1; }
echo "  ✅ PASS deliver-writes-verify-cache"
printf 'smoke2\ttrue\n' > .harness/checks.tsv   # 真实内容变更（非同名恢复），指纹必须跟随
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 修复后 deliver 应通过"; exit 1; }
[ "$(cat .harness/verify-cache)" != "$FP1" ] || { echo "  ❌ FAIL 工作区内容变更后指纹应变化（防假绿复用）"; exit 1; }
echo "  ✅ PASS verify-cache-fingerprint-tracks-content"
FP2=$(cat .harness/verify-cache)
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 重复 deliver 应通过"; exit 1; }
# v2 格式：at= 每次写入必变（审计戳），稳定性判据落在参与短路的 fp 键上（格式裁决见 CHANGELOG 2026-12-13）
[ "$(grep '^fp=' .harness/verify-cache)" = "$(grep '^fp=' <<< "$FP2")" ] || { echo "  ❌ FAIL 工作区未变时 fp 键应稳定（才能命中）"; exit 1; }
echo "  ✅ PASS verify-cache-stable-when-unchanged"
# fingerprint.sh 存在性敏感：先提交基线使 tracked 半边干净，再验证空文件增删/tracked 变更
git add -A >/dev/null 2>&1 && git commit -qm t13-base >/dev/null 2>&1
release_gate_configs   # 基线含考卷时立即摘除固化；不含则 no-op
FPA=$(bash scripts/fingerprint.sh)
touch empty_scratch.rs
[ "$(bash scripts/fingerprint.sh)" != "$FPA" ] || { echo "  ❌ FAIL 新增空文件指纹未变（存在性盲区→缓存假绿）"; exit 1; }
rm -f empty_scratch.rs
[ "$(bash scripts/fingerprint.sh)" = "$FPA" ] || { echo "  ❌ FAIL 删除后指纹应回到原值（可重现性）"; exit 1; }
echo x >> app2.md   # tracked 文件（git diff 半边，基线已干净→checkout 可精确复原）
[ "$(bash scripts/fingerprint.sh)" != "$FPA" ] || { echo "  ❌ FAIL tracked 变更指纹应变化（diff 半边盲区）"; exit 1; }
git checkout -- app2.md
[ "$(bash scripts/fingerprint.sh)" = "$FPA" ] || { echo "  ❌ FAIL 还原 tracked 变更后指纹应复原"; exit 1; }
echo "  ✅ PASS fingerprint-sensitive-to-existence-and-tracked-diff"
# 缓存失效根本钉：指纹域含 HEAD 自身——提交新内容后工作区仍干净，指纹必须变（缓存不得假命中）
FP_BEFORE=$(bash scripts/fingerprint.sh)
echo new_content > fresh_committed.rs && git add fresh_committed.rs && git commit -qm t13-head-domain >/dev/null 2>&1
[ "$(bash scripts/fingerprint.sh)" != "$FP_BEFORE" ] || { echo "  ❌ FAIL commit 后干净树指纹未变（HEAD 不在键内 → 提交内容绕过验证假命中）"; exit 1; }
echo "  ✅ PASS fingerprint-includes-head-domain"

echo "== T14: HC 机械闸门与收口去重防线存在性（防被静默移除）=="
grep -q 'HC-GATE' "$ROOT/.pi/extensions/harness-guard.ts" || { echo "  ❌ FAIL harness-guard 缺 HC-GATE（未确认禁止改源码）"; exit 1; }
grep -q 'VERIFY-CACHE' "$ROOT/.pi/extensions/harness-stop.ts" || { echo "  ❌ FAIL harness-stop 缺 VERIFY-CACHE（settle 前重复全量）"; exit 1; }
grep -q 'deliver.sh' "$ROOT/.pi/skills/implement-feature/SKILL.md" || { echo "  ❌ FAIL implement-feature 收口未指向 deliver 单命令"; exit 1; }
[ -s "$ROOT/scripts/fingerprint.sh" ] || { echo "  ❌ FAIL 指纹缺单一实现脚本"; exit 1; }
grep -q 'fingerprint.sh' "$ROOT/scripts/deliver.sh" && grep -q 'fingerprint.sh' "$ROOT/.pi/extensions/harness-stop.ts" || { echo "  ❌ FAIL deliver/stop 未共用 fingerprint.sh（双实现=漂移源）"; exit 1; }
grep -q '用户回复' "$ROOT/.pi/extensions/harness-guard.ts" || { echo "  ❌ FAIL HC-GATE 缺勾选回复证据校验（无痕自勾可绕）"; exit 1; }
grep -q '用户回复' "$ROOT/scripts/deliver.sh" || { echo "  ❌ FAIL deliver 缺 HC 回复证据校验"; exit 1; }
grep -q 'tasklist.sh' "$ROOT/.pi/extensions/harness-stop.ts" || { echo "  ❌ FAIL harness-stop 待人工判定未复用 tasklist.sh 单源（内联重实现=漂移源，同 fingerprint 教训）"; exit 1; }
! grep -q '用户回复' "$ROOT/.pi/extensions/harness-stop.ts" || { echo "  ❌ FAIL harness-stop 仍自含 HC 伪勾选解析（判定口径单源在 tasklist.sh）"; exit 1; }
grep -q '探针' "$ROOT/AGENTS.md" || { echo "  ❌ FAIL AGENTS 缺数值断言探针先行规则"; exit 1; }
echo "  ✅ PASS hc-gate-and-cache-defense-present"

echo "== T15: mode=cache 逐项内容指纹缓存（命中/FAIL不缓存/失效/绕过）=="
printf '.harness/verify-cache*\n.runs\n.harness/baseline/\n.harness/checkpoints/\n' > .gitignore   # 缓存产物/哨兵文件不进指纹域（真实项目同理，模板 .gitignore 已带；checkpoints=快照产物不入指纹域的套件级预防）
# 逐路径摘除：git rm 多 pathspec 全有或全无（任一路径不在索引即整条 fatal，其余不摘）；
# tracked 的缓存产物改写必进指纹域 → 缓存永不命中（2026-12-03 跨仓对齐日实测病发）
for _p in .harness/verify-cache .harness/verify-cache.checks .harness/baseline; do git rm -r --cached --quiet "$_p" >/dev/null 2>&1 || true; done
rm -f .runs
printf 'slow\tprintf x >> .runs\tcache\n' > .harness/checks.tsv
bash scripts/verify.sh --quiet || { echo "  ❌ FAIL cache 首跑应通过"; exit 1; }
[ "$(wc -c < .runs | tr -d ' ')" = 1 ] || { echo "  ❌ FAIL 首跑应执行命令一次"; exit 1; }
out=$(bash scripts/verify.sh)
case "$out" in *♻️*) ;; *) echo "  ❌ FAIL 内容未变再跑应命中缓存并标注"; exit 1;; esac
[ "$(wc -c < .runs | tr -d ' ')" = 1 ] || { echo "  ❌ FAIL 命中时不得重复执行命令"; exit 1; }
echo x > scratch.txt
bash scripts/verify.sh --quiet || true
[ "$(wc -c < .runs | tr -d ' ')" = 2 ] || { echo "  ❌ FAIL 工作区内容变化应使缓存失效重跑"; exit 1; }
rm -f scratch.txt
printf 'slow\tprintf x >> .runs; false\tcache\n' > .harness/checks.tsv
bash scripts/verify.sh --quiet >/dev/null 2>&1 && { echo "  ❌ FAIL cache 行 FAIL 应阻塞"; exit 1; }
n=$(wc -c < .runs | tr -d ' ')
bash scripts/verify.sh --quiet >/dev/null 2>&1 || true
[ "$(wc -c < .runs | tr -d ' ')" = "$((n+1))" ] || { echo "  ❌ FAIL FAIL 永不缓存：相同内容必须重跑"; exit 1; }
printf 'slow\tprintf x >> .runs\tcache\n' > .harness/checks.tsv
n=$(wc -c < .runs | tr -d ' ')
bash scripts/verify.sh --quiet --no-cache || true
[ "$(wc -c < .runs | tr -d ' ')" = "$((n+1))" ] || { echo "  ❌ FAIL --no-cache 应强制重跑"; exit 1; }
n=$(wc -c < .runs | tr -d ' ')
bash scripts/verify.sh --quiet --test slow || true
[ "$(wc -c < .runs | tr -d ' ')" = "$((n+1))" ] || { echo "  ❌ FAIL --test 聚焦模式应绕过缓存重跑"; exit 1; }
bash scripts/verify.sh --test nosuch --quiet >/dev/null 2>&1 && { echo "  ❌ FAIL --test 无匹配项应 exit 1（防名字打错假绿）"; exit 1; }
bash scripts/verify.sh --quiet >/dev/null   # 当前内容普通跑：落盘 PASS（为 --state 命中创造真实前提，防恒真断言）
n=$(wc -c < .runs | tr -d ' ')
state=$(bash scripts/verify.sh --state)
printf '%s\n' "$state" | grep -qx $'slow\tPASS' || { echo "  ❌ FAIL --state 下缓存命中应报 PASS"; exit 1; }
[ "$(wc -c < .runs | tr -d ' ')" = "$n" ] || { echo "  ❌ FAIL --state 命中不得执行命令（baseline 消费路径零副作用）"; exit 1; }
bash scripts/baseline.sh snap >/dev/null
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 全 cache 行 deliver 应通过"; exit 1; }
n=$(wc -c < .runs | tr -d ' ')
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 重复 deliver 应通过"; exit 1; }
[ "$(wc -c < .runs | tr -d ' ')" = "$n" ] || { echo "  ❌ FAIL 工作区未变时 deliver 收口应经 cache 零执行（提速主场景回归钉）"; exit 1; }
[ -e .harness/verify-cache.checks ] || { echo "  ❌ FAIL deliver 内 verify 应逐项落盘 cache"; exit 1; }
echo "  ✅ PASS verify-mode-cache"

echo "== T16: VERIFY_TIMING=1 逐项计时不改判定语义 =="
printf 'a\ttrue\nb\tfalse\n' > .harness/checks.tsv
rc=0; out=$(VERIFY_TIMING=1 bash scripts/verify.sh 2>&1) || rc=$?
[ "$rc" = 1 ] || { echo "  ❌ FAIL 计时模式退出码语义不变"; exit 1; }
printf '%s\n' "$out" | grep -qE '\[a\] [0-9]+s' || { echo "  ❌ FAIL VERIFY_TIMING 应输出每项耗时"; exit 1; }
out2=$(VERIFY_TIMING=1 bash scripts/verify.sh --quiet 2>&1) || true
printf '%s\n' "$out2" | grep -qE '\[a\]' && { echo "  ❌ FAIL --quiet 下不应输出计时（静默承诺）"; exit 1; }
echo "  ✅ PASS verify-timing"

echo "== T17: 语言中立性 + 防线存在性（防被静默移除）=="
grep -q 'mode=cache' "$ROOT/scripts/verify.sh" || { echo "  ❌ FAIL verify.sh 缺 cache 模式实现"; exit 1; }
grep -q 'fingerprint.sh' "$ROOT/scripts/verify.sh" || { echo "  ❌ FAIL 逐项缓存未共用 fingerprint.sh 单一实现（双实现=漂移源）"; exit 1; }
grep -qiE 'cargo|npm |npx|pytest|go test|mvn|gradle' "$ROOT"/scripts/*.sh && { echo "  ❌ FAIL 模板脚本出现语言专属命令字样"; exit 1; } || true
grep -q 'cache' "$ROOT/.harness/checks.tsv" || { echo "  ❌ FAIL checks.tsv 注释未声明 cache 模式用法"; exit 1; }
echo "  ✅ PASS lang-neutral-and-defense"

echo "== T18: tasklist 未勾项提取 + harness-status 同源注入（进度锚点）=="
mkdir -p .harness/tasks
cat > .harness/tasks/current.md <<'EOF'
# Task
demo
# Acceptance Criteria
- [ ] AC1-未做
- [x] AC2-非HC节无证据不计数
# Human Confirmation
- [ ] 假设A-未确认
- [x] 假设B | 用户回复：同意
- [x] 假设C-无痕自勾
# Verification
- [x] verify-跑过（非HC节自勾）
EOF
out=$(bash scripts/tasklist.sh) || { echo "  ❌ FAIL 有未勾项时 tasklist 应 exit 0"; exit 1; }
printf '%s\n' "$out" | grep -qx 'pending=3' || { echo "  ❌ FAIL 未勾项计数应为3（2×[ ] + HC节内无证据[x]）实际: $(echo "$out" | head -1)"; exit 1; }
for want in 'AC1-未做' '假设A-未确认' '假设C-无痕自勾'; do
  printf '%s\n' "$out" | grep -q "$want" || { echo "  ❌ FAIL 未勾项应显示: $want"; exit 1; }
done
for ban in 'AC2-非HC节' '假设B' 'verify-跑过'; do
  printf '%s\n' "$out" | grep -q "$ban" && { echo "  ❌ FAIL 不应出现（已确认/非HC节勾选）: $ban"; exit 1; } || true
done
rm -f .harness/tasks/current.md
out2=$(bash scripts/tasklist.sh) || { echo "  ❌ FAIL 无 current.md 应 exit 0"; exit 1; }
[ -z "$out2" ] || { echo "  ❌ FAIL 无 current.md 应零输出（Direct 模式零噪音）"; exit 1; }
printf '# Human Confirmation\n- [x] 全部已确认 | 用户回复：同意\n' > .harness/tasks/current.md
printf '%s\n' "$(bash scripts/tasklist.sh)" | grep -qx 'pending=0' || { echo "  ❌ FAIL 无未勾项应报 pending=0（扩展据此注一行）"; exit 1; }
n=0
{ for i in 1 2 3 4 5; do printf -- '- [ ] 条目%d\n' "$i"; done; } > .harness/tasks/current.md
out3=$(TASKLIST_MAX=3 bash scripts/tasklist.sh)
cnt=$(printf '%s\n' "$out3" | grep -c '^- \[ \]') || true
[ "$cnt" = 3 ] || { echo "  ❌ FAIL 上限截断应只剩3条，实际 $cnt"; exit 1; }
printf '%s\n' "$out3" | grep -q 'omitted=2' || { echo "  ❌ FAIL 截断后应标注剩余计数 omitted=2（长度有界契约）"; exit 1; }
printf '%s\n' "$out3" | grep -qx 'pending=5' || { echo "  ❌ FAIL 计数应为截断前全量5"; exit 1; }
[ -s "$ROOT/scripts/tasklist.sh" ] || { echo "  ❌ FAIL 提取逻辑缺单一实现脚本"; exit 1; }
grep -q 'tasklist.sh' "$ROOT/.pi/extensions/harness-status.ts" || { echo "  ❌ FAIL harness-status 未引用 tasklist.sh（解析双实现=漂移源，T14 同款）"; exit 1; }
rm -f .harness/tasks/current.md
echo "  ✅ PASS tasklist-progress-injection"

echo "== T19: diag 单文件诊断 + harness-diag 扩展接线（编辑诊断回路）=="
printf '#!/usr/bin/env bash\necho ok\n' > clean.sh
printf 'if true\n' > broken.sh
echo x > f.md
rc=0; out=$(bash scripts/diag.sh clean.sh 2>&1) || rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] || { echo "  ❌ FAIL 干净 .sh 应 rc0 零输出，实际 rc=$rc out=$out"; exit 1; }
rc=0; out=$(bash scripts/diag.sh broken.sh 2>&1) || rc=$?
[ "$rc" = 1 ] && [ -n "$out" ] || { echo "  ❌ FAIL 坏 .sh 应 rc1 带报错，实际 rc=$rc"; exit 1; }
rc=0; out=$(bash scripts/diag.sh f.md 2>&1) || rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] || { echo "  ❌ FAIL 不受检扩展名应零开销 rc0 静默"; exit 1; }
mkdir -p fakebin && ln -sf "$(command -v bash)" fakebin/bash
printf 'const q: number = 7\nbad(((\n' > broken.ts
rc=0; out=$(PATH="$T/fakebin" bash scripts/diag.sh broken.ts 2>&1) || rc=$?
[ "$rc" = 2 ] && printf '%s' "$out" | grep -q '诊断未完成' || { echo "  ❌ FAIL 无 node 检 .ts 应 rc2 fail-visible（诊断未完成≠通过），实际 rc=$rc out=$out"; exit 1; }
if command -v node >/dev/null 2>&1; then
  printf 'const x: number = 1\n' > good_ts.ts
  rc=0; out=$(bash scripts/diag.sh good_ts.ts 2>&1) || rc=$?
  [ "$rc" = 0 ] && [ -z "$out" ] || { echo "  ❌ FAIL 干净 .ts 应 rc0 零输出，实际 rc=$rc out=$out"; exit 1; }
  rc=0; out=$(bash scripts/diag.sh broken.ts 2>&1) || rc=$?
  [ "$rc" = 1 ] && [ -n "$out" ] || { echo "  ❌ FAIL 坏 .ts 应 rc1 带报错，实际 rc=$rc"; exit 1; }
  printf '%s' "$out" | grep -q 'broken.ts' || { echo "  ❌ FAIL 报错应含文件名（syntax-ts 全量路径可诊断性）"; exit 1; }
  printf 'enum E { A, B }\nconst v: E = E.A\n' > enum_ts.ts
  rc=0; out=$(bash scripts/diag.sh enum_ts.ts 2>&1) || rc=$?
  [ "$rc" = 0 ] && [ -z "$out" ] || { echo "  ❌ FAIL 合法 enum（strip-only 不支持）应 transform 回退后通过，实际 rc=$rc out=$out"; exit 1; }
  rm -f enum_ts.ts
  # 功能断言：加载真扩展，模拟 tool_result 事件（非仅 grep 存在性）
  cat > ext_probe.mjs <<EOF
const m = await import("file://$ROOT/.pi/extensions/harness-diag.ts")
let h
m.default({ on: (ev, fn) => { if (ev === "tool_result") h = fn } })
const ev = (o) => ({ type: "tool_result", toolCallId: "t1", isError: false, content: [{ type: "text", text: "ok" }], ...o })
const bad = await h(ev({ toolName: "edit", input: { path: "broken.sh" } }), {})
if (!(Array.isArray(bad?.content) && bad.content.length === 2 && String(bad.content[1].text).includes("harness-diag"))) { console.error("FAIL 坏文件编辑应注入诊断"); process.exit(1) }
if (String(bad.content[1].text).includes("broken.sh") === false) { console.error("FAIL 注入应含文件名"); process.exit(1) }
const good = await h(ev({ toolName: "write", input: { path: "clean.sh" } }), {})
if (good !== undefined) { console.error("FAIL 检查通过应零注入"); process.exit(1) }
const md = await h(ev({ toolName: "edit", input: { path: "f.md" } }), {})
if (md !== undefined) { console.error("FAIL 不受检扩展名应零开销返回"); process.exit(1) }
const errc = await h({ ...ev({ toolName: "edit", input: { path: "broken.sh" } }), isError: true }, {})
if (errc !== undefined) { console.error("FAIL isError 应跳过诊断"); process.exit(1) }
const nofile = await h(ev({ toolName: "edit", input: { path: "gone.ts" } }), {})
if (nofile === undefined) { console.error("FAIL 不存在文件应注入未完成而非假绿"); process.exit(1) }
console.log("ext-ok")
EOF
  node --experimental-strip-types --no-warnings ext_probe.mjs >/dev/null 2>&1 || { echo "  ❌ FAIL 扩展功能断言未通过（可先手跑 node ext_probe.mjs 看详情）"; exit 1; }
  # 超时半支回归钉（验收阻塞项）：临时慢 diag 载体（仅 $T 副本）→ 5s 预算内应 SIGTERM → 注入未完成
  cat > ext_probe2.mjs <<EOF
const m = await import("file://$ROOT/.pi/extensions/harness-diag.ts")
let h
m.default({ on: (ev, fn) => { if (ev === "tool_result") h = fn } })
const r = await h({ type: "tool_result", toolCallId: "t2", toolName: "edit", isError: false, input: { path: "clean.sh" }, content: [{ type: "text", text: "ok" }] }, {})
const t = String(r?.content?.[1]?.text ?? "")
if (!(t.includes("诊断未完成") && t.includes("超时"))) { console.error("FAIL 超时分支应注入诊断未完成+超时标注，实际: " + t); process.exit(1) }
console.log("timeout-ok")
EOF
  DIAG_KEEP=$(mktemp)   # 不用固定 /tmp 路径：并发会话互踩 + 残留文件让首行 cp 语义不可靠
  cp "$ROOT/scripts/diag.sh" "$DIAG_KEEP" && printf '#!/usr/bin/env bash\nsleep 8\n' > scripts/diag.sh
  node --experimental-strip-types --no-warnings ext_probe2.mjs >/dev/null 2>&1 || { echo "  ❌ FAIL 超时回归断言未通过"; cp "$DIAG_KEEP" scripts/diag.sh; exit 1; }
  cp "$DIAG_KEEP" scripts/diag.sh && rm -f "$DIAG_KEEP" ext_probe2.mjs
else
  echo "  （无 node 环境：跳过 .ts 正向与扩展功能断言，rc2 契约已验）"
fi
[ -s "$ROOT/.pi/extensions/harness-diag.ts" ] || { echo "  ❌ FAIL 缺 harness-diag.ts"; exit 1; }
grep -q 'tool_result' "$ROOT/.pi/extensions/harness-diag.ts" || { echo "  ❌ FAIL 未接 tool_result 事件"; exit 1; }
grep -q 'diag.sh' "$ROOT/.pi/extensions/harness-diag.ts" || { echo "  ❌ FAIL 扩展未引用 diag.sh（命令双实现=漂移源）"; exit 1; }
grep -q 'diag.sh' "$ROOT/.harness/checks.tsv" || { echo "  ❌ FAIL checks.tsv 未追加复用 diag.sh 的闸门行"; exit 1; }
rm -f ext_probe.mjs broken.ts good_ts.ts broken.sh clean.sh f.md
echo "  ✅ PASS diag-edit-feedback-loop"

echo "== T20: diag.tsv 多语言映射表（项目侧声明式接入）=="
mkdir -p .harness
# 无表 = 内置零回归（T19 同断言再钉一次关键路径）
rm -f .harness/diag.tsv
printf '#!/usr/bin/env bash\necho ok\n' > g2_clean.sh
rc=0; out=$(bash scripts/diag.sh g2_clean.sh 2>&1) || rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] || { echo "  ❌ FAIL 无表时内置路径应同 9b8905c（rc0 零输出）"; exit 1; }
# 表行命令被执行；检查器缺失 rc2 fail-visible
printf '*.okx\ttrue\n*.missx\tnosuch-checker-xyz\n' > .harness/diag.tsv
touch q.okx q.missx
rc=0; out=$(bash scripts/diag.sh q.okx 2>&1) || rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] || { echo "  ❌ FAIL 表行通过应 rc0，实际 rc=$rc out=$out"; exit 1; }
rc=0; out=$(bash scripts/diag.sh q.missx 2>&1) || rc=$?
[ "$rc" = 2 ] && printf '%s' "$out" | grep -q '诊断未完成' || { echo "  ❌ FAIL 检查器缺失应 rc2 诊断未完成，实际 rc=$rc out=$out"; exit 1; }
# 表命令 rc0 但输出非空 → FAIL（gofmt -l 类假绿防线)
printf '*.noisy\tprintf oops\n' > .harness/diag.tsv
touch q.noisy
rc=0; out=$(bash scripts/diag.sh q.noisy 2>&1) || rc=$?
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'oops' || { echo "  ❌ FAIL 输出即失败语义应 rc1 带输出，实际 rc=$rc out=$out"; exit 1; }
# 表覆盖内置（坏 .sh 被表 true 放行 = 内置 bash -n 未执行）
printf '*.sh\ttrue\n' > .harness/diag.tsv
printf 'if true\n' > g2_broken.sh
rc=0; out=$(bash scripts/diag.sh g2_broken.sh 2>&1) || rc=$?
[ "$rc" = 0 ] || { echo "  ❌ FAIL 表同 glob 应优先覆盖内置，实际 rc=$rc out=$out"; exit 1; }
# 多 glob 命中取表序首行（次行不执行）
printf '*.dupx\ttrue\n*.dupx\tprintf second-wins\n' > .harness/diag.tsv
touch q.dupx
rc=0; out=$(bash scripts/diag.sh q.dupx 2>&1) || rc=$?
[ "$rc" = 0 ] && ! printf '%s' "$out" | grep -q second-wins || { echo "  ❌ FAIL 应首行生效次行不执行，实际 rc=$rc out=$out"; exit 1; }
# 坏行 = 本轮 rc2 带行号；底层失败时 rc1 与行号提示并存；内置不被击穿
printf '*.bad \nbroken-no-tab\n*.goodx\ttrue\n' > .harness/diag.tsv
touch q.goodx
rc=0; out=$(bash scripts/diag.sh q.goodx 2>&1) || rc=$?
[ "$rc" = 2 ] && printf '%s' "$out" | grep -q 'diag.tsv' || { echo "  ❌ FAIL 坏行应降 rc2 并提示表文件，实际 rc=$rc out=$out"; exit 1; }
printf '%s' "$out" | grep -qE '第[ 0-9,]+行|line' || { echo "  ❌ FAIL 坏行提示应含行号，实际: $out"; exit 1; }
# 后半支：底层失败 rc1 与坏行提示并存；内置规则不被坏行击穿
printf '*.sh\tfalse\nbroken-no-tab\n' > .harness/diag.tsv
rc=0; out=$(bash scripts/diag.sh g2_clean.sh 2>&1) || rc=$?
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q '坏行' || { echo "  ❌ FAIL rc1 应与坏行提示并存（表覆盖内置+坏行共存），实际 rc=$rc out=$out"; exit 1; }
printf 'broken-no-tab\n' > .harness/diag.tsv
rc=0; out=$(bash scripts/diag.sh g2_broken.sh 2>&1) || rc=$?
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q '坏行' || { echo "  ❌ FAIL 坏行表下内置仍照常 FAIL（rc1+提示），实际 rc=$rc out=$out"; exit 1; }
printf '# comment only\n' > .harness/diag.tsv
rc=0; out=$(bash scripts/diag.sh g2_clean.sh 2>&1) || rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] || { echo "  ❌ FAIL 全注释表应等同无表（内置路径）"; exit 1; }
# 文件名带空格：经 $FILE 尾参传递不破（test -f 伪命令验证引用完整性）
printf '*.spacex\ttest -f\n' > .harness/diag.tsv
touch "a b.spacex"
rc=0; out=$(bash scripts/diag.sh "a b.spacex" 2>&1) || rc=$?
[ "$rc" = 0 ] || { echo "  ❌ FAIL 空格文件名尾参传递应 rc0，实际 rc=$rc out=$out"; exit 1; }
rm -f "a b.spacex"
# 功能级：真扩展——无表匹配且非内置→零注入零执行；表命中→执行
echo ok > plain.md
printf '*.probex\ttouch .probe-ran\n' > .harness/diag.tsv
touch v.probex
rm -f .probe-ran
if command -v node >/dev/null 2>&1; then
cat > ext_probe4.mjs <<EOF
const fs = await import("node:fs")
const m = await import("file://$ROOT/.pi/extensions/harness-diag.ts")
let h
m.default({ on: (ev, fn) => { if (ev === "tool_result") h = fn } })
const ev = (p) => ({ type: "tool_result", toolCallId: "t4", toolName: "edit", isError: false, input: { path: p }, content: [{ type: "text", text: "ok" }] })
const md = await h(ev("plain.md"), {})
if (md !== undefined) { console.error("FAIL 不受检文件应零注入"); process.exit(1) }
if (fs.existsSync(".probe-ran")) { console.error("FAIL 不受检文件不得执行表命令（marker 缺席断言）"); process.exit(1) }
const px = await h(ev("v.probex"), {})
if (px !== undefined) { console.error("FAIL 表行通过应零注入，实际: " + JSON.stringify(px)); process.exit(1) }
if (!fs.existsSync(".probe-ran")) { console.error("FAIL 表命中应执行声明命令（marker 未生成）"); process.exit(1) }
console.log("table-ok")
EOF
node --experimental-strip-types --no-warnings ext_probe4.mjs >/dev/null 2>&1 || { echo "  ❌ FAIL 表功能断言未通过（可手跑 node ext_probe4.mjs）"; exit 1; }
else
  echo "  （无 node 环境：跳过表功能探针，sh 层断言已覆盖表语义）"
fi
# 防线：受检判定单源——扩展内禁止再现扩展名清单
[ -s "$ROOT/scripts/diag.sh" ]
grep -q 'diag.tsv' "$ROOT/scripts/diag.sh" || { echo "  ❌ FAIL diag.sh 未读 diag.tsv（表入口缺失）"; exit 1; }
grep -q 'diag.sh' "$ROOT/.pi/extensions/harness-diag.ts" || { echo "  ❌ FAIL 扩展未接 diag.sh"; exit 1; }
grep -qE '\(sh\|bash\|ts\)' "$ROOT/.pi/extensions/harness-diag.ts" && { echo "  ❌ FAIL 扩展残留扩展名清单（受检判定应单源在 diag.sh）"; exit 1; } || true
grep -q 'diag.tsv' "$ROOT/USAGE.md" || { echo "  ❌ FAIL USAGE.md 缺表用法节"; exit 1; }
rm -f .harness/diag.tsv ext_probe4.mjs g2_clean.sh g2_broken.sh plain.md v.probex q.okx q.missx q.noisy q.dupx q.goodx .probe-ran
echo "  ✅ PASS diag-tsv-multilang-table"

echo "== T21: checkpoint 回合快照/恢复（大重构保险丝）=="
mkdir -p .harness/checkpoints
grep -qx '.harness/checkpoints/' .gitignore 2>/dev/null || echo '.harness/checkpoints/' >> .gitignore   # 快照产物自身不得入树（否则每次 snap 都改树→增量永假；且 tracked 后触发 restore P0 链）
[ -e .git ] || { echo "  ❌ FAIL T21 依赖测试仓 git（T5 已建）"; exit 1; }
echo v1 > rfile.txt && echo gone > gone.txt && git add rfile.txt gone.txt && git commit -qm ck-base
# snap 首次：产生 revs 行 + ref
out=$(bash scripts/checkpoint.sh snap tA) || { echo "  ❌ FAIL 首 snap 应成功: $out"; exit 1; }
T1N=$(printf '%s' "$out" | sed -n 's/.*turn=\([0-9]*\).*/\1/p')
[ -s .harness/checkpoints/revs.tsv ] || { echo "  ❌ FAIL snap 应写 revs.tsv"; exit 1; }
git for-each-ref refs/harness-checkpoint | grep -q "checkpoint/$T1N$" || { echo "  ❌ FAIL snap 应建 refs/harness-checkpoint/${T1N}（GC 安全）"; exit 1; }
# 增量：无变化再 snap → 零新行零新 ref
n0=$(wc -l < .harness/checkpoints/revs.tsv | tr -d ' ')
bash scripts/checkpoint.sh snap tA2 >/dev/null || { echo "  ❌ FAIL 无变化 snap 应 rc0(skip)"; exit 1; }
[ "$(wc -l < .harness/checkpoints/revs.tsv | tr -d ' ')" = "$n0" ] || { echo "  ❌ FAIL 无变化不得产生新快照（增量）"; exit 1; }
# 变化后 snap tB：含新建未跟踪文件
printf 'v2\n' > rfile.txt && rm gone.txt && echo brand > created_after.txt
out=$(bash scripts/checkpoint.sh snap tB) || { echo "  ❌ FAIL 第二 snap 应成功"; exit 1; }
T2N=$(printf '%s' "$out" | sed -n 's/.*turn=\([0-9]*\).*/\1/p')
[ "$T2N" != "$T1N" ] || { echo "  ❌ FAIL 变化后应新回合号"; exit 1; }
SNAP2_TREE=$(git rev-parse "refs/harness-checkpoint/$T2N^{tree}")
git ls-tree -r --name-only "$SNAP2_TREE" | grep -qx created_after.txt || { echo "  ❌ FAIL 快照必须含未跟踪新建文件（stash create 盲区——机制关键点）"; exit 1; }
# 预览：无 --yes 零落改动 + 报影响面（含快照外文件清单）
printf 'v3\n' > rfile.txt
out=$(bash scripts/checkpoint.sh restore "$T1N") || { echo "  ❌ FAIL 预览应 rc0: $out"; exit 1; }
grep -q v3 rfile.txt || { echo "  ❌ FAIL 无 --yes 不得改动工作区"; exit 1; }
printf '%s' "$out" | grep -q 'created_after.txt' || { echo "  ❌ FAIL 预览应列快照外新建文件（保守语义）: $out"; exit 1; }
# 真恢复：tA 内容还原+删失文件找回；快照后新建不删；历史/refs 零变化
ncommit=$(git rev-list --count HEAD)
bash scripts/checkpoint.sh restore "$T1N" --yes >/dev/null 2>&1 || { echo "  ❌ FAIL 恢复应成功"; exit 1; }
grep -qx v1 rfile.txt || { echo "  ❌ FAIL 恢复后 rfile 应为 tA 内容 v1"; exit 1; }
[ -f gone.txt ] || { echo "  ❌ FAIL 删失文件 gone.txt 应被找回"; exit 1; }
[ -f created_after.txt ] || { echo "  ❌ FAIL 快照后新建文件应保留（只列不删）"; exit 1; }
[ "$(git rev-list --count HEAD)" = "$ncommit" ] || { echo "  ❌ FAIL 恢复不得改写 commit 历史"; exit 1; }
# 错回合：明确报错+列可用回合，零部分恢复
if out=$(bash scripts/checkpoint.sh restore 999 2>&1); then echo "  ❌ FAIL 不存在回合应 rc1"; exit 1; fi
printf '%s' "$out" | grep -qE "$T1N|$T2N" || { echo "  ❌ FAIL 报错应列可用回合: $out"; exit 1; }
# 保留上限：KEEP=3 连造 5 快照→ ref≤3 行≤3（内联 env，不污染后续用例）
for i in 1 2 3 4 5; do echo "k$i" > keepfile.txt; CHECKPOINT_KEEP=3 bash scripts/checkpoint.sh snap "keep$i" >/dev/null || { echo "  ❌ FAIL keep snap 应成功"; exit 1; }; done
refc=$(git for-each-ref refs/harness-checkpoint | wc -l | tr -d ' ')
revc=$(wc -l < .harness/checkpoints/revs.tsv | tr -d ' ')
[ "$refc" -le 3 ] && [ "$revc" -le 3 ] || { echo "  ❌ FAIL 保留上限应裁 refs+索引至≤3，实际 ref=$refc rev=$revc"; exit 1; }
rm -f .harness/checkpoints/revs.tsv
# mark-fail → status fail-visible
bash scripts/checkpoint.sh mark-fail "boom-probe" >/dev/null
bash scripts/checkpoint.sh status 2>&1 | grep -q 'boom-probe' || { echo "  ❌ FAIL status 应暴露上次失败（不冒充正常）"; exit 1; }
bash scripts/checkpoint.sh snap tC >/dev/null && bash scripts/checkpoint.sh status 2>&1 | grep -q '无失败' || { echo "  ❌ FAIL 成功 snap 后应清失败态"; exit 1; }
rm -f .harness/checkpoints/revs.tsv
# 非 git 目录明确报错（须仓库外独立目录：$T 内子目录仍属 $T worktree，rev-parse 会命中父仓）
NG=$(mktemp -d)
rc=0; (cd "$NG" && bash "$T/scripts/checkpoint.sh" snap >/dev/null 2>&1) || rc=$?
rmdir "$NG"
[ "$rc" = 1 ] || { echo "  ❌ FAIL 非 git 仓库 snap 应 rc1 报错，实际 rc=$rc"; exit 1; }
# QA P2-N1 钉：临时去掉 .gitignore 的 checkpoints 行后 snap，快照树仍不得含 .harness/checkpoints（exclude pathspec 双保险）
sed -i.bak '\|.harness/checkpoints/|d' .gitignore && printf 'x\n' > selfpollute.txt
bash scripts/checkpoint.sh snap n1-guard >/dev/null
git ls-tree -r --name-only "$(git for-each-ref --count=1 --sort=-creatordate --format='%(refname)' refs/harness-checkpoint)" | grep -q '.harness/checkpoints' && { echo "  ❌ FAIL 快照树含自身产物（无 ignore 时自污染→增量永假）"; exit 1; }
mv .gitignore.bak .gitignore
rm -f selfpollute.txt
# QA P0/P2 回归钉：①快照后新建且已 git add 的文件 restore 不得删（含索引保留）；②git rm 双删的文件须连索引找回
printf 's1\n' > p0.txt && git add p0.txt && git commit -qm p0-base
out=$(bash scripts/checkpoint.sh snap p0A); P0T=$(printf '%s' "$out" | sed -n 's/.*turn=\([0-9]*\).*/\1/p')
printf 'precious\n' > added_after.txt && git add added_after.txt
printf 'changed\n' > p0.txt
prev=$(bash scripts/checkpoint.sh restore "$P0T")
printf '%s' "$prev" | grep -q 'added_after.txt' || { echo "  ❌ FAIL 预览应列已跟踪的快照后新建文件"; exit 1; }
bash scripts/checkpoint.sh restore "$P0T" --yes >/dev/null 2>&1 || { echo "  ❌ FAIL P0 场景 restore 应成功"; exit 1; }
grep -qx precious added_after.txt || { echo "  ❌ FAIL P0：快照后新建且已 staged 的文件被 restore 删除（树驱动机制必须杜绝）"; exit 1; }
git ls-files | grep -qx added_after.txt || { echo "  ❌ FAIL 已 staged 新文件的索引态应保持"; exit 1; }
grep -qx s1 p0.txt || { echo "  ❌ FAIL P0 场景 p0.txt 应还原 s1"; exit 1; }
printf 'gem\n' > grrm.txt && git add grrm.txt && git commit -qm grrm-base
out=$(bash scripts/checkpoint.sh snap gA); GT=$(printf '%s' "$out" | sed -n 's/.*turn=\([0-9]*\).*/\1/p')
git rm -q grrm.txt
bash scripts/checkpoint.sh restore "$GT" --yes >/dev/null 2>&1 || { echo "  ❌ FAIL git rm 场景 restore 应成功"; exit 1; }
[ -f grrm.txt ] || { echo "  ❌ FAIL P2：git rm 双删的文件未被找回"; exit 1; }
git ls-files | grep -qx grrm.txt || { echo "  ❌ FAIL P2：找回的文件应重新登记索引（恢复到删除前态）"; exit 1; }
rm -f .harness/checkpoints/revs.tsv
# 功能级：真扩展 turn_end → 自动 snap（单源验证，无内联）
if command -v node >/dev/null 2>&1 && node --experimental-strip-types -e "" >/dev/null 2>&1; then
  rm -f .harness/checkpoints/revs.tsv
  git rm -q -r --cached .harness/checkpoints >/dev/null 2>&1 || true
  cat > ck_probe.mjs <<EOF
const fs = await import("node:fs")
const m = await import("file://$ROOT/.pi/extensions/harness-checkpoint.ts")
let cmd, te
m.default({
  on: (ev, fn) => { if (ev === "turn_end") te = fn },
  registerCommand: (name, def) => { if (name === "restore") cmd = def },
  exec: async () => ({ stdout: "", code: 0 }),
})
if (!te || !cmd) { console.error("FAIL 未接 turn_end/未注册 /restore（双入口）"); process.exit(1) }
await te({ type: "turn_end", turnIndex: 41, message: {}, toolResults: [], messageEntryId: "e", toolResultEntryIds: [] }, { cwd: "$(pwd)" })
if (!fs.existsSync(".harness/checkpoints/revs.tsv")) { console.error("FAIL turn_end 应自动 snap"); process.exit(1) }
const revs1 = fs.readFileSync(".harness/checkpoints/revs.tsv", "utf8")
revs1.includes("prompt turn 41") || (console.error("FAIL turnIndex 应进 label"), process.exit(1))
// 回归钉：下一 prompt 的 turnIndex 归零/重复不得覆盖既有快照（键=脚本单调序）
fs.writeFileSync("p1_seed.txt", "next prompt\n")
await te({ type: "turn_end", turnIndex: 41, message: {}, toolResults: [], messageEntryId: "f", toolResultEntryIds: [] }, { cwd: "$(pwd)" })
const lines = fs.readFileSync(".harness/checkpoints/revs.tsv", "utf8").trim().split("\n")
if (lines.length !== 2) { console.error("FAIL 同 turnIndex 新改动应新增快照行而非覆盖，实际行数 " + lines.length); process.exit(1) }
const keys = lines.map((l) => l.split("\t")[0])
if (keys[0] === keys[1]) { console.error("FAIL 单调序号重复：" + keys); process.exit(1) }
fs.unlinkSync("p1_seed.txt")
console.log("ckpt-ok")
EOF
  node --experimental-strip-types --no-warnings ck_probe.mjs >/dev/null 2>&1 || { echo "  ❌ FAIL 扩展 turn_end/restore 功能断言未通过（可手跑 node ck_probe.mjs）"; exit 1; }
  rm -f ck_probe.mjs
else
  echo "  （无 node 环境：跳过扩展功能探针，脚本层断言已覆盖机制）"
fi
# 防线：单源+入口+文档+.gitignore
[ -s "$ROOT/.pi/extensions/harness-checkpoint.ts" ] || { echo "  ❌ FAIL 缺 harness-checkpoint.ts"; exit 1; }
grep -q 'checkpoint.sh' "$ROOT/.pi/extensions/harness-checkpoint.ts" || { echo "  ❌ FAIL 扩展未引用 checkpoint.sh（命令双实现=漂移源）"; exit 1; }
grep -qE 'commit-tree|update-ref' "$ROOT/.pi/extensions/harness-checkpoint.ts" && { echo "  ❌ FAIL 扩展内联快照命令（应单源脚本）"; exit 1; } || true
grep -q '.harness/checkpoints' "$ROOT/.gitignore" || { echo "  ❌ FAIL .gitignore 未追加快照目录"; exit 1; }
git -C "$ROOT" check-ignore -q .harness/checkpoints/revs.tsv || { echo "  ❌ FAIL 真实仓 check-ignore 未生效"; exit 1; }
grep -q 'restore' "$ROOT/USAGE.md" || { echo "  ❌ FAIL USAGE 缺 /restore 用法"; exit 1; }
rm -f rfile.txt gone.txt created_after.txt keepfile.txt
echo "  ✅ PASS checkpoint-turn-rollback"

echo
echo "== T22: checkpoint 边角修复——tracked sidecar/撞号避让/报数对账/子目录锚定=="
mkdir -p .harness/checkpoints
grep -qx '.harness/checkpoints/' .gitignore 2>/dev/null || echo '.harness/checkpoints/' >> .gitignore
# T21 探针遗留的 refs 故意不清——撞号探针需要存活旧 ref（revs 已被 T21 末尾删除，从空索引重建正是撞号现场）

# sidecar 钉：快照时未跟踪文件被删→找回后仍不得入索引（未跟踪收窄语义；已跟踪 git rm 连索引找回由 T21 grrm 钉保持）
printf 't22\n' > nrm.txt && git add nrm.txt && git commit -qm t22-base
printf 'wild\n' > wildfile.txt            # 故意留白的工作垃圾（未跟踪）
printf 'keepme\n' > link_target.txt && ln -s link_target.txt linkfile.txt   # 未跟踪符号链接：找回禁穿写（重定向跟链接会改到目标，T21 暴露的真实危害）
out=$(bash scripts/checkpoint.sh snap s-untr); SU=$(printf '%s' "$out" | sed -n 's/.*turn=\([0-9]*\).*/\1/p')
SU_TREE=$(git rev-parse "refs/harness-checkpoint/$SU^{tree}")   # 撞号块用：最早 ref 的树指纹（覆盖事故直接露馅）
rm -f wildfile.txt linkfile.txt && printf 'dirty\n' >> nrm.txt
prev=$(bash scripts/checkpoint.sh restore "$SU")
printf '%s' "$prev" | grep -q '未跟踪' || { echo "  ❌ FAIL 预览应披露按未跟踪找回语义: $prev"; exit 1; }
bash scripts/checkpoint.sh restore "$SU" --yes >/dev/null 2>&1 || { echo "  ❌ FAIL sidecar 场景 restore 应成功"; exit 1; }
grep -qx wild wildfile.txt || { echo "  ❌ FAIL 快照时未跟踪文件应找回内容"; exit 1; }
if git ls-files | grep -qx wildfile.txt; then echo "  ❌ FAIL P2-N2：快照时未跟踪文件被找回后进索引（sidecar 收窄失效，git commit -a 会被带垃圾）"; exit 1; fi
git status --porcelain | grep -q '^?? wildfile.txt' || { echo "  ❌ FAIL 找回文件应保持未跟踪态"; exit 1; }
grep -qx t22 nrm.txt || { echo "  ❌ FAIL 已跟踪文件应照常还原"; exit 1; }
[ -L linkfile.txt ] || { echo "  ❌ FAIL 未跟踪符号链接应找回为链接（非普通文件）"; exit 1; }
grep -qx keepme link_target.txt || { echo "  ❌ FAIL 穿写事故钉：链接目标内容不得被找回过程篡改"; exit 1; }

# 降级：跟踪清单缺失（老快照）restore 不得报错，且须声明降级（旧行为=全连索引）
rm -f .harness/checkpoints/tracked.*.lst
printf 'gem2\n' > wildfile.txt
out=$(bash scripts/checkpoint.sh snap s-old); SO=$(printf '%s' "$out" | sed -n 's/.*turn=\([0-9]*\).*/\1/p')
rm -f .harness/checkpoints/tracked.*.lst
printf 'gone2\n' > needback.txt && bash scripts/checkpoint.sh snap s-old2 >/dev/null
rm -f needback.txt
out=$(bash scripts/checkpoint.sh restore "$SO" --yes 2>/dev/null) || { echo "  ❌ FAIL 清单缺失时应降级成功而非报错"; exit 1; }
printf '%s' "$out" | grep -q '降级' || { echo "  ❌ FAIL 降级路径必须声明（不静默沿用旧行为）: $out"; exit 1; }

# AC② 撞号自增避让：revs 手删后重 snap 不得覆盖旧 ref（合法恢复动作→保旧让新）
printf 'x1\n' > col.txt
out=$(bash scripts/checkpoint.sh snap c1); C1T=$(printf '%s' "$out" | sed -n 's/.*turn=\([0-9]*\).*/\1/p')
C1TREE=$(git rev-parse "refs/harness-checkpoint/$C1T^{tree}")
printf 'x2\n' > col.txt
out=$(bash scripts/checkpoint.sh snap c2); C2T=$(printf '%s' "$out" | sed -n 's/.*turn=\([0-9]*\).*/\1/p')
rm -f .harness/checkpoints/revs.tsv
printf 'x3\n' > col.txt
out=$(bash scripts/checkpoint.sh snap c3); C3T=$(printf '%s' "$out" | sed -n 's/.*turn=\([0-9]*\).*/\1/p')
if [ "$C3T" = "$C1T" ] || [ "$C3T" = "$C2T" ] || [ "$C3T" = "$SU" ]; then echo "  ❌ FAIL 撞号应自增避让，实际重复编号 $C3T"; exit 1; fi
[ "$(git rev-parse "refs/harness-checkpoint/$SU^{tree}")" = "$SU_TREE" ] || { echo "  ❌ FAIL 撞号不得覆盖旧快照（revs 手删后首号 ref 被静默改写，历史丢失）"; exit 1; }
bash scripts/checkpoint.sh restore "$C1T" >/dev/null || { echo "  ❌ FAIL 被撞旧快照应仍可预览"; exit 1; }
# 钉：撞号同树=复用分支（确定性构造：revs 末行+1 的位置埋一个与 C1 同 commit 的 ref）→ 走统一尾部（revs append + ref 零新增）
LAST=$(awk -F'\t' 'END{print $1}' .harness/checkpoints/revs.tsv)
TARGET=$((LAST + 1))
bash scripts/checkpoint.sh restore "$C1T" --yes >/dev/null 2>&1
git update-ref "refs/harness-checkpoint/$TARGET" "$(git rev-parse "refs/harness-checkpoint/$C1T")"
refs_before=$(git for-each-ref refs/harness-checkpoint | wc -l | tr -d ' ')
out=$(bash scripts/checkpoint.sh snap c-reuse) || { echo "  ❌ FAIL 同树复用 snap 应成功: $out"; exit 1; }
printf '%s' "$out" | grep -q '撞号同树' || { echo "  ❌ FAIL 同树撞号应命中复用分支: $out"; exit 1; }
[ "$(git for-each-ref refs/harness-checkpoint | wc -l | tr -d ' ')" = "$refs_before" ] || { echo "  ❌ FAIL 复用路径零新 ref"; exit 1; }
grep -q 'c-reuse' .harness/checkpoints/revs.tsv || { echo "  ❌ FAIL 复用应 append revs 行（索引自愈非静默）"; exit 1; }
git update-ref -d "refs/harness-checkpoint/$TARGET"

# AC③ 报数对账：git mv 的 R 行计入还原数、新路径进保留清单（固定场景探钉精确值）
printf 'm1\n' > mvA.txt && git add mvA.txt && git commit -qm mv-base
out=$(bash scripts/checkpoint.sh snap mv0); MV0=$(printf '%s' "$out" | sed -n 's/.*turn=\([0-9]*\).*/\1/p')
git mv mvA.txt mvB.txt
prev=$(bash scripts/checkpoint.sh restore "$MV0")
printf '%s' "$prev" | grep -q 'mvB.txt' || { echo "  ❌ FAIL R 行新路径应进保留清单（改名产物不得消失）"; exit 1; }
NREAL=$(git diff --name-status "refs/harness-checkpoint/$MV0" | grep -cE '^(M|D|T|R|C)' || true)
printf '%s' "$prev" | grep -qE "(^|[^0-9])${NREAL} 处改动/删失" || { echo "  ❌ FAIL 报数与清单不对账（实测 ${NREAL}，R 行漏计？）: $prev"; exit 1; }
git diff --name-status "refs/harness-checkpoint/$MV0" | grep -q '^R' || { echo "  ❌ FAIL git mv 未产生 R 行（场景前提失效）"; exit 1; }
bash scripts/checkpoint.sh restore "$MV0" --yes >/dev/null 2>&1 || { echo "  ❌ FAIL mv 场景 restore 应成功"; exit 1; }
[ -f mvA.txt ] || { echo "  ❌ FAIL 改名前的快照路径应被找回"; exit 1; }
[ -f mvB.txt ] || { echo "  ❌ FAIL 改名产物应保留（只列不删红线）"; exit 1; }

# 钉：非 ASCII 路径在默认 git 配置下的找回链（本机 quotePath=false 会掩盖失配，故另加脚本层 quotePath 防线 grep）
printf '汉\n' > 中文文件.txt && git add 中文文件.txt && git commit -qm cjk
out=$(bash scripts/checkpoint.sh snap cjk); CJKT=$(printf '%s' "$out" | sed -n 's/.*turn=\([0-9]*\).*/\1/p')
git rm -q 中文文件.txt
bash scripts/checkpoint.sh restore "$CJKT" --yes >/dev/null 2>&1 || { echo "  ❌ FAIL CJK 路径 restore 应成功"; exit 1; }
grep -qx 汉 中文文件.txt || { echo "  ❌ FAIL CJK 文件内容应找回"; exit 1; }
git -c core.quotePath=false ls-files | grep -qx 中文文件.txt || { echo "  ❌ FAIL CJK 已跟踪文件应连索引找回"; exit 1; }
grep -q 'core.quotePath=false' scripts/checkpoint.sh || { echo "  ❌ FAIL quotePath 防线缺失（默认配置机器上非 ASCII 分类/找回全失配）"; exit 1; }
rm -f 中文文件.txt

# 复检 P0 钉：快照内文件路径、工作区变为非空目录（未跟踪内容在内）→ restore 必须预扫中止零改动，目录内容不得被删换
printf 'doc\n' > clash && out=$(bash scripts/checkpoint.sh snap clash)
CLT=$(printf '%s' "$out" | sed -n 's/.*turn=\([0-9]*\).*/\1/p')
rm -f clash && mkdir clash && printf 'precious\n' > clash/inner.txt
prev=$(bash scripts/checkpoint.sh restore "$CLT")
printf '%s' "$prev" | grep -q '类型冲突' || { echo "  ❌ FAIL 预览应披露文件↔目录类型冲突: $prev"; exit 1; }
rc=0; bash scripts/checkpoint.sh restore "$CLT" --yes >/dev/null 2>&1 || rc=$?
[ "$rc" != 0 ] || { echo "  ❌ FAIL P0：文件-目录冲突未中止（git restore 会静默删目录换文件，销毁未跟踪内容）"; exit 1; }
grep -qx precious clash/inner.txt || { echo "  ❌ FAIL 中止必须零改动：目录内未跟踪内容不得丢失"; exit 1; }
rm -r clash
# 终检 P2 钉：含双引号的病态文件名——预扫必须与销毁侧同用 NUL 清单（行读会被 C-引号化名骗过→目录销毁 P0 复活）
printf 'x\n' > 'we"ird.txt' && git add 'we"ird.txt' && git commit -qm wt && out=$(bash scripts/checkpoint.sh snap wt)
WT=$(printf '%s' "$out" | sed -n 's/.*turn=\([0-9]*\).*/\1/p')
rm 'we"ird.txt' && mkdir 'we"ird.txt' && printf 'keep\n' > 'we"ird.txt/in'
rc=0; bash scripts/checkpoint.sh restore "$WT" --yes >/dev/null 2>&1 || rc=$?
[ "$rc" != 0 ] || { echo "  ❌ FAIL 引号文件名+同名目录未拦：预扫行读被 C-引号化名欺骗，销毁 P0 在此路径复活"; exit 1; }
grep -qx keep 'we"ird.txt/in' || { echo "  ❌ FAIL 病态名场景目录内容必须幸存"; exit 1; }
rmdir 'we"ird.txt/in' && rmdir 'we"ird.txt'

# AC④ 子目录锚定：真扩展在仓库子目录触 turn_end → 快照必须落仓库根（禁静默建在子目录）
if command -v node >/dev/null 2>&1 && node --experimental-strip-types -e "" >/dev/null 2>&1; then
  rm -f .harness/checkpoints/revs.tsv
  mkdir -p sub22
  cat > ck22_probe.mjs <<EOF
const fs = await import("node:fs")
const m = await import("file://$ROOT/.pi/extensions/harness-checkpoint.ts")
let te
m.default({ on: (ev, fn) => { if (ev === "turn_end") te = fn }, registerCommand: () => {}, exec: async () => ({ stdout: "", code: 0 }) })
await te({ type: "turn_end", turnIndex: 3, message: {}, toolResults: [], messageEntryId: "a", toolResultEntryIds: [] }, { cwd: "$(pwd)/sub22" })
if (!fs.existsSync(".harness/checkpoints/revs.tsv")) { console.error("FAIL 子目录启动时快照未锚定仓库根（静默失效）"); process.exit(1) }
if (fs.existsSync("sub22/.harness")) { console.error("FAIL 快照产物错建到子目录"); process.exit(1) }
// 钉：工程目录≠git 根（git 根无脚本）→ 回退工作目录而非静默失效
const cp = await import("node:child_process")
fs.mkdirSync("outer/proj/scripts", { recursive: true })
cp.execSync("git init -q .", { cwd: "outer", stdio: "ignore" })
fs.copyFileSync("$(pwd)/scripts/checkpoint.sh", "outer/proj/scripts/checkpoint.sh")
await te({ type: "turn_end", turnIndex: 7, message: {}, toolResults: [], messageEntryId: "b", toolResultEntryIds: [] }, { cwd: "$(pwd)/outer/proj" })
if (!fs.existsSync("outer/proj/.harness/checkpoints/revs.tsv")) { console.error("FAIL git 根无脚本时应回退工作目录执行（嵌套布局回归性静默失效）"); process.exit(1) }
if (fs.existsSync("outer/.harness")) { console.error("FAIL 回退后仍错写 git 根"); process.exit(1) }
console.log("anchor-ok")
EOF
  node --experimental-strip-types --no-warnings ck22_probe.mjs >/dev/null 2>&1 || { echo "  ❌ FAIL 子目录锚定探针未通过（可手跑 node ck22_probe.mjs）"; exit 1; }
  rm -f ck22_probe.mjs
else
  echo "  （无 node 环境：跳过子目录锚定探针）"
fi
# 产物清理（沙箱内自洽，不碍真仓）
rm -f wildfile.txt nrm.txt col.txt mvB.txt needback.txt linkfile.txt link_target.txt
rm -f .harness/checkpoints/tracked.*.lst
echo "  ✅ PASS g3-followup-tickets"

echo "== T23: deliver Diagnostics 声明校验（诊断面闸门，节内口径）=="
release_gate_configs
printf 'smoke\ttrue\n' > .harness/checks.tsv
bash scripts/baseline.sh snap >/dev/null
mkdir -p .harness/tasks
cat > .harness/tasks/current.md <<'EOF'
# Task
demo 行为变更
# Scope
demo
# Acceptance Criteria
- AC1 demo
# Human Confirmation
- [x] 假设 1 | 用户回复：同意
EOF
rc=0; out=$(bash scripts/deliver.sh 2>&1) || rc=$?
[ "$rc" != 0 ] || { echo "  ❌ FAIL 缺 Diagnostics 节应阻塞"; exit 1; }
printf '%s' "$out" | grep -q 'Diagnostics' || { echo "  ❌ FAIL 阻塞提示应指明 Diagnostics 与修复指引: $out"; exit 1; }
cat > .harness/tasks/current.md <<'EOF'
# Task
demo 行为变更
# Diagnostics
# Human Confirmation
- [x] 假设 1 | 用户回复：同意
EOF
rc=0; out=$(bash scripts/deliver.sh 2>&1) || rc=$?
[ "$rc" != 0 ] || { echo "  ❌ FAIL Diagnostics 节空应阻塞"; exit 1; }
printf '%s' "$out" | grep -q 'Diagnostics 节为空' || { echo "  ❌ FAIL 空节阻塞提示应可辨识（消息断言加固）: $out"; exit 1; }
cat > .harness/tasks/current.md <<'EOF'
# Task
demo 行为变更
# Verification
- 豁免：无行为变更（节外字样，反例不得放行）
# Diagnostics
# Human Confirmation
- [x] 假设 1 | 用户回复：同意
EOF
rc=0; out=$(bash scripts/deliver.sh 2>&1) || rc=$?
[ "$rc" != 0 ] || { echo "  ❌ FAIL 节空+豁免字样在节外必须阻塞（限节内判定=防假绿）"; exit 1; }
printf '%s' "$out" | grep -q 'Diagnostics 节为空' || { echo "  ❌ FAIL 反例应走空节阻塞分支（归因可辨识）: $out"; exit 1; }
cat > .harness/tasks/current.md <<'EOF'
# Task
demo 行为变更
# Diagnostics
- 决策点：{输入,判定,依据,版本} demo
- 复现命令：bash tests/harness_test.sh
# Human Confirmation
- [x] 假设 1 | 用户回复：同意
EOF
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 节有内容应放行"; exit 1; }
cat > .harness/tasks/current.md <<'EOF'
# Task
demo 纯文档变更
# Diagnostics
- 豁免：无行为变更：纯文档
# Human Confirmation
- [x] 假设 1 | 用户回复：同意
EOF
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 节内合规豁免行应放行"; exit 1; }
rm -f .harness/tasks/current.md
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 无 current.md（Direct）路径行为不变应放行"; exit 1; }
# 防线存在性（仿 T14：防被静默移除 / 单源挂钩齐全）
grep -q 'DIAGNOSTICS-CHECK' scripts/deliver.sh || { echo "  ❌ FAIL deliver.sh 缺 DIAGNOSTICS-CHECK 防线标记"; exit 1; }
grep -q 'Diagnostics' .harness/tasks/task-template.md || { echo "  ❌ FAIL task-template 缺 Diagnostics 节（规范单源缺失）"; exit 1; }
grep -q '证据可定位性' "$ROOT/.pi/skills/code-review-expert/SKILL.md" || { echo "  ❌ FAIL code-review-expert 缺证据可定位性轴"; exit 1; }
grep -qE 'Diagnostics|证据可定位性' "$ROOT/.pi/agents/code-reviewer.md" || { echo "  ❌ FAIL code-reviewer agent 未挂钩新评审轴（运行时角色不自知）"; exit 1; }
[ "$(grep -c 'Diagnostics' "$ROOT/AGENTS.md")" -ge 2 ] || { echo "  ❌ FAIL AGENTS.md deliver 枚举两处（三段式 apply + 不变式 7）须同短语，遗漏=文档内漂移"; exit 1; }
echo "  ✅ PASS deliver-diagnostics-gate"

echo "== T24: 失败详情首轮捕获零重跑 + --quiet 全静默（引擎行为钉）=="
# 失败命令若为分钟级（如全量测试），旧引擎「判定丢弃输出 + 失败重跑取详情」= 双倍墙钟；
# 首轮捕获后详情零重跑。--quiet 承诺静默：汇总行/失败行/告警全抑制，只留退出码。
rm -f .runs2
printf 'boom\tprintf oops >&2; printf x >> .runs2; false\n' > .harness/checks.tsv
rc=0; out=$(bash scripts/verify.sh 2>&1) || rc=$?
[ "$rc" = 1 ] || { echo "  ❌ FAIL 失败项应 exit 1"; exit 1; }
echo "$out" | grep -q 'oops' || { echo "  ❌ FAIL 失败详情应来自首轮捕获（stderr 可见）"; exit 1; }
[ "$(wc -c < .runs2 | tr -d ' ')" = 1 ] || { echo "  ❌ FAIL 失败命令不得重跑取详情（应恰好执行 1 次）"; exit 1; }
outq=$(bash scripts/verify.sh --quiet 2>&1) || true
[ -z "$outq" ] || { echo "  ❌ FAIL --quiet 应全静默（含汇总/失败行）: $outq"; exit 1; }
rc=0; bash scripts/verify.sh --quiet >/dev/null 2>&1 || rc=$?
[ "$rc" = 1 ] || { echo "  ❌ FAIL --quiet 仅静默，不得绕退出码"; exit 1; }
# --quiet 全称承诺的反例（实证两处击穿）：空命令告警 / 空矩阵告警也必须静默，退出码不变
printf 'broken\n' > .harness/checks.tsv
rc=0; outg=$(bash scripts/verify.sh --quiet 2>&1) || rc=$?
[ "$rc" = 1 ] || { echo "  ❌ FAIL 空命令 --quiet 下仍应 exit 1"; exit 1; }
[ -z "$outg" ] || { echo "  ❌ FAIL --quiet 下空命令告警应静默: $outg"; exit 1; }
: > .harness/checks.tsv
rc=0; oute=$(bash scripts/verify.sh --quiet 2>&1) || rc=$?
[ "$rc" = 1 ] || { echo "  ❌ FAIL 空矩阵 --quiet 下仍应 exit 1"; exit 1; }
[ -z "$oute" ] || { echo "  ❌ FAIL --quiet 下空矩阵告警应静默: $oute"; exit 1; }
# 后台进程泄漏 stdout fd 不得挂死判定（命令替换管道要等所有写端关闭才返回）：
# 文件捕获路径 bash -c 一退即取 rc，泄漏的孤儿持有 fd 不影响返回，秒级收敛
printf 'leaky\t(sleep 30 & printf x); true\n' > .harness/checks.tsv
rc=0; t0=$SECONDS; outl=$(bash scripts/verify.sh 2>&1) || rc=$?
[ "$rc" = 0 ] && [ "$((SECONDS-t0))" -lt 5 ] || { echo "  ❌ FAIL 泄漏后台 fd 不应阻塞判定（rc=$rc 用时$((SECONDS-t0))s）: $outl"; exit 1; }
# 顺序纪律防线存在性（仿 T14：防被静默移除）——真仓 checks.tsv 须声明按失败暴露速度排序
grep -q '失败暴露速度' "$ROOT/.harness/checks.tsv" || { echo "  ❌ FAIL checks.tsv 缺顺序纪律声明（快检查在前、慢检查垫底）"; exit 1; }
echo "  ✅ PASS fail-detail-zero-rerun"

echo "== T25: deliver 顺序优化——合规/构建面 fail-fast 前置（消费侧实测钉）=="
release_gate_configs
# 探针检查记录 verify 是否被执行；旧版 verify 排 1/5——审批不全时先烧全量闸门才被阻塞。
# 新语义：HC 未齐 → 1/6 就阻塞，verify 探针不得落盘（纯文本判定零成本前置）。
printf 't25probe\ttouch .t25-ran\n' > .harness/checks.tsv
printf '# Task\ndemo\n# Human Confirmation\n- [ ] 待确认 | 用户回复：无\n' > .harness/tasks/current.md
rm -f .t25-ran
rc=0; bash scripts/deliver.sh >/dev/null 2>&1 || rc=$?
[ "$rc" = 1 ] || { echo "  ❌ FAIL 未勾选 HC 应阻塞 deliver"; exit 1; }
[ ! -e .t25-ran ] || { echo "  ❌ FAIL HC 预检应先于 verify 阻塞（fail-fast：探针不应被执行）"; exit 1; }
rm -f .harness/tasks/current.md
# 可选构建面 .harness/build-step.sh（语言中立钩子，消费者项目自填重构建命令）：失败=阻塞且不再跑 verify
printf 'exit 7\n' > .harness/build-step.sh
rc=0; out=$(bash scripts/deliver.sh 2>&1) || rc=$?
[ "$rc" = 1 ] || { echo "  ❌ FAIL 构建面失败应阻塞 deliver"; exit 1; }
echo "$out" | grep -q '构建面失败' || { echo "  ❌ FAIL 应打印构建面失败末尾详情: $out"; exit 1; }
[ ! -e .t25-ran ] || { echo "  ❌ FAIL 构建面失败时不得再跑 verify（重步骤前廉价失败）"; exit 1; }
printf 'touch .t25-built\n' > .harness/build-step.sh
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 构建面通过时 deliver 应放行"; exit 1; }
[ -e .t25-built ] || { echo "  ❌ FAIL 构建面钩子应被执行"; exit 1; }
[ -e .t25-ran ] || { echo "  ❌ FAIL 构建面过后应继续 verify 全量闸门"; exit 1; }
# 启用判定须容忍缩进（旧判定只认行首非空白，缩进命令被静默跳过 = 假绿面）
printf '  touch .t25-indent\n' > .harness/build-step.sh
rm -f .t25-ran
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 缩进命令构建面应启用且通过"; exit 1; }
[ -e .t25-indent ] || { echo "  ❌ FAIL 缩进命令也应启用构建面（静默跳过=假绿面）"; exit 1; }
rm -f .harness/build-step.sh .t25-built .t25-ran .t25-indent
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 无 build-step.sh 应跳过构建面（存量消费者零改动兼容）"; exit 1; }
echo "  ✅ PASS deliver-fail-fast-order"

echo "== T26: npm 发布白名单覆盖全部 .harness 配置（发布物卫生钉）=="
# files 白名单对 ignore 规则优先（.npmignore 实测无效），显式枚举是唯一可信源；
# 新增配置文件忘进白名单 = 消费者拿不到整套闸门配置且无任何报错。
is_template_repo() { command -v node >/dev/null 2>&1 && [ "$(node -p "require('$ROOT/package.json').name" 2>/dev/null)" = "pi-coding-harness" ]; }
if is_template_repo; then
  node -e '
  const fs=require("fs"),path=require("path");
  const root=process.argv[1];
  const files=JSON.parse(fs.readFileSync(path.join(root,"package.json"))).files||[];
  const skip=/^(baseline|checkpoints|verify-cache.*|current\.md|archive)$/;
  let missing=[];
  for(const d of [".harness",".harness/tasks"]){
    for(const f of fs.readdirSync(path.join(root,d),{withFileTypes:true})){
      if(!f.isFile()||skip.test(f.name))continue;
      if(!files.includes(d+"/"+f.name))missing.push(d+"/"+f.name);
    }
  }
  if(missing.length){console.error("  白名单缺失: "+missing.join(", "));process.exit(1)}
  ' "$ROOT" || { echo "  ❌ FAIL .harness 配置未全覆盖进 package.json files（新增配置必须同步白名单）"; exit 1; }
  # 反向钉：运行时态不得在 files 枚举里（防白名单退回整目录 ".harness"）
  node -e '
  const fs=require("fs"),path=require("path");
  const files=JSON.parse(fs.readFileSync(path.join(process.argv[1],"package.json"))).files||[];
  if(files.includes(".harness")){console.error("  files 退回整目录 .harness：本地态会随发布物漏出");process.exit(1)}
  ' "$ROOT" || { echo "  ❌ FAIL files 禁止整目录收录 .harness"; exit 1; }
  echo "  ✅ PASS npm-files-harness-coverage"
else
  echo "  （非模板仓：跳过发布白名单覆盖探针）"
fi

echo "== T27: tools/install.sh 消费者白名单安装（永不覆盖既有文件 + 不发模板私有物 + 开箱全绿）=="
# 背景：旧安装法 cp -r 全拷会覆盖消费者 README/LICENSE/package.json，并泄入模板私有物
# （assets 648K、CHANGELOG/.github/tools）与本仓踩坑记忆（M000 检测本仓考卷结构，消费者必红）。
# 模板专属探针：消费者仓不发 tools/（这本身就是白名单断言的一部分），缺失即跳过。
if [ ! -f "$ROOT/tools/install.sh" ]; then
  echo "  （非模板仓：无 tools/install.sh，跳过安装器探针）"
else
FAKE=$(mktemp -d)
git -C "$FAKE" init -q
git -C "$FAKE" config user.email t@t && git -C "$FAKE" config user.name t
echo 'my-project README DO-NOT-TOUCH' > "$FAKE/README.md"
echo 'my own AGENTS KEEP-ME' > "$FAKE/AGENTS.md"
echo 'custom-ignore' > "$FAKE/.gitignore"
mkdir -p "$FAKE/.pi/extensions" && echo 'keep-custom' > "$FAKE/.pi/extensions/mine.ts"
bash "$ROOT/tools/install.sh" "$FAKE" >/dev/null || { echo "  ❌ FAIL 合法 git 仓应安装成功"; rm -rf "$FAKE"; exit 1; }
grep -q DO-NOT-TOUCH "$FAKE/README.md" || { echo "  ❌ FAIL 不得覆盖消费者既有 README"; rm -rf "$FAKE"; exit 1; }
grep -q KEEP-ME "$FAKE/AGENTS.md" || { echo "  ❌ FAIL 既有 AGENTS.md 应跳过保原文件"; rm -rf "$FAKE"; exit 1; }
grep -q keep-custom "$FAKE/.pi/extensions/mine.ts" || { echo "  ❌ FAIL 既有扩展文件不得被动"; rm -rf "$FAKE"; exit 1; }
for f in scripts/verify.sh scripts/taskid-leak.sh .pi/extensions/harness-guard.ts .harness/checks.tsv .harness/memory.tsv .harness/tasks/task-template.md USAGE.md; do
  [ -e "$FAKE/$f" ] || { echo "  ❌ FAIL 安装缺少 $f"; rm -rf "$FAKE"; exit 1; }
done
[ -e "$FAKE/docs/harness-design.md" ] || { echo "  ❌ FAIL 安装缺少 docs/harness-design.md（USAGE 原理外指目标）"; rm -rf "$FAKE"; exit 1; }
for junk in CHANGELOG.md package.json assets .github tools README.en.md .harness/tasks/archive LICENSE SECURITY.md; do
  [ -e "$FAKE/$junk" ] && { echo "  ❌ FAIL 模板私有物 $junk 不应进消费者仓"; rm -rf "$FAKE"; exit 1; }
done
# 开箱考卷：模板耦合项不得预置为启用（README.md 引用、本仓踩坑记忆）；harness-test 套件默认启用（模板专属格自跳过）
grep '^arch-no-claude-residue' "$FAKE/.harness/checks.tsv" | grep -q 'README.md' && { echo "  ❌ FAIL 开箱考卷的残留检查不该扫消费者 README.md"; rm -rf "$FAKE"; exit 1; }
grep -qE '^harness-test[[:space:]]+bash tests/harness_test\.sh' "$FAKE/.harness/checks.tsv" || { echo "  ❌ FAIL harness-test 在消费者仓应默认启用（套件随引擎同步，模板格自跳过）"; rm -rf "$FAKE"; exit 1; }
[ -s "$FAKE/.harness/memory.tsv" ] && { echo "  ❌ FAIL 消费者 memory 应从空开始（既有条目是本仓历史）"; rm -rf "$FAKE"; exit 1; }
# .gitignore 追加而非替换：既有内容在 + 运行态行恰一条
grep -q custom-ignore "$FAKE/.gitignore" || { echo "  ❌ FAIL .gitignore 不得被覆盖"; rm -rf "$FAKE"; exit 1; }
[ "$(grep -c 'verify-cache' "$FAKE/.gitignore")" = 1 ] || { echo "  ❌ FAIL 运行态 ignore 行应恰一条"; rm -rf "$FAKE"; exit 1; }
# 非 git 目标拒绝
NG=$(mktemp -d)
bash "$ROOT/tools/install.sh" "$NG" >/dev/null 2>&1 && { echo "  ❌ FAIL 非 git 仓应拒绝安装"; rm -rf "$FAKE" "$NG"; exit 1; }
# 幂等重跑：rc 0 且 ignore 行不翻倍
bash "$ROOT/tools/install.sh" "$FAKE" >/dev/null || { echo "  ❌ FAIL 重跑应幂等成功"; rm -rf "$FAKE" "$NG"; exit 1; }
[ "$(grep -c 'verify-cache' "$FAKE/.gitignore")" = 1 ] || { echo "  ❌ FAIL 重跑不得重复追加"; rm -rf "$FAKE" "$NG"; exit 1; }
# 装完开箱 verify 全绿（通用闸门+空 memory，零红起步；套件自身全绿由显式格另钉，
# 此处临时注释 harness-test 避免每组装机场景嵌套全量——考卷默认启用面由 T37 钉）
( cd "$FAKE" && sed -E -i.bak 's/^harness-test/# harness-test/' .harness/checks.tsv && rm -f .harness/checks.tsv.bak )
( cd "$FAKE" && bash scripts/verify.sh --quiet ) || { echo "  ❌ FAIL 消费者开箱 verify 应全绿"; rm -rf "$FAKE" "$NG"; exit 1; }
rm -rf "$FAKE" "$NG"
echo "  ✅ PASS installer-whitelist"
fi

echo "== T28: taskid-leak 闸门——任务编号不出任务文档域（architecture.md §5.3，消费者项目实锤）=="
FAKE=$(mktemp -d)
OUT=$(mktemp)
git -C "$FAKE" init -q
git -C "$FAKE" config user.email t@t && git -C "$FAKE" config user.name t
mkdir -p "$FAKE/.harness/tasks" "$FAKE/src" "$FAKE/examples" "$FAKE/scripts"
cp "$ROOT/scripts/taskid-leak.sh" "$FAKE/scripts/"
printf '# ZQ9 重启快进\n\n## ZQ9b 分型\n' > "$FAKE/.harness/tasks/ROADMAP.md"
# 红1：标识符泄漏（去分隔小写形）
printf 'fn zq9_helper() {}\n' > "$FAKE/src/lib.rs"
( cd "$FAKE" && bash scripts/taskid-leak.sh >"$OUT" 2>&1 ) && { echo "  ❌ FAIL 标识符含任务编号应被抓"; exit 1; }
grep -q 'src/lib.rs' "$OUT" || { echo "  ❌ FAIL 命中未定位到文件"; exit 1; }
# 红2：文件名泄漏
: > "$FAKE/examples/chain_zq9b_probe.rs"
( cd "$FAKE" && bash scripts/taskid-leak.sh >"$OUT" 2>&1 ) && { echo "  ❌ FAIL 文件名含任务编号应被抓"; exit 1; }
grep -q 'chain_zq9b_probe' "$OUT" || { echo "  ❌ FAIL 文件名命中未列出"; exit 1; }
unlink "$FAKE/examples/chain_zq9b_probe.rs"
# 红3：注释前缀泄漏（大写原形）
printf '/// ZQ9（观测）：链头心跳累计\nfn hb() {}\n' > "$FAKE/src/lib.rs"
( cd "$FAKE" && bash scripts/taskid-leak.sh >"$OUT" 2>&1 ) && { echo "  ❌ FAIL 注释前缀任务编号应被抓"; exit 1; }
grep -q 'ZQ9' "$OUT" || { echo "  ❌ FAIL 注释命中未列出"; exit 1; }
# 红4：噪声前置不挤掉真泄漏（head 先于过滤的时序洞）
{ for i in 1 2 3 4 5 6 7 8; do echo "var ZQ9X${i} = 1;"; done; echo 'metrics["zq9_latency"]'; } > "$FAKE/src/noise.rs"
printf 'fn restart_fastforward() {}\n' > "$FAKE/src/lib.rs"
( cd "$FAKE" && bash scripts/taskid-leak.sh >"$OUT" 2>&1 ) && { echo "  ❌ FAIL 噪声上下文不得掩盖词边界命中"; exit 1; }
grep -q 'zq9_latency' "$OUT" || { echo "  ❌ FAIL 真泄漏行未列出（噪声挤占）"; exit 1; }
unlink "$FAKE/src/noise.rs"
# 红5：边界拼接形（S4FastForward 式）
printf 'fn ZQ9Probe() {}\n' > "$FAKE/src/camel.rs"
( cd "$FAKE" && bash scripts/taskid-leak.sh >"$OUT" 2>&1 ) && { echo "  ❌ FAIL 拼接形任务编号应被抓"; exit 1; }
grep -q 'ZQ9Probe' "$OUT" || { echo "  ❌ FAIL 拼接形命中未列出"; exit 1; }
# 绿0：纯数字延续不是拼接形（A12/U128 型数值/类型名不误报；字母延续 ZQ9Probe 上面红5已钉）
printf 'let v = zq9123 + ZQ900;\n' > "$FAKE/src/num.rs"
( cd "$FAKE" && bash scripts/taskid-leak.sh >"$OUT" 2>&1 ) && { echo "  ❌ FAIL 纯数字延续不应按拼接形报：$(head -3 "$OUT")"; exit 1; }
unlink "$FAKE/src/num.rs"
# 绿1：领域语言命名
printf '/// 链头心跳累计（重启快进后仍单调）\nfn heartbeat_from_chain_head() {}\n' > "$FAKE/src/lib.rs"
unlink "$FAKE/src/camel.rs"
( cd "$FAKE" && bash scripts/taskid-leak.sh >"$OUT" 2>&1 ) || { echo "  ❌ FAIL 领域命名应全绿：$(head -3 "$OUT")"; exit 1; }
# 绿2：路径限定豁免——历史文件放行，同 ID 新文件仍红
printf 'fn zq9_legacy() {}\n' > "$FAKE/src/legacy.rs"
printf '# 历史资产\nZQ9\tsrc/legacy.rs\nZQ9b\tsrc/legacy.rs\n' > "$FAKE/.harness/taskid-allow.txt"
( cd "$FAKE" && bash scripts/taskid-leak.sh >"$OUT" 2>&1 ) || { echo "  ❌ FAIL 历史文件豁免应放行：$(head -3 "$OUT")"; exit 1; }
printf 'fn zq9_modern() {}\n' > "$FAKE/src/modern.rs"
( cd "$FAKE" && bash scripts/taskid-leak.sh >"$OUT" 2>&1 ) && { echo "  ❌ FAIL 豁免路径不得外溢到新文件"; exit 1; }
grep -q 'modern.rs' "$OUT" || { echo "  ❌ FAIL 新文件命中未列出"; exit 1; }
unlink "$FAKE/src/legacy.rs"
# 绿3：裸 ID 全域豁免 + 内置 P0–P3 跳过 + 非首 token 不进注册表（契约边界，声明与实现对齐）
printf '## P0 阻塞清单\n\n## 待办 ZQ9c 非首token\n' > "$FAKE/.harness/tasks/EXTRA.md"
printf 'int P0_flag;\nfn zq9c_offregistry() {}\n' > "$FAKE/src/prio.rs"
printf '# 全域撞名\nZQ9\nZQ9b\n' > "$FAKE/.harness/taskid-allow.txt"
( cd "$FAKE" && bash scripts/taskid-leak.sh >"$OUT" 2>&1 ) || { echo "  ❌ FAIL 全域豁免+P0跳过应绿：$(head -3 "$OUT")"; exit 1; }
# 绿4：注册表空（新仓零起步；防假绿靠上面五组红例）
unlink "$FAKE/.harness/tasks/ROADMAP.md"
unlink "$FAKE/.harness/tasks/EXTRA.md"
( cd "$FAKE" && bash scripts/taskid-leak.sh >"$OUT" 2>&1 ) || { echo "  ❌ FAIL 注册表空应静默过"; exit 1; }
[ -s "$OUT" ] && { echo "  ❌ FAIL 静默过不得有输出（silent 口径）"; exit 1; }
unlink "$OUT"
rm -rf "$FAKE"
echo "  ✅ PASS taskid-leak（标识符/文件名/注释/噪声前置/拼接形五红 + 领域命名/路径豁免/全域豁免/空注册表四绿）"

echo "== T29: npm 一行入口——发布薄壳装出完整闭环（bin 声明/包内就位/失败语义/幂等不覆盖/开箱全绿）=="
# 背景：npm 路径此前只到"预览版"，完整闭环要求另开终端 git clone——安装转化断点。
# 本组钉：bin 声明与包名同名（npx 自动解析）；tarball 内含入口；从解包目录执行入口
# = install.sh 同语义（薄壳不吞错）；失败路径非 0；重跑幂等不覆盖既有文件。
if ! is_template_repo || ! command -v npm >/dev/null 2>&1; then
  echo "  （非模板仓或无 npm：跳过一行入口探针）"
else
  ENTRY=$(node -p "const b=require('$ROOT/package.json').bin; (typeof b==='object'? b['pi-coding-harness'] : b) || ''" 2>/dev/null || echo '')
  [ -n "$ENTRY" ] && [ -f "$ROOT/$ENTRY" ] || { echo "  ❌ FAIL package.json 未声明与包名同名的 bin 或入口文件不存在（npx -y pi-coding-harness 无法自动解析）"; exit 1; }
  head -1 "$ROOT/$ENTRY" | grep -q '^#!/usr/bin/env bash' || { echo "  ❌ FAIL 入口缺 bash shebang（npx 直接 exec 需 shebang）"; exit 1; }
  # 发布物卫生——入口与 install.sh 真实进包（dry-run 清单，不依赖发布动作）
  PACK=$(cd "$ROOT" && npm pack --dry-run 2>&1 || true)   # npm notice 行走 stderr，合并捕获
  echo "$PACK" | grep -q 'install\.sh' || { echo "  ❌ FAIL npm pack 清单缺 tools/install.sh（files 白名单漂移）"; exit 1; }
  echo "$PACK" | grep -q 'install-entry\.sh' || { echo "  ❌ FAIL npm pack 清单缺入口脚本"; exit 1; }
  # 模拟 npm 安装布局：真打包→解包→从包目录执行入口（不读仓库路径，钉"发布后可用"）
  PKGTGZ=$( (cd "$ROOT" && npm pack --pack-destination "$T") 2>/dev/null | tail -1)
  [ -f "$T/$PKGTGZ" ] || { echo "  ❌ FAIL npm pack 本地产包失败"; exit 1; }
  mkdir -p "$T/pkg" && tar -xzf "$T/$PKGTGZ" -C "$T/pkg"
  PKG_ENTRY="$T/pkg/package/$ENTRY"
  [ -f "$PKG_ENTRY" ] || { echo "  ❌ FAIL 解包后入口不在 $ENTRY"; exit 1; }
  # npm 安装将 bin 链入 node_modules/.bin/包名：经符号链接调用时 shebang 解析路径不变——
  # 入口必须自行解链定位 install.sh（实测：不解链则误进缺文件分支报错）
  BINDIR="$T/pkg/node_modules/.bin"
  mkdir -p "$BINDIR" && ln -sf "../../package/$ENTRY" "$BINDIR/pi-coding-harness"
  BRCT=0; "$BINDIR/pi-coding-harness" >/dev/null 2>&1 || BRCT=$?
  [ "$BRCT" -eq 1 ] || { echo "  ❌ FAIL 经 .bin 符号链接无参调用应报用法退 1，实 rc=${BRCT}（解链失败会退进缺文件分支）"; exit 1; }
  "$BINDIR/pi-coding-harness" 2>&1 | grep -q '用法' || { echo "  ❌ FAIL 符号链接调用未进用法分支（入口未解链，install.sh 定位失败）"; exit 1; }
  # 合法 git 目标，入口一行装出完整闭环（机构清单含五扩展/八 skill/两子代理）
  FAKE=$(mktemp -d)
  git -C "$FAKE" init -q
  git -C "$FAKE" config user.email t@t && git -C "$FAKE" config user.name t
  echo 'entry DO-NOT-TOUCH' > "$FAKE/README.md"
  ( cd "$FAKE" && git add README.md && git commit -qm init ) >/dev/null
  bash "$PKG_ENTRY" "$FAKE" >/dev/null || { echo "  ❌ FAIL 入口对合法 git 仓应安装成功"; rm -rf "$FAKE"; exit 1; }
  for f in scripts/verify.sh scripts/deliver.sh .pi/extensions/harness-guard.ts .pi/extensions/harness-stop.ts .pi/skills/propose/SKILL.md .pi/agents/qa.md .harness/checks.tsv .harness/tasks/task-template.md AGENTS.md USAGE.md docs/harness-design.md; do
    [ -e "$FAKE/$f" ] || { echo "  ❌ FAIL 入口安装缺少 ${f}（闭环机构不完整）"; rm -rf "$FAKE"; exit 1; }
  done
  grep -q DO-NOT-TOUCH "$FAKE/README.md" || { echo "  ❌ FAIL 入口安装不得覆盖既有 README"; rm -rf "$FAKE"; exit 1; }
  # 失败路径非 0 + 薄壳不吞错（与直调 install.sh 退出码对拍一致）
  NG=$(mktemp -d)
  RC_ENTRY=0; RC_DIRECT=0
  bash "$PKG_ENTRY" "$NG" >/dev/null 2>&1 || RC_ENTRY=$?
  bash "$T/pkg/package/tools/install.sh" "$NG" >/dev/null 2>&1 || RC_DIRECT=$?
  [ "$RC_ENTRY" -ne 0 ] || { echo "  ❌ FAIL 非 git 目标入口应非 0 退出"; rm -rf "$FAKE" "$NG"; exit 1; }
  [ "$RC_ENTRY" = "$RC_DIRECT" ] || { echo "  ❌ FAIL 薄壳吞/改错：入口 rc=${RC_ENTRY} ≠ 直调 rc=${RC_DIRECT}（对拍偏差）"; rm -rf "$FAKE" "$NG"; exit 1; }
  # 目录不存在路径也对拍：规格复现命令钉了双失败路径（不存在目录/非 git），测试不得缺半
  RC_ENTRY=0; RC_DIRECT=0
  bash "$PKG_ENTRY" "$T/nope-not-here" >/dev/null 2>&1 || RC_ENTRY=$?
  bash "$T/pkg/package/tools/install.sh" "$T/nope-not-here" >/dev/null 2>&1 || RC_DIRECT=$?
  [ "$RC_ENTRY" -ne 0 ] || { echo "  ❌ FAIL 不存在目录入口应非 0 退出"; rm -rf "$FAKE" "$NG"; exit 1; }
  [ "$RC_ENTRY" = "$RC_DIRECT" ] || { echo "  ❌ FAIL 不存在目录路径薄壳吞/改错：rc=${RC_ENTRY} ≠ 直调 rc=${RC_DIRECT}"; rm -rf "$FAKE" "$NG"; exit 1; }
  ( bash "$PKG_ENTRY" >/dev/null 2>&1 ) && { echo "  ❌ FAIL 无参应非 0 并给用法"; rm -rf "$FAKE" "$NG"; exit 1; }
  # 幂等重跑 rc 0 且已装文件字节不变（cksum 而非 md5：BSD/GNU 双可移植）
  SUM1=$( cd "$FAKE" && find . -type f ! -path './.git/*' -exec cksum {} \; | sort | cksum | awk '{print $1"_"$2}' )
  bash "$PKG_ENTRY" "$FAKE" >/dev/null || { echo "  ❌ FAIL 入口重跑应幂等成功"; rm -rf "$FAKE" "$NG"; exit 1; }
  SUM2=$( cd "$FAKE" && find . -type f ! -path './.git/*' -exec cksum {} \; | sort | cksum | awk '{print $1"_"$2}' )
  [ "$SUM1" = "$SUM2" ] || { echo "  ❌ FAIL 入口重跑改动已装文件（非幂等）"; rm -rf "$FAKE" "$NG"; exit 1; }
  # 开箱全绿：入口装出的项目内 verify 直接绿（等价 clone+install.sh 的硬证据；套件嵌套同上规避）
  ( cd "$FAKE" && sed -E -i.bak 's/^harness-test/# harness-test/' .harness/checks.tsv && rm -f .harness/checks.tsv.bak )
  ( cd "$FAKE" && bash scripts/verify.sh --quiet ) || { echo "  ❌ FAIL 入口安装后开箱 verify 应全绿"; rm -rf "$FAKE" "$NG"; exit 1; }
  rm -rf "$FAKE" "$NG"
  echo "  ✅ PASS npm-one-line-entry"
fi

echo "== T30: HC 判定单源——audit 等价矩阵 + 调用方接线 + 展示侧口径同步 =="
release_gate_configs
mkdir -p .harness/tasks
# 等价矩阵基准：2026-12-11 判定逻辑收敛单源前，对当时各实现逐格采样钉住；
# 分叉格（实现间结论不同的样本）一律按更严侧留档——闸门只收紧不放松。
audit_case() { # $1样本名 $2内容(printf %b，NOFILE=不建文件) $3期望pending $4期望noreply $5期望rc
  local nm="$1" body="$2" ep="$3" en="$4" er="$5" rc=0 out
  if [ "$body" = "NOFILE" ]; then rm -f .harness/tasks/current.md; else printf '%b' "$body" > .harness/tasks/current.md; fi
  out=$(bash scripts/tasklist.sh --audit) || rc=$?
  [ "$rc" = "$er" ] || { echo "  ❌ FAIL audit ${nm} rc=${rc} ≠ 期望 ${er}：$(printf '%s' "$out" | head -2)"; exit 1; }
  printf '%s\n' "$out" | grep -qx "pending=$ep" || { echo "  ❌ FAIL audit ${nm} 未勾选计数≠${ep}：$(printf '%s' "$out" | head -2)"; exit 1; }
  printf '%s\n' "$out" | grep -qx "noreply=$en" || { echo "  ❌ FAIL audit ${nm} 无证据计数≠${en}：$(printf '%s' "$out" | head -2)"; exit 1; }
}
audit_case s1 '# Human Confirmation\n- [ ] a 未勾\n' 1 0 1
audit_case s2 '# Human Confirmation\n- [x] a | 用户回复：同意\n' 0 0 0
audit_case s3 '# Human Confirmation\n- [x] a | 用户回复：   \n' 0 1 1
audit_case s4 '# Human Confirmation\n- [x] a | 用户回复: ok\n' 0 0 0
audit_case s6 '# Task\nx\n# Human Confirmation\n- [x] a | 用户回复：同意\n# Verification\n- [x] 执行自勾无证据\n' 0 0 0
audit_case s7 '# Human Confirmation\n## 小节\n- [x] a 无证据但小节标题复位\n' 0 0 0
audit_case s8 '# Human Confirmation\n- [ ]x畸形无空格\n' 1 0 1
audit_case s9 '# Human Confirmation\r\n- [x] a | 用户回复：同意\r\n' 0 0 0
audit_case s10 'NOFILE' 0 0 0
audit_case s11 '' 0 0 0
audit_case s12 '# Human Confirmation\n- [X] a 大写无证据\n' 0 1 1
# 分叉格（历史实现间结论不同，统一取更严侧）：
audit_case s13 '# human confirmation\n- [x] a 节名小写无证据\n' 0 1 1   # 节名大小写不敏感：小写标题同样进 HC 节判定
audit_case s14 '# Human Confirmation\n- [x] a | 用户回复: ok 以及 用户回复：\n' 0 1 1   # 同行混用半/全角冒号：按首个全角冒号后的内容判证据
audit_case s15 '# Human Confirmation\n- [x] a | 用户回复：\n' 0 1 1   # 证据完全缺失=无证据
audit_case s16 '# Human Confirmation\n- [x]a 勾选侧无空格\n' 0 1 1   # 勾选行匹配不要求行内空格（与未勾侧同口径）
# 混合格：违规原行随 audit 输出原样附带（供调用方直接呈报）
audit_case sm '# Human Confirmation\n- [ ] u 未勾\n- [x] v 无证据\n' 1 1 1
printf '%s\n' "$(bash scripts/tasklist.sh --audit)" | grep -qxF -- '- [x] v 无证据' || { echo "  ❌ FAIL audit 应原样附无证据行"; exit 1; }
# 展示侧口径同步（统一后畸形行也进注入清单——旧行为漏计）
printf '%b' '- [ ]x畸形\n' > .harness/tasks/current.md
printf '%s\n' "$(bash scripts/tasklist.sh)" | grep -qx 'pending=1' || { echo "  ❌ FAIL 展示侧应同步统一后口径"; exit 1; }
# 调用方接线：引用单源，不再复刻判定（提示文案中的「用户回复」字面串保留，存在钉由 T14 守）
grep -q -- '--audit' "$ROOT/scripts/deliver.sh" || { echo "  ❌ FAIL deliver 未调用单源 audit"; exit 1; }
grep -q 'NO_REPLY=' "$ROOT/scripts/deliver.sh" && { echo "  ❌ FAIL deliver 残留第二份判定 awk"; exit 1; } || true
grep -q -- '--audit' "$ROOT/.pi/extensions/harness-guard.ts" || { echo "  ❌ FAIL harness-guard 未调用单源 audit"; exit 1; }
grep -q 'inHC' "$ROOT/.pi/extensions/harness-guard.ts" && { echo "  ❌ FAIL harness-guard 残留第三份判定循环"; exit 1; } || true
# used-then-imported 静态钉：被使用的 node API 标识符必须同现于 import 行——漏 import 抛出的
#   ReferenceError 会被 try/catch 静默吞掉，strip-types 语法检查与存在性 grep 均不报
for fn in readFileSync statSync execFileSync; do
  if grep -q "${fn}(" "$ROOT/.pi/extensions/harness-guard.ts"; then
    grep -E '^[[:space:]]*import' "$ROOT/.pi/extensions/harness-guard.ts" | grep -q "${fn}" || { echo "  ❌ FAIL ${fn} 被使用但未导入（运行时 ReferenceError 会被 try/catch 静默吞）"; exit 1; }
  fi
done
# deliver 端到端：无证据勾选阻塞且原因可定位；畸形行阻塞（统一后）；完整审批放行
printf '# Task\nGET user\n# Diagnostics\n- 复现：tests\n# Human Confirmation\n- [x] a | 用户回复：   \n' > .harness/tasks/current.md
if bash scripts/deliver.sh >/dev/null 2>&1; then echo "  ❌ FAIL 无证据勾选应阻塞 deliver"; exit 1; fi
bash scripts/deliver.sh 2>&1 | grep -q '无用户回复证据' || { echo "  ❌ FAIL 阻塞文案缺可定位原因"; exit 1; }
printf '# Task\nGET user\n# Diagnostics\n- 复现：tests\n# Human Confirmation\n- [ ]x畸形\n' > .harness/tasks/current.md
bash scripts/deliver.sh >/dev/null 2>&1 && { echo "  ❌ FAIL 畸形未勾行应阻塞 deliver（统一后口径）"; exit 1; }
printf '# Task\nGET user\n# Diagnostics\n- 复现：tests\n# Human Confirmation\n- [x] a | 用户回复：同意\n' > .harness/tasks/current.md
bash scripts/deliver.sh >/dev/null 2>&1 || { echo "  ❌ FAIL 完整审批应放行 deliver"; exit 1; }
rm -f .harness/tasks/current.md
# guard 运行态五态钉：静态 grep 全绿 ≠ 运行时可用——最小桩包剥 pi 依赖后加载真扩展执行 handler（T19 同款桩法）
if command -v node >/dev/null 2>&1; then
  mkdir -p ext-stub/node_modules/@earendil-works/pi-coding-agent
  printf '{"name":"@earendil-works/pi-coding-agent","version":"0.0.0","type":"module","main":"index.js"}' > ext-stub/node_modules/@earendil-works/pi-coding-agent/package.json
  printf 'export const isToolCallEventType = (n, e) => !!e && (e.name === n || e.toolName === n);\nexport default {};\n' > ext-stub/node_modules/@earendil-works/pi-coding-agent/index.js
  cp "$ROOT/.pi/extensions/harness-guard.ts" ext-stub/harness-guard.ts
  cat > ext-stub/probe.mjs <<'EOF'
import { writeFileSync, unlinkSync, renameSync } from "node:fs"
const m = await import("./harness-guard.ts")
let h
m.default({ on: (ev, fn) => { if (ev === "tool_call") h = fn } })
const ev = { toolName: "edit", input: { path: "src/app.ts" } }
const HC = "# Task\nx\n# Human Confirmation\n"
const fail = (msg) => { console.error(msg); process.exit(1) }
try {
  writeFileSync(".harness/tasks/current.md", HC + "- [ ] a 未勾\n")
  const r1 = await h(ev, {})
  if (r1?.block !== true || !r1.reason.includes("HC-GATE")) fail("FAIL 未勾选应拦截")
  writeFileSync(".harness/tasks/current.md", HC + "- [x] a 无证据\n")
  const r1b = await h(ev, {})
  if (r1b?.block !== true || !r1b.reason.includes("未通过条目") || !r1b.reason.includes("无证据")) fail("FAIL 无证据勾选应拦截并附违规原行")
  writeFileSync(".harness/tasks/current.md", HC + "- [x] a | 用户回复：同意\n")
  if ((await h(ev, {})) !== undefined) fail("FAIL 完整审批应放行源码编辑")
  unlinkSync(".harness/tasks/current.md")
  if ((await h(ev, {})) !== undefined) fail("FAIL 无 current.md（Direct）应放行")
  writeFileSync(".harness/tasks/current.md", HC + "- [x] a | 用户回复：同意\n")
  renameSync("scripts/tasklist.sh", "scripts/tasklist.sh.gone")
  const r4 = await h(ev, {})
  if (!(r4?.block === true && r4.reason.includes("HC_AUDIT_UNAVAILABLE"))) fail("FAIL 判定面不可用应 fail-closed 并给修复码")
  renameSync("scripts/tasklist.sh.gone", "scripts/tasklist.sh")
  writeFileSync(".harness/tasks/current.md", HC + "- [ ] a 未勾\n")
  if ((await h({ toolName: "edit", input: { path: "f.md" } }, {})) !== undefined) fail("FAIL 文档路径不应触发判定/拦截")
  console.log("guard-runtime-ok")
} finally {
  try { renameSync("scripts/tasklist.sh.gone", "scripts/tasklist.sh") } catch {}
}
EOF
  node --experimental-strip-types --no-warnings ext-stub/probe.mjs >/dev/null 2>&1 || { echo "  ❌ FAIL guard 运行态五态断言未通过（可先手跑 node ext-stub/probe.mjs 看详情）"; exit 1; }
  rm -f .harness/tasks/current.md
else
  echo "  （无 node 环境：跳过 guard 运行态探针——静态钉与 deliver 端到端仍判）"
fi
echo "  ✅ PASS hc-audit-single-source"

echo "== T31: hygiene 增量卫生闸——本批新增行的流程坐标渗漏拦截（deliver 挂钩）=="
# 背景：§5.3 只机械扫任务编号首 token；决策号/评审对话号渗注释同属流程坐标，同一坑第二次后上闸
FAKE=$(mktemp -d); OUT=$(mktemp)
git -C "$FAKE" init -q
git -C "$FAKE" config user.email t@t && git -C "$FAKE" config user.name t
mkdir -p "$FAKE/scripts" "$FAKE/tests" "$FAKE/.harness/tasks"
cp "$ROOT/scripts/hygiene.sh" "$FAKE/scripts/"
printf '{"name":"pi-coding-harness"}\n' > "$FAKE/package.json"   # 模板仓标记：未跟踪全量面仅在模板仓启用
printf '#!/usr/bin/env bash\necho ok\n' > "$FAKE/scripts/clean.sh"
git -C "$FAKE" add -A && git -C "$FAKE" commit -qm base
# 红1：tracked 新增行带形态（评审对话号）
printf '# 修了个报错 评审 P1 回灌\n' >> "$FAKE/scripts/clean.sh"  # hygiene-ignore
( cd "$FAKE" && bash scripts/hygiene.sh >"$OUT" 2>&1 ) && { echo "  ❌ FAIL tracked 新增行含流程坐标应 FAIL"; exit 1; }
grep -q 'scripts/clean.sh' "$OUT" || { echo "  ❌ FAIL 命中未定位到文件"; exit 1; }
git -C "$FAKE" checkout -- scripts/clean.sh
# 绿1：干净新增放行
printf '# 报错文本包含文件名以便定位\n' >> "$FAKE/scripts/clean.sh"
( cd "$FAKE" && bash scripts/hygiene.sh ) || { echo "  ❌ FAIL 自包含注释应放行：$(cat "$OUT")"; exit 1; }
# 红2：未跟踪新文件全量扫描
printf '# 实现见规格 AC2 口径\n' > "$FAKE/scripts/fresh.sh"  # hygiene-ignore
( cd "$FAKE" && bash scripts/hygiene.sh >/dev/null 2>&1 ) && { echo "  ❌ FAIL 未跟踪新文件含流程坐标应 FAIL"; exit 1; }
# 绿5：消费者态（无模板仓标记）未跟踪面跳过——安装器拷出的机构副本不得当本批新增误拦
mv "$FAKE/package.json" "$FAKE/package.json.hold"
( cd "$FAKE" && bash scripts/hygiene.sh ) || { echo "  ❌ FAIL 非模板仓未跟踪面应静默跳过"; exit 1; }
mv "$FAKE/package.json.hold" "$FAKE/package.json"
rm -f "$FAKE/scripts/fresh.sh"
# 绿2：hygiene-ignore 豁免标记（钉这些形态的测试夹具自身必须能写出违例样本）
printf '# 钉形态示例 评审 P2 回灌  # hygiene-ignore\n' > "$FAKE/tests/fixture.sh"
( cd "$FAKE" && bash scripts/hygiene.sh ) || { echo "  ❌ FAIL hygiene-ignore 标记行应豁免"; exit 1; }
rm -f "$FAKE/tests/fixture.sh"
# 绿3：记录域不在扫描面（任务文档/变更日志携同样字样应放行）
printf '# 裁决 D2 回灌记录\n' > "$FAKE/.harness/tasks/note.md"  # hygiene-ignore
( cd "$FAKE" && bash scripts/hygiene.sh ) || { echo "  ❌ FAIL 记录域不应被扫"; exit 1; }
rm -f "$FAKE/.harness/tasks/note.md"
# 绿4：非 git 目录静默通过（silent 口径：无 diff 概念即过，不假红不假绿）
NG=$(mktemp -d)
( cd "$NG" && bash "$ROOT/scripts/hygiene.sh" ) || { echo "  ❌ FAIL 非 git 仓应静默通过"; exit 1; }
# 钩子存在钉：deliver 调用单源（防被静默移除，T14 同款）
grep -q 'hygiene.sh' "$ROOT/scripts/deliver.sh" || { echo "  ❌ FAIL deliver 未挂钩 hygiene 闸"; exit 1; }
# 全域升级钉：存量已清零，--full 扫代码域全部行必须绿（新渗漏注释即红——增量闸之外的全局兜底）
bash "$ROOT/scripts/hygiene.sh" --full || { echo "  ❌ FAIL 代码域存量流程坐标未清零（--full）"; exit 1; }
rm -f "$OUT"; RMW="rm"; $RMW -r -f "$FAKE" "$NG"
echo "  ✅ PASS comment-hygiene-gate"

echo "== T32: taskid-leak 跨环境一致性——core.quotePath=true（CI runner 默认语境）下任务文档域不得误判，真泄漏仍须被抓 =="
FAKE=$(mktemp -d)
OUT=$(mktemp)
git -C "$FAKE" init -q
git -C "$FAKE" config user.email t@t && git -C "$FAKE" config user.name t
git -C "$FAKE" config core.quotePath true   # 复现 CI 语境：git 把非 ASCII 路径加引号八进制转义，曾使排除前缀失配
[ "$(git -C "$FAKE" config --local --get core.quotePath)" = true ] || { echo "  ❌ FAIL 夹具 quotePath 设置未生效"; exit 1; }
mkdir -p "$FAKE/.harness/tasks/archive" "$FAKE/src" "$FAKE/scripts"
cp "$ROOT/scripts/taskid-leak.sh" "$FAKE/scripts/"
printf '# XR7 示例仓库实证\n' > "$FAKE/.harness/tasks/ROADMAP.md"
# 绿：任务文档域归档文件名含在册编号 + 非 ASCII 文件名（.harness/ 本就是排除域，合法命名不得外溢进扫描）
: > "$FAKE/.harness/tasks/archive/2026-12-11-XR7-示例仓库全流程实证.md"
( cd "$FAKE" && bash scripts/taskid-leak.sh >"$OUT" 2>&1 ) || { echo "  ❌ FAIL 转义语境下任务文档域文件名不得误报: $(head -3 "$OUT")"; exit 1; }
[ -s "$OUT" ] && { echo "  ❌ FAIL 静默过不得有输出（silent 口径）"; exit 1; }
# 红：同语境下扫描域真实泄漏仍须被抓（修复只治误报，不得降拦截强度）
printf 'fn xr7_helper() {}\n' > "$FAKE/src/lib.rs"
( cd "$FAKE" && bash scripts/taskid-leak.sh >"$OUT" 2>&1 ) && { echo "  ❌ FAIL 转义语境下真泄漏应被抓"; exit 1; }
grep -q 'src/lib.rs' "$OUT" || { echo "  ❌ FAIL 真泄漏命中未定位到文件"; exit 1; }
rm -f "$OUT"; rm -rf "$FAKE"
echo "  ✅ PASS taskid-leak 跨环境一致（quotePath 转义误报回归 + 拦截强度双向钉）"

echo "== T33: confgate 配置面证据对账——禁区 3 文件被改而 current.md 无用户回复证据勾选点名，交付阻塞 =="
FAKE=$(mktemp -d); OUT=$(mktemp)
git -C "$FAKE" init -q
git -C "$FAKE" config user.email t@t && git -C "$FAKE" config user.name t
mkdir -p "$FAKE/scripts" "$FAKE/.harness/tasks"
cp "$ROOT/scripts/confgate.sh" "$ROOT/scripts/tasklist.sh" "$FAKE/scripts/"
printf 'smoke\ttrue\n' > "$FAKE/.harness/checks.tsv"
printf 'DROP TABLE\n' > "$FAKE/.harness/forbidden.txt"
printf 'M000\t坑\t因\t修\t防\ttrue\n' > "$FAKE/.harness/memory.tsv"
git -C "$FAKE" add -A && git -C "$FAKE" commit -qm base
# 绿1：干净仓静默放行（exit 0 且无输出，silent 口径同 hygiene）
( cd "$FAKE" && bash scripts/confgate.sh >"$OUT" 2>&1 ) || { echo "  ❌ FAIL 无改动应放行：$(cat "$OUT")"; exit 1; }
[ -s "$OUT" ] && { echo "  ❌ FAIL 干净放行不应有输出（silent 口径）"; exit 1; }
# 红1：forbidden.txt 被改且无 current.md → 阻塞且输出点名文件 + reason code
printf 'rm -rf /\n' >> "$FAKE/.harness/forbidden.txt"
( cd "$FAKE" && bash scripts/confgate.sh >"$OUT" 2>&1 ) && { echo "  ❌ FAIL 配置面改动无证据应阻塞"; exit 1; }
grep -q 'forbidden.txt' "$OUT" || { echo "  ❌ FAIL 输出未点名被改文件（不可定位=验收失败）"; exit 1; }
grep -q 'CONFIG-UNAPPROVED' "$OUT" || { echo "  ❌ FAIL 缺 reason code CONFIG-UNAPPROVED"; exit 1; }
# 红2：HC 条目存在但未勾选 → 仍阻塞
printf '# Task\n\n# Human Confirmation\n- [ ] 同意 forbidden.txt 加一行 | 用户回复：同意\n' > "$FAKE/.harness/tasks/current.md"
( cd "$FAKE" && bash scripts/confgate.sh >/dev/null 2>&1 ) && { echo "  ❌ FAIL 未勾选不算批准"; exit 1; }
# 红3：已勾选但无「用户回复：」证据 → 仍阻塞（同 HC-GATE 无痕自勾口径）
printf '# Task\n\n# Human Confirmation\n- [x] 同意 forbidden.txt 加一行\n' > "$FAKE/.harness/tasks/current.md"
( cd "$FAKE" && bash scripts/confgate.sh >/dev/null 2>&1 ) && { echo "  ❌ FAIL 无回复证据的勾选不算批准"; exit 1; }
# 绿2：勾选 + 证据 + 点名文件 → 放行
printf '# Task\n\n# Human Confirmation\n- [x] 同意 forbidden.txt 加一行 | 用户回复：同意\n' > "$FAKE/.harness/tasks/current.md"
( cd "$FAKE" && bash scripts/confgate.sh >/dev/null 2>&1 ) || { echo "  ❌ FAIL 有证据点名应放行"; exit 1; }
# 红4：双文件改动只确认其一 → 仍阻塞且点名漏网件（逐文件对账，非一票通行）
printf 'extra-check\ttrue\n' >> "$FAKE/.harness/checks.tsv"
( cd "$FAKE" && bash scripts/confgate.sh >"$OUT" 2>&1 ) && { echo "  ❌ FAIL 未被点名的改动文件应仍阻塞"; exit 1; }
grep -q 'checks.tsv' "$OUT" || { echo "  ❌ FAIL 未点名漏网的 checks.tsv"; exit 1; }
grep -q 'forbidden.txt' "$OUT" && { echo "  ❌ FAIL 已确认文件不得重复报（逐文件差集非全量重报）"; exit 1; }
# 红5：git rm 删除形（含已 staged）须拦——删考卷是最强篡改，旧版按 index 口径判存在会漏此形
git -C "$FAKE" rm -q --cached .harness/memory.tsv
( cd "$FAKE" && bash scripts/confgate.sh >"$OUT" 2>&1 ) && { echo "  ❌ FAIL 暂存删除考卷应阻塞（index 口径盲区回归钉）"; exit 1; }
grep -q 'memory.tsv' "$OUT" || { echo "  ❌ FAIL 删除形未点名被删文件"; exit 1; }
# 绿4：补点名证据后删除形也放行（证据链同一条，不区分改写/删除）
printf '# Task\n\n# Human Confirmation\n- [x] 同意 forbidden.txt 加一行 | 用户回复：同意\n- [x] 同意摘除 memory.tsv | 用户回复：同意\n- [x] 同意 checks.tsv 加行 | 用户回复：同意\n' > "$FAKE/.harness/tasks/current.md"
( cd "$FAKE" && bash scripts/confgate.sh >"$OUT" 2>&1 ) || { echo "  ❌ FAIL 删除形有证据应放行: $(cat "$OUT")"; exit 1; }
# tasklist --confirm 单源单元：证据齐全/无证据/非 HC 节三态
printf '# Human Confirmation\n- [x] 改动 memory.tsv | 用户回复：ok\n# Verification\n- [x] 改动 memory.tsv | 用户回复：假证据在别的节\n' > "$FAKE/.harness/tasks/tl.md"
( cd "$FAKE" && bash scripts/tasklist.sh --confirm memory.tsv "$FAKE/.harness/tasks/tl.md" >/dev/null 2>&1 ) || { echo "  ❌ FAIL --confirm 有证据应 exit 0"; exit 1; }
( cd "$FAKE" && bash scripts/tasklist.sh --confirm checks.tsv "$FAKE/.harness/tasks/tl.md" >/dev/null 2>&1 ) && { echo "  ❌ FAIL --confirm 无此证据应 exit 1"; exit 1; }
printf '# Verification\n- [x] 改动 tlneedle | 用户回复：ok\n' > "$FAKE/.harness/tasks/tl2.md"
( cd "$FAKE" && bash scripts/tasklist.sh --confirm tlneedle "$FAKE/.harness/tasks/tl2.md" >/dev/null 2>&1 ) && { echo "  ❌ FAIL --confirm 非 HC 节勾选不算证据"; exit 1; }
# 非 git 目录静默通过（无 diff 概念即过，同 hygiene 口径）
NG=$(mktemp -d); mkdir -p "$NG/scripts" "$NG/.harness"
cp "$ROOT/scripts/confgate.sh" "$ROOT/scripts/tasklist.sh" "$NG/scripts/"
printf 'x\n' > "$NG/.harness/forbidden.txt"
( cd "$NG" && bash scripts/confgate.sh >/dev/null 2>&1 ) || { echo "  ❌ FAIL 非 git 仓应静默通过"; exit 1; }
# 钩子存在钉：deliver 调用单源（防被静默移除，T31 同款）
grep -q 'confgate.sh' "$ROOT/scripts/deliver.sh" || { echo "  ❌ FAIL deliver 未挂钩配置面对账"; exit 1; }
# deliver 端到端（接线有效性）：存在钉只证“调了”，本段证“真阻塞”——无证据时 rc≠0 且文案可达，
# 有证据时同批越过配置面进入后续段（以构建面/验证段标题为前进标志）
E2E=$(mktemp -d)
mkdir -p "$E2E/scripts" "$E2E/.harness/tasks"
for _s in deliver confgate hygiene tasklist verify baseline fingerprint compliance memory; do cp "$ROOT/scripts/$_s.sh" "$E2E/scripts/"; done
printf 'smoke\ttrue\n' > "$E2E/.harness/checks.tsv"
printf 'DROP TABLE\n' > "$E2E/.harness/forbidden.txt"
: > "$E2E/.harness/required-files.txt"
git -C "$E2E" init -q && git -C "$E2E" config user.email t@t && git -C "$E2E" config user.name t
git -C "$E2E" add -A && git -C "$E2E" commit -qm e2e-base
printf 'rm -rf /\n' >> "$E2E/.harness/forbidden.txt"
bash "$E2E/scripts/baseline.sh" snap >/dev/null 2>&1
if ( cd "$E2E" && bash scripts/deliver.sh >"$OUT" 2>&1 ); then echo "  ❌ FAIL 无证据的考卷改动应使 deliver 非 0"; exit 1; fi
grep -q 'CONFIG-UNAPPROVED' "$OUT" || { echo "  ❌ FAIL deliver 未透出 CONFIG-UNAPPROVED（闸门接了没通电）"; exit 1; }
cat > "$E2E/.harness/tasks/current.md" <<'EOF'
# Task
e2e 对账端到端
# Diagnostics
- 豁免：无行为变更：夹具
# Human Confirmation
- [x] 同意 forbidden.txt 加行 | 用户回复：同意
EOF
grep -q '^# Human Confirmation' "$E2E/.harness/tasks/current.md" || { echo "  ❌ FAIL 夹具 HC 节写入失败"; exit 1; }
( cd "$E2E" && bash scripts/deliver.sh >"$OUT" 2>&1 ) || true
grep -q 'CONFIG-UNAPPROVED' "$OUT" && { echo "  ❌ FAIL 有证据后 deliver 仍报 CONFIG-UNAPPROVED（未消费点名证据）"; exit 1; }
grep -q '2/6' "$OUT" || { echo "  ❌ FAIL 有证据后应越过配置面进入后续段（未前进=接线断）: $(tail -3 "$OUT")"; exit 1; }
rm -f "$OUT"; rm -rf "$FAKE" "$NG" "$E2E"
echo "  ✅ PASS confgate-config-tamper-block"

# 本组钉模板仓自身规约接线（architecture §5.4/skill/AGENTS/清单对账）——消费者仓的规约文件属用户域、
# 形态由消费者决定，整格为模板资产自检：非模板仓自跳过（消费者升级后套件启用即绿的守卫面）
if is_template_repo; then
echo "== T34: 反 flaky 测试条款——规约单源 + 评审轴/索引接线 + 收口纪律措辞 =="
grep -qE '^### 5\.4' "$ROOT/.harness/architecture.md" || { echo "  ❌ FAIL architecture.md 缺 §5.4 节（反 flaky 条款单源）"; exit 1; }
SEC=$(awk '/^### 5\.4/{f=1; next} /^#{1,3} /{f=0} f' "$ROOT/.harness/architecture.md")
for kw in sleep retry skip 超时; do
  printf '%s' "$SEC" | grep -qi -- "$kw" || { echo "  ❌ FAIL §5.4 未覆盖禁止手段：$kw"; exit 1; }
done
grep -qiE '完成信号|事件|回调' <<< "$SEC" || { echo "  ❌ FAIL §5.4 缺正向替代（先注册等待→再触发→等真实完成信号）"; exit 1; }
# 单源纪律：其余位置只引用编号不复刻条文（§5.4 字样接线即可）
grep -q '5\.4' "$ROOT/.pi/skills/code-review-expert/SKILL.md" || { echo "  ❌ FAIL 评审轴未引用 §5.4"; exit 1; }
grep -q '5\.4' "$ROOT/AGENTS.md" || { echo "  ❌ FAIL AGENTS.md 索引词未加 §5.4"; exit 1; }
# 收口纪律：报告后停/禁轮询 一行 + 禁区 3 机械化同步（措辞指向同一闸门）
grep -qE '禁止轮询|报告后停' "$ROOT/AGENTS.md" || { echo "  ❌ FAIL AGENTS.md 缺「报告后停/禁止轮询」收口纪律"; exit 1; }
grep -q 'confgate' "$ROOT/AGENTS.md" || { echo "  ❌ FAIL 禁区 3 措辞未与新机械闸门同步（提及 confgate）"; exit 1; }
# 清单双处同步钉（不变式 5：声明面与判定面不得漂移）——confgate 的文件集须与 AGENTS.md 禁区 3 列举逐件相等
CONF_SET=$(grep -A3 '^CONFIG_FILES=' "$ROOT/scripts/confgate.sh" | grep -oE '\.harness/[a-z-]+\.(tsv|txt|md)' | sed 's|^.harness/||' | LC_ALL=C sort | tr '\n' ' ')
DOC_SET=$(awk '/^3\. \*\*禁止静默修改/,/必须经用户确认/' "$ROOT/AGENTS.md" | grep -oE '`[a-z-]+\.(tsv|txt)`' | tr -d '`' | LC_ALL=C sort | tr '\n' ' ')
[ -n "$CONF_SET" ] || { echo "  ❌ FAIL confgate 清单解析为空（改动格式须同步本钉）"; exit 1; }
[ "$CONF_SET" = "$DOC_SET" ] || { echo "  ❌ FAIL 清单漂移：confgate=[$CONF_SET] vs AGENTS.md 禁区3=[$DOC_SET]"; exit 1; }
echo "  ✅ PASS anti-flaky-clause-wired"
else
  echo "  （非模板仓：跳过规约接线自检格）"
fi

echo "== T35: verify-cache v2 三要素（fp/head/at）+ 旧格式视为无缓存 + 单源接线 =="
FAKE=$(mktemp -d)
git -C "$FAKE" init -q
git -C "$FAKE" config user.email t@t && git -C "$FAKE" config user.name t
mkdir -p "$FAKE/scripts" "$FAKE/.harness"
cp "$ROOT/scripts/fingerprint.sh" "$ROOT/scripts/verify-cache.sh" "$FAKE/scripts/"
printf 'hello\n' > "$FAKE/app.sh" && git -C "$FAKE" add -A && git -C "$FAKE" commit -qm base
# write：三要素齐全，head 绑定当时提交（审计对账锚点）
( cd "$FAKE" && bash scripts/verify-cache.sh write ) || { echo "  ❌ FAIL write 应成功"; exit 1; }
grep -qE '^fp=[0-9a-f]{64}$' "$FAKE/.harness/verify-cache" || { echo "  ❌ FAIL 缺 fp= 键（64hex）"; exit 1; }
grep -q "^head=$(git -C "$FAKE" rev-parse HEAD)$" "$FAKE/.harness/verify-cache" || { echo "  ❌ FAIL head= 未绑定当前提交"; exit 1; }
grep -qE '^at=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' "$FAKE/.harness/verify-cache" || { echo "  ❌ FAIL at= 非 UTC ISO 戳"; exit 1; }
# match：仅 fp 键参与判定；改动后旧结论失效，重写后恢复
fp0=$( cd "$FAKE" && bash scripts/fingerprint.sh )
( cd "$FAKE" && bash scripts/verify-cache.sh match "$fp0" ) || { echo "  ❌ FAIL 指纹匹配应短路"; exit 1; }
printf 'more\n' >> "$FAKE/app.sh"
fp1=$( cd "$FAKE" && bash scripts/fingerprint.sh )
( cd "$FAKE" && bash scripts/verify-cache.sh match "$fp1" ) && { echo "  ❌ FAIL 内容已变旧指纹应不短路"; exit 1; }
( cd "$FAKE" && bash scripts/verify-cache.sh write "$fp1" ) || { echo "  ❌ FAIL 外部传入 fp 的 write 应成功（harness-stop 路径）"; exit 1; }
( cd "$FAKE" && bash scripts/verify-cache.sh match "$fp1" ) || { echo "  ❌ FAIL 重写后应短路"; exit 1; }
# 旧格式（单行裸指纹）= 无缓存：不短路不报错（存量作废为用户裁决，不做双格式兼容解析）
printf '%s\n' "$fp1" > "$FAKE/.harness/verify-cache"
( cd "$FAKE" && bash scripts/verify-cache.sh match "$fp1" ) && { echo "  ❌ FAIL 旧格式应视为无缓存（不得短路）"; exit 1; }
rm -f "$FAKE/.harness/verify-cache"
( cd "$FAKE" && bash scripts/verify-cache.sh match "$fp1" >/dev/null 2>&1 ) && { echo "  ❌ FAIL 无缓存文件应 exit 1"; exit 1; }
# 三要素不全拒写（非 git 仓 head 不可得）：fail-visible 不写残缺文件，下次老实全量
NG=$(mktemp -d); mkdir -p "$NG/scripts" "$NG/.harness"
cp "$ROOT/scripts/fingerprint.sh" "$ROOT/scripts/verify-cache.sh" "$NG/scripts/"
( cd "$NG" && bash scripts/verify-cache.sh write >/dev/null 2>&1 ) && { echo "  ❌ FAIL 非 git 仓 write 应拒写 exit 非 0"; exit 1; }
[ ! -f "$NG/.harness/verify-cache" ] || { echo "  ❌ FAIL 拒写不得留下残缺文件"; exit 1; }
# 钩子存在钉：deliver/harness-stop 均走单源，不内联格式解析（防漂移源复活）
grep -q 'verify-cache.sh.*write' "$ROOT/scripts/deliver.sh" || { echo "  ❌ FAIL deliver 未改走 verify-cache.sh write（内联写=第二实现）"; exit 1; }
grep -q 'verify-cache.sh' "$ROOT/.pi/extensions/harness-stop.ts" || { echo "  ❌ FAIL harness-stop 未改走 verify-cache.sh（内联解析=第二实现）"; exit 1; }
rm -rf "$FAKE" "$NG"
echo "  ✅ PASS verify-cache-v2"

echo "== T36: 装机标记与升级同步——三态判定/保守采纳/脏仓中止/断点提示/标记损坏拒升 =="
# 背景：安装器旧语义“永不覆盖”使重跑拿不到新版机制文件（三件同代问题挂账）。
# 本组钉升级契约：标记文件版本+指纹→未改引擎文件同步覆盖/已改落 .new 对照/缺失补装；
# 无标记存量装机保守采纳（本轮只建基线不覆盖，下次起同步）；机制域脏→E_DIRTY_TREE 中止；
# 标记损坏→E_LOCK_MALFORMED 拒升；版本相同重跑零改动（幂等）；跨版本升级打印 CHANGELOG 断点区间。
if ! is_template_repo || ! [ -f "$ROOT/tools/install.sh" ]; then
  echo "  （非模板仓或无安装器：跳过升级探针）"
else
  PV=$(grep -oE '"version": *"[^"]+"' "$ROOT/package.json" | head -1 | sed -E 's/.*: *"([^"]+)".*/\1/')
  [ -n "$PV" ] || { echo "  ❌ FAIL 模板 package.json 无 version 字段（升级标记的版本单源）"; exit 1; }

  # mk_fake：装好当前模板并提交，输出目录路径（调用方自行清理）
  mk_fake() {
    local d
    d=$(mktemp -d)
    git -C "$d" init -q
    git -C "$d" config user.email t@t && git -C "$d" config user.name t
    echo 'user DO-NOT-TOUCH' > "$d/README.md"
    ( cd "$d" && git add -A && git commit -qm init ) >/dev/null
    bash "$ROOT/tools/install.sh" "$d" >/dev/null || { echo "  ❌ FAIL mk_fake 安装失败"; exit 1; }
    ( cd "$d" && git add -A && git commit -qm installed ) >/dev/null
    echo "$d"
  }
  # lock_set_ver / lock_set_hash：夹具改造工具（模拟旧版装机基线），与实现同格式：path<TAB>checksum_bytes
  lock_set_ver() {
    local d="$1" v="$2" l="$1/.harness/harness.lock"
    if grep -q '^harness-version: ' "$l"; then
      sed -E "s|^harness-version: .*|harness-version: $v|" "$l" > "$l.tmp" && mv "$l.tmp" "$l"
    else
      { cat "$l"; echo "harness-version: $v"; } > "$l.tmp" && mv "$l.tmp" "$l"
    fi
  }
  lock_set_hash() {
    local d="$1" p="$2" h l="$1/.harness/harness.lock"
    h=$( cd "$d" && cksum "$p" | awk '{print $1"_"$2}' )
    awk -v p="$p" -v h="$h" '$1==p{$2=h} {print}' "$l" > "$l.tmp" && mv "$l.tmp" "$l"
  }

  # ── 红1：首次安装生成装机标记（版本单源 package.json + 逐引擎文件指纹）──
  D=$(mk_fake)
  [ -f "$D/.harness/harness.lock" ] || { echo "  ❌ FAIL 安装未生成 .harness/harness.lock 装机标记"; exit 1; }
  grep -qE "^harness-version: $PV$" "$D/.harness/harness.lock" || { echo "  ❌ FAIL 标记版本≠模板 package.json version（${PV}）"; exit 1; }
  grep -qE '^scripts/verify\.sh\s[0-9]+_[0-9]+$' "$D/.harness/harness.lock" || { echo "  ❌ FAIL 标记缺引擎文件指纹行（格式 path<TAB>checksum_bytes）"; exit 1; }

  # ── 红2：版本落后升级——未改→同步覆盖 / 已改→.new 对照 / 缺失→补装；用户文件与自定义扩展不动 ──
  printf 'OLD-VERIFY-v1\n' > "$D/scripts/verify.sh"; lock_set_hash "$D" scripts/verify.sh; lock_set_ver "$D" 0.1.1
  printf 'MY CUSTOM TEXT\n' >> "$D/docs/harness-design.md"
  echo 'keep-me' > "$D/.pi/extensions/mine.ts"
  rm "$D/.pi/extensions/harness-diag.ts"
  mkdir -p "$D/tests"; [ -f "$D/tests/harness_test.sh" ] || echo placeholder > "$D/tests/harness_test.sh"
  ( cd "$D" && git add -A && git commit -qm downgrade-baseline ) >/dev/null
  OUT=$(mktemp)
  bash "$ROOT/tools/install.sh" "$D" >"$OUT" 2>&1 || { echo "  ❌ FAIL 升级应成功 rc0：$(tail -3 "$OUT")"; exit 1; }
  cmp -s "$ROOT/scripts/verify.sh" "$D/scripts/verify.sh" || { echo "  ❌ FAIL 未改引擎文件应同步为新版内容"; exit 1; }
  grep -q 'MY CUSTOM TEXT' "$D/docs/harness-design.md" || { echo "  ❌ FAIL 已改引擎文件不得覆盖（应保用户内容）"; exit 1; }
  [ -f "$D/.harness/merge/docs/harness-design.md.new" ] || { echo "  ❌ FAIL 已改引擎文件新版应落 .harness/merge/ 对照副本"; exit 1; }
  [ ! -f "$D/docs/harness-design.md.new" ] && grep -q 'harness-design.md.new' "$OUT" || { echo "  ❌ FAIL 升级输出应点名待合并副本"; exit 1; }
  [ -f "$D/.pi/extensions/harness-diag.ts" ] || { echo "  ❌ FAIL 缺失引擎文件应补装"; exit 1; }
  grep -q keep-me "$D/.pi/extensions/mine.ts" || { echo "  ❌ FAIL 用户自定义扩展不得被动"; exit 1; }
  grep -q DO-NOT-TOUCH "$D/README.md" || { echo "  ❌ FAIL 用户文件 README 不得动"; exit 1; }
  grep -qE "^harness-version: $PV$" "$D/.harness/harness.lock" || { echo "  ❌ FAIL 升级后标记版本应更新为 $PV"; exit 1; }
  # 断点提示：锁版 0.1.1 → 只打印 (0.1.1, $PV] 区间编号节；Unreleased 与区间外节不得刷屏
  grep -q '^## 0\.1\.2' "$OUT" || { echo "  ❌ FAIL 升级应打印区间内 CHANGELOG 行为断点（## 0.1.2）"; exit 1; }
  grep -q '^## 0\.1\.0' "$OUT" && { echo "  ❌ FAIL 断点提示不得全量刷屏（区间外节 ## 0.1.0 不应出现）"; exit 1; }
  grep -q '^## Unreleased' "$OUT" && { echo "  ❌ FAIL 断点提示不得包含未发布节（Unreleased）"; exit 1; }

  # ── 红3：机制文件域脏→ E_DIRTY_TREE 硬中止，零改动 ──
  lock_set_ver "$D" 0.1.1
  echo 'uncommitted' > "$D/scripts/zz-local.sh"
  ( cd "$D" && git add .harness/harness.lock && git commit -qm dirty-setup ) >/dev/null
  OUTD=$(mktemp)
  bash "$ROOT/tools/install.sh" "$D" >"$OUTD" 2>&1 && { echo "  ❌ FAIL 机制域未提交变更应中止升级"; exit 1; }
  grep -q 'E_DIRTY_TREE' "$OUTD" || { echo "  ❌ FAIL 脏仓中止应报 reason code E_DIRTY_TREE"; exit 1; }
  grep -q '^harness-version: 0\.1\.1$' "$D/.harness/harness.lock" || { echo "  ❌ FAIL 中止后标记版本不得被半更新"; exit 1; }
  rm "$D/scripts/zz-local.sh"
  # 套件脏变体：tests/harness_test.sh 属引擎域，未提交改动同样中止（脏判域随引擎清单扩展）
  printf 'DIRTY-SUITE\n' >> "$D/tests/harness_test.sh"
  OUTDS=$(mktemp)
  bash "$ROOT/tools/install.sh" "$D" >"$OUTDS" 2>&1 && { echo "  ❌ FAIL 套件未提交改动应被脏判拦截（引擎域对账）"; exit 1; }
  grep -q 'E_DIRTY_TREE' "$OUTDS" || { echo "  ❌ FAIL 套件脏变体应报 E_DIRTY_TREE"; exit 1; }
  git -C "$D" checkout -- tests/harness_test.sh
  rm -f "$OUTDS"

  # ── 红4：标记损坏→ E_LOCK_MALFORMED 拒升（fail-visible，不猜基线不静默重建）──
  grep -v '^harness-version: ' "$D/.harness/harness.lock" > "$D/.harness/harness.lock.tmp" && mv "$D/.harness/harness.lock.tmp" "$D/.harness/harness.lock"
  ( cd "$D" && git add -A && git commit -qm malformed ) >/dev/null
  OUTM=$(mktemp)
  bash "$ROOT/tools/install.sh" "$D" >"$OUTM" 2>&1 && { echo "  ❌ FAIL 无版本行的标记应拒绝升级而非重建"; exit 1; }
  grep -q 'E_LOCK_MALFORMED' "$OUTM" || { echo "  ❌ FAIL 标记损坏应报 reason code E_LOCK_MALFORMED"; exit 1; }
  # 垃圾版本值同拒：非法语义版本不得进区间比较/断点端点（收紧侧，与缺行同码）
  lock_set_ver "$D" garbage-v1
  ( cd "$D" && git add -A && git commit -qm garbage ) >/dev/null
  bash "$ROOT/tools/install.sh" "$D" 2>&1 | grep -q 'E_LOCK_MALFORMED' || { echo "  ❌ FAIL 非语义版本值应报 E_LOCK_MALFORMED 拒升"; exit 1; }

  # ── 红5：降级设防——已装版本高于安装器版本 → E_DOWNGRADE 拒降，零改动 ──
  lock_set_ver "$D" "$PV"
  ( cd "$D" && git add -A && git commit -qm restore-ver ) >/dev/null
  lock_set_ver "$D" 9.9.9
  ( cd "$D" && git add -A && git commit -qm ahead ) >/dev/null
  OUTG=$(mktemp)
  bash "$ROOT/tools/install.sh" "$D" >"$OUTG" 2>&1 && { echo "  ❌ FAIL 旧安装器对已装新版应拒绝降级"; exit 1; }
  grep -q 'E_DOWNGRADE' "$OUTG" || { echo "  ❌ FAIL 降级拒绝应报 reason code E_DOWNGRADE"; exit 1; }
  grep -q '^harness-version: 9\.9\.9$' "$D/.harness/harness.lock" || { echo "  ❌ FAIL 拒绝降级不得改动标记"; exit 1; }

  # ── 红6：目标目录不存在 → E_NO_TARGET 字面可 grep（reason code 封闭集合无缺口）──
  bash "$ROOT/tools/install.sh" "$T/nope-absent-path" 2>&1 | grep -q 'E_NO_TARGET' || { echo "  ❌ FAIL 不存在目标应报 E_NO_TARGET（不依赖 locale 的变量展开形）"; exit 1; }

  # ── 红7：版本相同重跑——已是最新，零改动（幂等，不产生对照副本噪声）──
  lock_set_ver "$D" "$PV"
  printf 'LOCAL EDIT SAME VER\n' >> "$D/scripts/compliance.sh"
  ( cd "$D" && git add -A && git commit -qm samever ) >/dev/null
  SUM1=$( cd "$D" && find . -type f ! -path './.git/*' -exec cksum {} \; | sort | cksum | awk '{print $1"_"$2}' )
  OUTI=$(mktemp)
  bash "$ROOT/tools/install.sh" "$D" >"$OUTI" 2>&1 || { echo "  ❌ FAIL 版本相同重跑应 rc0"; exit 1; }
  grep -q '已是最新' "$OUTI" || { echo "  ❌ FAIL 版本相同应明确报告已是最新"; exit 1; }
  SUM2=$( cd "$D" && find . -type f ! -path './.git/*' -exec cksum {} \; | sort | cksum | awk '{print $1"_"$2}' )
  [ "$SUM1" = "$SUM2" ] || { echo "  ❌ FAIL 版本相同重跑不得改动任何文件（含 .new 噪声）"; exit 1; }

  # ── 红8a：发版切节后区间真实命中——(旧版, PV] 应打印 PV 编号节，不再落入兜底分支 ──
  lock_set_ver "$D" 0.1.3
  ( cd "$D" && git add -A && git commit -qm range-hit ) >/dev/null
  OUTE=$(mktemp)
  bash "$ROOT/tools/install.sh" "$D" >"$OUTE" 2>&1 || { echo "  ❌ FAIL 断点区间升级应成功 rc0"; exit 1; }
  grep -q "^## $PV" "$OUTE" || { echo "  ❌ FAIL 切节后的当前版本断点节应被打印（发版切节纪律的消费端）"; exit 1; }
  grep -q '请通读' "$OUTE" && { echo "  ❌ FAIL 区间命中时不得误报兜底句"; exit 1; }

  # ── 红8b：区间内无编号节（发版未切节形）→ 兜底句可见，禁止静默空标题；同步仍执行 ──
  # 真实 CHANGELOG 随发布演化，不可用作空区间数据源——自造最小假包（安装器取 HEAD 版=本逻辑）
  P2=$(mktemp -d)
  ( cd "$ROOT" && git archive HEAD ) | tar -x -C "$P2"
  printf '{\n  "name": "pi-coding-harness",\n  "version": "0.0.2"\n}\n' > "$P2/package.json"
  printf '%s\n' '# Changelog' '> 用途：消费者升级行为断点。' '' '## Unreleased - x' '- future-entry' '## 0.0.1 - d' '- old-entry（区间外旧节，不得打印）' > "$P2/CHANGELOG.md"
  F2=$(mktemp -d)
  git -C "$F2" init -q
  git -C "$F2" config user.email t@t && git -C "$F2" config user.name t
  echo x > "$F2/README.md"; ( cd "$F2" && git add -A && git commit -qm i ) >/dev/null
  bash "$P2/tools/install.sh" "$F2" >/dev/null 2>&1 || { echo "  ❌ FAIL 假包首次安装应成功"; exit 1; }
  ( cd "$F2" && git add -A && git commit -qm inst ) >/dev/null
  lock_set_ver "$F2" 0.0.1
  ( cd "$F2" && git add -A && git commit -qm back-001 ) >/dev/null
  OUTX=$(mktemp)
  bash "$P2/tools/install.sh" "$F2" >"$OUTX" 2>&1 || { echo "  ❌ FAIL 空断点区间升级应成功 rc0：$(tail -3 "$OUTX")"; exit 1; }
  grep -q '请通读' "$OUTX" || { echo "  ❌ FAIL 区间无编号节时应打印兜底提示而非静默空标题"; exit 1; }
  grep -q '^## Unreleased' "$OUTX" && { echo "  ❌ FAIL 兜底格不得泄入 Unreleased 节内容"; exit 1; }
  grep -q '区间外旧节' "$OUTX" && { echo "  ❌ FAIL 区间下界旧节内容不得打印"; exit 1; }
  rm -rf "$P2" "$F2"

  # ── 红9：无标记存量装机→保守采纳（本轮不覆盖仅建基线，提交后下轮未改文件自动同步）──
  E=$(mk_fake)
  rm -f "$E/.harness/harness.lock"
  printf 'LEGACY-013\n' > "$E/scripts/verify.sh"
  ( cd "$E" && git add -A && git commit -qm legacy ) >/dev/null
  OUTL=$(mktemp)
  bash "$ROOT/tools/install.sh" "$E" >"$OUTL" 2>&1 || { echo "  ❌ FAIL 存量装机重跑应成功（保守采纳）"; exit 1; }
  grep -q 'LEGACY-013' "$E/scripts/verify.sh" || { echo "  ❌ FAIL 无标记首轮不得覆盖既有引擎文件（无基线可证未改）"; exit 1; }
  [ -f "$E/.harness/harness.lock" ] || { echo "  ❌ FAIL 存量采纳应生成标记基线"; exit 1; }
  grep -q '^adopted: 1$' "$E/.harness/harness.lock" || { echo "  ❌ FAIL 采纳基线应标 adopted: 1（版本声明不可信，下次强制同步）"; exit 1; }
  ( cd "$E" && git add -A && git commit -qm adopted ) >/dev/null
  bash "$ROOT/tools/install.sh" "$E" >/dev/null 2>&1 || { echo "  ❌ FAIL 采纳后第二轮升级应成功"; exit 1; }
  cmp -s "$ROOT/scripts/verify.sh" "$E/scripts/verify.sh" || { echo "  ❌ FAIL 采纳后下一轮未改引擎文件应同步（保守采纳两轮语义）"; exit 1; }
  grep -q '^adopted: 1$' "$E/.harness/harness.lock" && { echo "  ❌ FAIL 完成同步后 adopted 标记应消失（信任重建）"; exit 1; }

  # ── 绿：升级后目标仓开箱全绿（同步不得装坏机制：考卷绿由套件格覆盖、验收套件绿显式钉）──
  ( cd "$D" && git add -A && git commit -qm final >/dev/null ) || true
  ( cd "$E" && sed -E -i.bak 's/^harness-test/# harness-test/' .harness/checks.tsv && rm -f .harness/checks.tsv.bak )
  ( cd "$E" && bash scripts/verify.sh --quiet ) || { echo "  ❌ FAIL 升级后消费者开箱 verify 应全绿"; exit 1; }
  ( cd "$E" && bash tests/harness_test.sh >/dev/null 2>&1 ) || { echo "  ❌ FAIL 升级后消费者验收套件应 exit 0（模板专属组自跳过）"; exit 1; }

  rm -f "$OUT" "$OUTD" "$OUTM" "$OUTG" "$OUTI" "$OUTL" "$OUTE" "$OUTX"
  rm -rf "$D" "$E"
  echo "  ✅ PASS installer-upgrade-sync（首轮标记/三态同步/脏仓中止/损坏拒升/降级拒绝/区间命中+空区间兜底/同版幂等/保守采纳两轮）"
fi

echo "== T37: 机制套件引擎域化——升级随引擎同步 / 存量首轮迁移对照 / tests 其余文件仍用户域 =="
# 背景：套件旧属用户域，消费者升级后新引擎配旧套件（新机制零覆盖 + 旧格对新形态假红，示例仓实锤）。
# 本组钉：套件入引擎清单；存量无 tests 基线首轮落对照+迁移说明；处理副本后下轮自动同步；
# 新装起步考卷 harness-test 默认启用；tests/ 其余文件永不被动。
if ! is_template_repo || ! [ -f "$ROOT/tools/install.sh" ]; then
  echo "  （非模板仓或无安装器：跳过套件同步探针）"
else
  SUITE=tests/harness_test.sh
  # 绿1：首次安装——套件入装机标记清单且内容一致
  S=$(mk_fake)
  grep -qE "^tests/harness_test\.sh\s[0-9]+_[0-9]+$" "$S/.harness/harness.lock" || { echo "  ❌ FAIL 套件应在装机标记引擎清单内"; exit 1; }
  cmp -s "$ROOT/$SUITE" "$S/$SUITE" || { echo "  ❌ FAIL 首装套件应与模板一致"; exit 1; }
  # 新装起步考卷：harness-test 默认启用（非注释行），且落在解析器三字段契约内（mode 精确等于 cache——行尾注释会污染 mode 使缓存永不生效）
  grep -qE '^harness-test[[:space:]]+bash tests/harness_test\.sh' "$S/.harness/checks.tsv" || { echo "  ❌ FAIL 新装起步考卷 harness-test 应默认启用"; exit 1; }
  awk -F'\t' '$1=="harness-test"{if (NF==3 && $3=="cache") ok=1} END{exit !ok}' "$S/.harness/checks.tsv" || { echo "  ❌ FAIL harness-test 行须为 名称/命令/mode 三字段（mode 精确 cache 才能命中缓存）"; exit 1; }

  # 绿1b：同版本但标记缺 tests 条目（旧标记形态×新安装器）——投对照副本+迁移说明，禁止静默记基线
  awk -F'\t' -v p='tests/harness_test.sh' '$1!=p' "$S/.harness/harness.lock" > "$S/.harness/harness.lock.tmp" && mv "$S/.harness/harness.lock.tmp" "$S/.harness/harness.lock"
  ( cd "$S" && git add -A && git commit -qm drop-entry ) >/dev/null
  OUTB=$(mktemp)
  bash "$ROOT/tools/install.sh" "$S" >"$OUTB" 2>&1 || { echo "  ❌ FAIL 同版缺条目重跑应成功 rc0"; exit 1; }
  [ -f "$S/.harness/merge/tests/harness_test.sh.new" ] || { echo "  ❌ FAIL 同版缺条目的套件应投对照副本而非静默记基线"; exit 1; }
  grep -q '随引擎同步' "$OUTB" || { echo "  ❌ FAIL 同版缺条目投递应输出套件迁移说明"; exit 1; }
  rm -f "$OUTB"

  # 绿2：tests/ 其余文件用户域——消费者项目测试在升级中不动
  echo 'PROJECT OWN TEST' > "$S/tests/project_custom_test.sh"
  ( cd "$S" && git add -A && git commit -qm user-test ) >/dev/null

  # 红1：存量 0.2.0 形（lock 无 tests 条目 + 本地套件旧代字节）——首轮不覆盖，落对照副本+迁移说明
  printf 'OLD-SUITE-GEN1\n' > "$S/$SUITE"
  awk -F'\t' -v p='tests/harness_test.sh' '$1!=p' "$S/.harness/harness.lock" > "$S/.harness/harness.lock.tmp" && mv "$S/.harness/harness.lock.tmp" "$S/.harness/harness.lock"
  lock_set_ver "$S" 0.1.1
  ( cd "$S" && git add -A && git commit -qm legacy-suite ) >/dev/null
  OUTS=$(mktemp)
  bash "$ROOT/tools/install.sh" "$S" >"$OUTS" 2>&1 || { echo "  ❌ FAIL 存量迁移升级应成功 rc0：$(tail -3 "$OUTS")"; exit 1; }
  grep -q 'OLD-SUITE-GEN1' "$S/$SUITE" || { echo "  ❌ FAIL 无基线存量套件首轮不得覆盖"; exit 1; }
  [ -f "$S/.harness/merge/tests/harness_test.sh.new" ] || { echo "  ❌ FAIL 新版套件应落 .harness/merge/ 对照副本"; exit 1; }
  cmp -s "$ROOT/$SUITE" "$S/.harness/merge/tests/harness_test.sh.new" || { echo "  ❌ FAIL 对照副本应为新版内容"; exit 1; }
  grep -q '随引擎同步' "$OUTS" || { echo "  ❌ FAIL 套件迁移应输出专项说明（随引擎同步/处理副本后下轮自动）"; exit 1; }
  grep -qE "^tests/harness_test\.sh\s[0-9]+_[0-9]+$" "$S/.harness/harness.lock" || { echo "  ❌ FAIL 首轮后标记应补登 tests 条目（新代基线）"; exit 1; }
  grep -q 'PROJECT OWN TEST' "$S/tests/project_custom_test.sh" || { echo "  ❌ FAIL tests/ 其余文件属用户域不得被动"; exit 1; }

  # 绿3：消费者处理副本（采纳新版）后，下轮升级按未改路径自动同步（不再报套件迁移）
  cp "$S/.harness/merge/tests/harness_test.sh.new" "$S/$SUITE"
  rm "$S/.harness/merge/tests/harness_test.sh.new"
  ( cd "$S" && git add -A && git commit -qm adopt-suite ) >/dev/null
  lock_set_ver "$S" 0.1.1
  ( cd "$S" && git add -A && git commit -qm retrigger ) >/dev/null
  OUTS2=$(mktemp)
  bash "$ROOT/tools/install.sh" "$S" >"$OUTS2" 2>&1 || { echo "  ❌ FAIL 采纳后二轮升级应成功"; exit 1; }
  cmp -s "$ROOT/$SUITE" "$S/$SUITE" || { echo "  ❌ FAIL 处理后套件应按未改路径同步"; exit 1; }
  grep -q 'tests/harness_test.sh → .harness/merge' "$OUTS2" && { echo "  ❌ FAIL 同步路径不应再报套件迁移对照"; exit 1; }

  # 绿4：同步后消费者仓套件可跑（自跳过契约不破：套件能装进临时仓并 exit 0——重量验证由 T36 绿格承担，此处钉新代套件可执行入口存在）
  [ -s "$S/$SUITE" ] && bash -n "$S/$SUITE" || { echo "  ❌ FAIL 同步后套件应完整可解析"; exit 1; }

  rm -f "$OUTS" "$OUTS2"
  rm -r "$S"
  echo "  ✅ PASS suite-engine-domain（首装入册/存量迁移对照/处理后自动同步/用户文件隔离）"
fi

echo
echo "== 全部测试通过 =="
