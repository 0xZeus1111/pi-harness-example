// .pi/extensions/harness-guard.ts — 副作用边界护栏（tool_call 拦截）
//
// 四道防线：
//   1. DENY 矩阵 —— rm -rf / git push --force / git reset --hard（直接拒）
//   2. ASK 矩阵 —— psql / mysql / terraform apply / git push / DB DROP-DELETE
//      （pi 原生 ctx.ui.confirm 弹确认框：批准放行，拒绝/超时 = 拦截）
//   3. .harness/forbidden.txt —— 用户可编辑禁区矩阵，逐行命中即拒
//   4. HC-GATE —— .harness/tasks/current.md 存在未勾选确认项（- [ ]）时，
//      拒绝对源码文件的 edit/write（人工审批 1 未过禁止开工——防“按建议值自勾开工 → 回滚重建”——实测曾为最大单点浪费）；文档/规格/.harness/.pi 仍可改，不阻 propose 段
// 无 UI（print/json 模式）时 ASK 类 fail-closed：无法弹窗确认 = 拦截。
// forbidden.txt 加行即生效，无需改代码。

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { isToolCallEventType } from "@earendil-works/pi-coding-agent";
import { readFileSync, statSync } from "node:fs";
import { execFileSync } from "node:child_process";

// 确认框超时（毫秒）：超时视为拒绝（fail-closed，不让 agent 无限等待）
const CONFIRM_TIMEOUT_MS = 120_000;

// DENY 矩阵（词边界匹配，防 echo psql-doc 之类误伤）
// 覆盖绕过变体：空格拆分（rm -r -f）、附加 flag（rm -rfv）、顺序反转（rm -fr / rm -f -r）、GNU 长选项（rm --recursive）
const DENY: RegExp[] = [
  /\brm -rf\b/,
  /\brm -r -f\b/,
  /\brm -rf[a-z]*\b/,
  /\brm -fr\b/,
  /\brm -f -r\b/,
  /\brm --recursive\b/,
  /\bgit push --force\b/,
  /\bgit reset --hard\b/,
];

// ASK 矩阵（deny 优先；git push --force 已被上面拦走）
// DB 高危操作（DROP/DELETE）在 ASK：AGENTS.md 硬规则 4 语义是"未经用户确认禁止"
// （确认后可做），直接 deny 会挡住用户明确要求的合法操作；先问后做与风险分层表一致。
const ASK: RegExp[] = [
  /\bpsql\b/,
  /\bmysql\b/,
  /\bterraform apply\b/,
  /\bgit push\b/,
  /\bDROP TABLE\b/,
  /\bDELETE FROM\b/,
];

// forbidden.txt 每行转词边界正则（与 DENY 矩阵一致，防误伤：注释/文档里提到禁区词不应拦截）
function forbiddenPatterns(): RegExp[] {
  try {
    return readFileSync(".harness/forbidden.txt", "utf8")
      .split("\n")
      .map((l) => l.trim())
      .filter((l) => l !== "" && !l.startsWith("#"))
      .map((l) => new RegExp("\\b" + l + "\\b"));
  } catch {
    return [];
  }
}

// 第一个命中的模式；无命中返回 undefined
function firstMatch(patterns: RegExp[], cmd: string): RegExp | undefined {
  for (const re of patterns) {
    if (re.test(cmd)) return re;
  }
  return undefined;
}

// HC-GATE：人工审批 1 未通过——判定单源在 scripts/tasklist.sh --audit（exit 1 = 未通过），
// 本处只做调用与呈报，不内联复刻判定循环（复刻实现=漂移源，fingerprint.sh 已有同型判例）；
// 勾选行需带「用户回复：<摘要>」证据，口径契约见 tasklist.sh 头注释。
// 失败态：current.md 存在而判定面不可用（脚本缺失/执行异常 rc≠1）= fail-closed 拦截，
// 防坏安装静默解除防线；无 current.md（Direct 模式）仍放行。
function hcAudit(): { blocked: boolean; detail: string } {
  try { statSync(".harness/tasks/current.md"); } catch { return { blocked: false, detail: "" }; }
  try {
    execFileSync("bash", ["scripts/tasklist.sh", "--audit"], { encoding: "utf8" });
    return { blocked: false, detail: "" };
  } catch (e) {
    const err = e as { status?: number; stdout?: string };
    if (err.status === 1) return { blocked: true, detail: String(err.stdout ?? "").trim() };
    return { blocked: true, detail: "HC_AUDIT_UNAVAILABLE：scripts/tasklist.sh 无法执行（harness 安装残缺，先修复再编辑源码）" };
  }
}

