# pi-harness-example

一个刻意小到 30 行的词频 CLI（`wf`），用来演示 [pi-coding-harness](https://github.com/0xZeus1111/pi-coding-harness) 的四阶段工单纪律：
propose（人批方案）→ apply（TDD 红绿）→ deliver（机械闸门）→ archive（全程留痕）。

> 用法：`node wf.js README.md`；只看头部词：`node wf.js --top 5 --min 2 README.md`（非法值非零退出）；只看高频词：`node wf.js --top 10 README.md`、`node wf.js --min 2 README.md`（可组合，先过滤后取前 N）

## How this repo demonstrates the harness（5 anchors / 读这份仓库的 5 个锚点）

Every quality claim maps to an artifact you can open here:

1. **`git log`** — 3 commits: baseline app → `npx -y pi-coding-harness .` one-line install → the feature ticket (message records `deliver exit 0`)
2. **`.harness/tasks/archive/*.md`** — the one shipped ticket, end to end: requirement, human-confirmed decisions (with the user's literal replies), acceptance criteria checked against green tests
3. **`.harness/checks.tsv`** — the project's verification matrix (`bash scripts/verify.sh` → exit 0); the ticket added two rows via memory guardrail, not by hand
4. **`.harness/memory.tsv`** — one five-part incident note (symptom / root-cause / fix / guardrail / detection): mistakes become automated gates, not folklore
5. **`wf.test.mjs`** — TDD evidence: 10 tests including a process-level one (real CLI stdout, non-zero exit on bad flags)

中文一句话版：装机一行 npx → 工单先过人批（归档件里有用户回复原文）→ 先红后绿的测试 → `deliver.sh` 全绿才许 commit → 踩的坑当场变成闸门（memory.tsv）。全程无一处"我说完成了"。
