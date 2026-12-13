// .pi/extensions/harness-stop.ts — 停下前自动校验（时序级兜底：防"忘了跑验证/虚报完成"）
//
// agent_before_settle 是 final actionable boundary——
//   1. 工作区有未提交变更 且 verify.sh 非全绿 → 注入"不要声称完成"警告
//   2. .harness/tasks/current.md 有待人工项 → 注入提醒
//      （判定复用 scripts/tasklist.sh——单一实现：与 harness-status 同源码，
//       与 guard/deliver 同口径；内联解析会是第四处实现=漂移源，同 fingerprint.sh 教训）
// 返回 custom_message（进 LLM 上下文）+ continue: true 请求一轮续跑，模型据此继续修复而非虚报完成。
//
// 警告分两类，续跑策略不同：
//   - 模型可修（verify 未绿）→ continue 续跑，MAX_REMINDERS 防死循环烧 token；
//   - 需人工（确认项未勾选）→ **只提醒一次、不续跑**——模型无法勾选，续跑只会重复摆清单。
// 超限（verify 长期不绿）只注入警告不再 continue（模块级计数器，/reload 重置）。
// verify 全绿或工作区干净时不打扰，自然收敛。
//
// VERIFY-CACHE（提速机制，避免同一变更集重复全量验证）：
//   工作区内容指纹单一实现 = scripts/fingerprint.sh（deliver/verify/harness-stop 同调此脚本，
//   双实现靠人肉纪律对齐 = 漂移源）。缓存文件 v2 格式（fp/head/at）的解析与写入单源
//   = scripts/verify-cache.sh（内联解析是第二实现=漂移源，同 tasklist 教训；旧格式存量
//   一律视为无缓存——升级后首次全量重跑即覆写 v2，用户裁决保持格式干净）。绿判定：deliver/上次 verify 全绿写 .harness/verify-cache
//   （工作区指纹），settle 时指纹命中 = 字节未变且上次全绿 → 跳过重复全量（教训：同一套
//   测试一下午跑 3 遍）。红判定：FAIL 按同一指纹另缓存结论 + TTL（字节未变时红是确定性的，
//   重跑只得同样的红，还触发 continue 循环反复付全价——治"红相每轮 settle 分钟级全量"；
//   行为仍 fail-closed：复用红结论注入警告，不制造假绿）。超时 = 结果未知，不缓存且作废旧缓存。
//   前提：verify 只依赖 git 可见文件；若某闸门读 gitignored 产物（state/*.json），
//   先重新生成（生成使指纹变→缓存自然失效），否则该项目不适用本缓存。
//
// 性能修复（"对话结束卡顿"根因处理——若本文件被回退为同步 execFileSync 会重新冻住会话）：
//   execFileSync → async execFile + 超时：同步跑全量 verify 阻塞扩展宿主事件循环（TUI 假死），
//   且构建工具链锁被并发会话持有时可能无限等待。超时按"未确认全绿"处理（fail-closed）。
//   inflight 去重：本会话内同一 verify 不并发跑两份。

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { execFile, execFileSync } from "node:child_process";
import { promisify } from "node:util";
import { createHash } from "node:crypto";
import { readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";

const execFileAsync = promisify(execFile);

// 绿缓存：判定/写入均委托 scripts/verify-cache.sh（模板契约文件，deliver 全绿同写此脚本——格式单源互认）
// 红缓存：独立文件不污染绿指纹契约；tmpdir 共享给并发会话（互抢构建锁的根因之一）
const FAIL_FILE = join(
  tmpdir(),
  `pi-harness-stop-fail-${createHash("md5").update(process.cwd()).digest("hex").slice(0, 12)}.json`,
);
const FAIL_TTL_MS = 5 * 60 * 1000; // 上限护栏：即便指纹全漏，5 分钟后红结论必重验（瞬态失败兜底）

const VERIFY_TIMEOUT_MS = 20 * 60 * 1000; // 冷缓存全量构建上限；超时=fail-closed 视为未绿
const VERIFY_MAX_BUFFER = 8 * 1024 * 1024;

const MAX_REMINDERS = 3;
let reminders = 0;
let human_warned = false; // 会话内：需人工项只提醒一次，不再重复打扰
let inflight: Promise<"pass" | "fail" | "timeout"> | null = null;

// 工作区内容指纹：委托 scripts/fingerprint.sh（非 git 仓库/算不出 → null → 不走缓存，老实跑全量）
function worktreeFingerprint(): string | null {
  try {
    const fp = execFileSync("bash", ["scripts/fingerprint.sh"], { encoding: "utf8" }).trim();
    return /^[0-9a-f]{64}$/.test(fp) ? fp : null;
  } catch {
    return null;
  }
}

function greenCacheValid(fp: string | null): boolean {
  if (!fp) return false;
  try {
    execFileSync("bash", ["scripts/verify-cache.sh", "match", fp], { encoding: "utf8" });
    return true;
  } catch {
    return false;
  }
}

function greenCacheStore(fp: string | null): void {
  if (!fp) return;
  try {
    execFileSync("bash", ["scripts/verify-cache.sh", "write", fp]);
    rmSync(FAIL_FILE, { force: true }); // 转绿即清红缓存，不留双结论
  } catch {
    /* 写不了就算了，下次多跑一次全量 */
  }
}

function failCacheValid(fp: string | null): boolean {
  if (!fp) return false;
  try {
    const c = JSON.parse(readFileSync(FAIL_FILE, "utf8")) as { fp: string; untilMs: number };
    return c.fp === fp && Date.now() < c.untilMs;
  } catch {
    return false;
  }
}

function failCacheStore(fp: string | null): void {
  if (!fp) return;
  try {
    writeFileSync(FAIL_FILE, JSON.stringify({ fp, untilMs: Date.now() + FAIL_TTL_MS }));
  } catch {
    /* 缓存写失败只影响提速，不影响正确性 */
  }
}

async function runVerify(): Promise<"pass" | "fail" | "timeout"> {
  try {
    await execFileAsync("bash", ["scripts/verify.sh", "--quiet"], {
      timeout: VERIFY_TIMEOUT_MS,
      maxBuffer: VERIFY_MAX_BUFFER,
    });
    return "pass";
  } catch (err) {
    const e = err as { killed?: boolean; code?: unknown };
    return e.killed || typeof e.code !== "number" ? "timeout" : "fail";
  }
}

export default function (pi: ExtensionAPI) {
  pi.on("agent_before_settle", async (event) => {
    let status = "";
    try {
      status = execFileSync("git", ["status", "--porcelain"], { encoding: "utf8" });
    } catch {
      return; // 无 git 环境不打扰
    }
    if (status.trim() === "") return; // 工作区干净，无变更不打扰

    let verify_unclean = false; // 模型可修（续跑）
    let human_pending = false; // 需人工（只提醒）

    // verify 硬判（--quiet 静默；非零退出 = 未全绿）。缓存序：绿指纹命中 → 跳过；
    // 红指纹命中（TTL 内）→ 复用红结论零重跑；否则 async 跑，超时视为未绿不入缓存。
    const fp = worktreeFingerprint();
    if (greenCacheValid(fp)) {
      // 上轮已确认全绿且字节未变
    } else if (failCacheValid(fp)) {
      verify_unclean = true;
    } else {
      if (fp === null) rmSync(FAIL_FILE, { force: true }); // 指纹不可算（非常态）：不作废旧结论但强制重跑
      if (!inflight) inflight = runVerify().finally(() => (inflight = null));
      const verdict = await inflight;
      if (verdict === "pass") greenCacheStore(fp);
      else if (verdict === "fail") failCacheStore(fp);
      else {
        // 超时=未知：清红缓存避免误复用，本轮 fail-closed 警告
        try {
          rmSync(FAIL_FILE, { force: true });
        } catch {
          /* ignore */
        }
      }
      verify_unclean = verdict !== "pass";
    }

    // HC 待人工判定复用 tasklist.sh 单一实现（不用内联解析，防漂移源复活）；
    // 毫秒级同步调用同 fingerprint 先例（异步化教训只针对分钟级全量 verify）。
    try {
      const tl = execFileSync("bash", ["scripts/tasklist.sh"], { encoding: "utf8" });
      const m = tl.match(/^pending=(\d+)/m);
      human_pending = !!m && Number(m[1]) > 0;
    } catch {
      /* 跑不起来视为无待人工（提醒侧不误报；闸门侧 deliver 硬判兑底） */
    }

    // 需人工项已提醒过且 verify 绿 → 不再打扰（等人工，不重复刷屏）
    if (!verify_unclean && (!human_pending || human_warned)) return;

    const warnings: string[] = [];
    if (verify_unclean) {
      warnings.push(
        "⚠️ harness 验证未全绿：不要声称任务完成。请先运行 bash scripts/verify.sh 查看失败闸门并修复，或按 AGENTS.md 交付格式明确列出『未能完成验证』项（命令/原因/已尝试补救）。",
      );
    }
    if (human_pending && !human_warned) {
      warnings.push(
        "⚠️ 待人工确认：.harness/tasks/current.md 存在未勾选的确认项——交付前需与用户确认并勾选。",
      );
    }
    const content = warnings.join("\n");

    // 仅需人工：提醒一次、不续跑（模型无法勾选，续跑无意义；human_warned 防重复打扰）
    if (!verify_unclean) {
      human_warned = true;
      return {
        entries: [
          ...(event.entries ?? []),
          {
            type: "custom_message" as const,
            customType: "harness-stop-warning",
            content,
            display: false,
          },
        ],
      };
    }

    // verify 未绿（模型可修）→ 续跑，防死循环上限保护
    if (reminders >= MAX_REMINDERS) {
      return {
        entries: [
          ...(event.entries ?? []),
          {
            type: "custom_message" as const,
            customType: "harness-stop-warning",
            content: content + "\n（自动续跑已达上限，本轮不再继续——请人工介入。）",
            display: false,
          },
        ],
      };
    }
    reminders++;
    return {
      entries: [
        ...(event.entries ?? []),
        {
          type: "custom_message" as const,
          customType: "harness-stop-warning",
          content,
          display: false,
        },
      ],
      continue: true,
    };
  });
}
