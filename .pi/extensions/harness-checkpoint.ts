// .pi/extensions/harness-checkpoint.ts — 回合级自动快照 + /restore 入口（T-G3）
//
// turn_end 成功后调 scripts/checkpoint.sh snap（快照机制零内联——git 快照对象与 refs 的写入全在脚本，单源防漂移）；
// snap 失败/超时 → mark-fail 记录，status/list 可见（fail-visible，不静默丢保险）。
// /restore [N]：无参列回合；带参先取脚本预览（影响面 + 快照后新建文件清单）→ ui.confirm 确认 → --yes 执行。
// 已知限制：非 git 项目 snap 报错由脚本裁决（rc1），本扩展不重复判定；恢复保守语义见 checkpoint.sh 头契约。

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import { join } from "node:path";

const SNAP_TIMEOUT_MS = 5000; // 回合末快照预算：宁下轮补拍（mark-fail），不拖慢交互
const SCRIPT = join("scripts", "checkpoint.sh");
let warnedNoScript = false; // 提醒一次性：保险层失效要说得出口，不每轮刷屏（评审 P1-2）

function cwdOf(ctx: { cwd?: string }): string {
  return ctx.cwd ?? process.cwd();
}

function rootOf(ctx: { cwd?: string }): string {
  // T-G3F④：快照产物必须锚仓库根（pi 起于子目录时 ctx.cwd 会把 revs/refs 建错位置且静默失效）；
  // 非 git 目录回退 ctx.cwd → 脚本层 rc1 报错（B4 语义不变）
  try {
    const out = execFileSync("git", ["rev-parse", "--show-toplevel"], {
      cwd: cwdOf(ctx),
      encoding: "utf8",
      timeout: 3000,
      stdio: ["ignore", "pipe", "pipe"],
    }).trim();
    if (out) return out;
  } catch {
    /* 非 git：交给脚本明确报错 */
  }
  return cwdOf(ctx);
}

function scriptDirOf(ctx: { cwd?: string }): string | null {
  // 优先 git 仓库根（模板标准布局）；工程目录≠git 根（大仓子目录）时回退 cwd——旧行为在此布局本就工作，不得回归性静默失效（评审 P1-2）
  const root = rootOf(ctx);
  if (existsSync(join(root, SCRIPT))) return root;
  const cwd = cwdOf(ctx);
  if (existsSync(join(cwd, SCRIPT))) return cwd;
  return null;
}

function run(ctx: { cwd?: string }, args: string[], timeoutMs = 20_000): string {
  const dir = scriptDirOf(ctx);
  if (!dir) throw new Error(`未找到 ${SCRIPT}（git 根与当前目录均无）：快照保险未启用`);
  return execFileSync("bash", [SCRIPT, ...args], {
    cwd: dir,
    encoding: "utf8",
    timeout: timeoutMs,
    stdio: ["ignore", "pipe", "pipe"],
  });
}

export default function (pi: ExtensionAPI) {
  pi.on("turn_end", async (event, ctx) => {
    // turnIndex 只进 label（评审 P1-1：pi 每 prompt 重置归零，索引键必须脚本自持单调序）
    try {
      run(ctx, ["snap", `prompt turn ${event.turnIndex}`], SNAP_TIMEOUT_MS);
    } catch (e) {
      if (String((e as Error)?.message ?? "").includes("未找到")) {
        if (!warnedNoScript) {
          warnedNoScript = true;
          ctx.ui?.notify?.("harness-checkpoint: 未找到 scripts/checkpoint.sh，本会话无回合快照保险（设计原理见 docs/design.md）", "warning");
        }
        return;
      }
      try {
        run(ctx, ["mark-fail", `turn ${event.turnIndex} 快照失败（超时或错误，该回合可能无保险）`]);
      } catch {
        /* 记录通道也挂了：只能留给 status 的"无记录"暴露 */
      }
    }
  });

  pi.registerCommand("restore", {
    description: "恢复工作区到回合快照：/restore 列出回合，/restore <N> 确认后回退",
    handler: async (args, ctx) => {
      const n = args.trim();
      if (n === "") {
        try {
          ctx.ui.notify(run(ctx, ["list"]), "info");
        } catch (e) {
          ctx.ui.notify(`restore 不可用：${String((e as Error)?.message ?? e).split("\n")[0]}`, "error");
        }
        return;
      }
      if (!/^\d+$/.test(n)) {
        ctx.ui.notify("用法：/restore <回合号>（/restore 查看列表）", "warning");
        return;
      }
      let preview: string;
      try {
        preview = run(ctx, ["restore", n]);
      } catch (e) {
        const msg = String((e as { stderr?: string }).stderr ?? e).trim();
        ctx.ui.notify(`restore 失败：${msg.split("\n")[0]}`, "error");
        return;
      }
      if (!ctx.hasUI) {
        ctx.ui.notify(`无界面模式不代做确认。预览如下，人工执行：bash scripts/checkpoint.sh restore ${n} --yes\n${preview}`, "info");
        return;
      }
      const ok = await ctx.ui.confirm(`恢复工作区到回合 ${n}？`, preview);
      if (!ok) {
        ctx.ui.notify("已取消（工作区未动）", "info");
        return;
      }
      try {
        ctx.ui.notify(run(ctx, ["restore", n, "--yes"]), "info");
      } catch (e) {
        ctx.ui.notify(`恢复执行失败：${String((e as { stderr?: string }).stderr ?? e).split("\n")[0]}`, "error");
      }
    },
  });
}