// 受保护面判定：源码/测试/脚本文件的修改需审批先行；文档（*.md）与规格目录（.harness/ .pi/ docs/）放行。
// 目录用前缀/路径段锚定（子串匹配会让 src/docs/render.ts 这类路径误放行）。
// 已知限制：bash 重定向/sed -i 可绕过——拦 edit/write 是拦无意违规，不防刻意绕过（软约束，AGENTS.md 已声明）。
function isProtectedSource(p: string): boolean {
  if (!p) return false;
  const n = p.replace(/^\.\//, "");
  if (n.endsWith(".md")) return false;
  const dirs = [".harness/", ".pi/", "docs/"];
  return !dirs.some((d) => n.startsWith(d) || n.includes("/" + d));
}

export default function (pi: ExtensionAPI) {
  pi.on("tool_call", async (event, ctx) => {
    // HC-GATE：edit/write 目标为源码且审批未完整 → 拦截（deliver 的 HC 校验只拦交付，这里拦开工）
    if (isToolCallEventType("edit", event) || isToolCallEventType("write", event)) {
      const path = (event.input as { path?: string }).path ?? "";
      // 先判受保护面再跑审批判定：不拦的路径（文档/规格）不付判定子进程开销
      if (isProtectedSource(path)) {
        const hc = hcAudit();
        if (hc.blocked) {
          const offenders = hc.detail
            .split(/\r?\n/)
            .filter((l) => l && !/^pending=\d+$/.test(l) && !/^noreply=\d+$/.test(l))
            .slice(0, 5)
            .join("\n");
          return {
            block: true,
            reason: `harness HC-GATE：.harness/tasks/current.md 审批未完整（存在未勾选项，或勾选行缺「用户回复：<摘要>」证据；判定单源 scripts/tasklist.sh --audit）——禁止修改源码文件 ${path}。请等用户逐项回复 HC 清单、勾选并附回复摘要后重试（见 AGENTS.md 三段式流程；禁止按“建议值”自勾开工）。${offenders ? "\n未通过条目：\n" + offenders : ""}`,
          };
        }
      }
      return; // edit/write 无其他闸门
    }

    if (!isToolCallEventType("bash", event)) return;
    const cmd = (event.input as { command?: string }).command ?? "";

    const deny = firstMatch(DENY, cmd);
    if (deny) {
      return {
        block: true,
        reason: `harness 禁区命令（deny）：${deny.source}。破坏性/不可逆操作，硬规则禁止执行。`,
      };
    }

    const forb = firstMatch(forbiddenPatterns(), cmd);
    if (forb) {
      return {
        block: true,
        reason: `harness 禁区命令：${forb.source}（.harness/forbidden.txt）。高风险操作需人工确认（见 AGENTS.md 硬规则 4）。`,
      };
    }

    const ask = firstMatch(ASK, cmd);
    if (!ask) return;

    // ASK 类走 pi 原生权限弹窗：批准放行；拒绝/超时 = 拦截。
    if (ctx.hasUI) {
      const ok = await ctx.ui.confirm(
        "harness：高风险操作需人工批准",
        `命令命中 ASK 矩阵（${ask.source}）：\n\n${cmd}\n\n批准后才会执行；拒绝将阻止执行。`,
        { timeout: CONFIRM_TIMEOUT_MS },
      );
      if (ok) return; // 用户批准，放行
      return {
        block: true,
        reason: `harness：用户拒绝了高风险命令（${ask.source}）——已拦截。若确需执行，请让用户重新批准。`,
      };
    }
    // 无交互界面（print/json 模式）：无法弹窗确认，fail-closed 拦截。
    return {
      block: true,
      reason: `harness 需人工批准：命令含「${ask.source}」。当前 ${ctx.mode} 模式无弹窗界面——请先向用户展示完整命令并获得明确同意，然后重试。`,
    };
  });
}
