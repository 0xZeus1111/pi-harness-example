// .pi/extensions/harness-status.ts — harness 状态注入
//
// 每轮 agent 循环前把 harness 状态注入 system prompt 的 `harness-status` 节：
// 验证矩阵 / 必选文件 / 踩坑记忆 / 任务进度 / 基线快照 / 最近提交 / 交付判据。
// 任务进度（T-G2）：current.md 未勾项经 scripts/tasklist.sh 提取注入——长任务/compaction 后
// “做到哪了”不靠模型自觉；无 current.md 零注入（Direct 模式零噪音）。
// 用 sections 原地 diff（保缓存），比整段替换 system prompt 更优。

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, statSync } from "node:fs";

// tsv 非注释非空行数
function tsvCount(file: string): number {
  try {
    return readFileSync(file, "utf8")
      .split("\n")
      .filter((l) => l.trim() !== "" && !l.startsWith("#")).length;
  } catch {
    return 0;
  }
}

// 任务进度（T-G2）：解析单一实现在 scripts/tasklist.sh（与 guard/deliver 同判定，扩展只格式化）
function taskProgress(): string[] {
  if (!existsSync(".harness/tasks/current.md")) return [];
  let out: string;
  try {
    out = execFileSync("bash", ["scripts/tasklist.sh"], { encoding: "utf8" });
  } catch {
    return ["任务进度: 提取失败（scripts/tasklist.sh 未跑成，非无待办）"]; // fail-visible，不假绿
  }
  const lines = out.split("\n").filter((l) => l !== "");
  const m = /^pending=(\d+)$/.exec(lines[0] ?? "");
  if (!m) return ["任务进度: 提取失败（tasklist 输出格式异常）"];
  if (m[1] === "0") return ["任务进度: current.md 无未勾项"];
  return [
    `任务进度: ${m[1]} 项待办/未确认（current.md）`,
    ...lines.slice(1).map((l) => `  ${l}`),
  ];
}

function harnessStatus(): string {
  let baseline = "未建立（建议先 bash scripts/baseline.sh snap）";
  if (existsSync(".harness/baseline/state.tsv")) {
    const mtime = statSync(".harness/baseline/state.tsv").mtime;
    // 本地时间（toISOString 是 UTC，中国时区会差 8 小时误导）
    const pad = (n: number) => String(n).padStart(2, "0");
    const local = `${mtime.getFullYear()}-${pad(mtime.getMonth() + 1)}-${pad(mtime.getDate())} ${pad(mtime.getHours())}:${pad(mtime.getMinutes())}`;
    baseline = `${local}（${tsvCount(".harness/baseline/state.tsv")} 项检查）`;
  }
  let lastCommit = "无 git";
  try {
    lastCommit = execFileSync("git", ["log", "-1", "--format=%h %s"], {
      encoding: "utf8",
    }).trim();
  } catch {
    /* 无 git 环境 */
  }
  return [
    "=== harness status ===",
    `验证矩阵: ${tsvCount(".harness/checks.tsv")} 项检查`,
    `必选文件: ${tsvCount(".harness/required-files.txt")} 项`,
    `踩坑记忆: ${tsvCount(".harness/memory.tsv")} 条`,
    ...taskProgress(),
    `基线快照: ${baseline}`,
    `最近提交: ${lastCommit}`,
    "=== 交付判据：bash scripts/verify.sh 全绿（exit 0）===",
  ].join("\n");
}

export default function (pi: ExtensionAPI) {
  pi.on("before_agent_start", async (event) => {
    const sections = event.systemPromptOptions?.sections;
    if (sections && typeof sections === "object") {
      sections["harness-status"] = harnessStatus();
    }
  });
}
