#!/usr/bin/env node
// wf —— word frequency CLI：读 stdin 或文件，按词频降序输出 "count word"
// 词 = 连续字母/数字（大小写归一）；其他字符视为分隔符。
import { readFileSync } from "node:fs";

export function tally(text) {
  const words = text.toLowerCase().match(/[a-z0-9]+/gu) ?? [];
  const freq = new Map();
  for (const w of words) freq.set(w, (freq.get(w) ?? 0) + 1);
  return freq;
}

// opts.min：先丢掉次数 < min 的噪音词；opts.top：再只留前 top 行（先过滤后取前 N）
export function format(freq, opts = {}) {
  let rows = [...freq.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]));
  if (opts.min !== undefined) rows = rows.filter(([, c]) => c >= opts.min);
  if (opts.top !== undefined) rows = rows.slice(0, opts.top);
  return rows.map(([w, c]) => `${c}\t${w}`).join("\n");
}

// 解析 --top N / --min C 与位置参数（文件）。非法值不静默按默认处理：
// 收集可读错误交给 main 报 stderr + 非零退出（未知选项/缺值/重复给值同路径）。
export function parseArgs(argv) {
  const opts = {};
  let file;
  const errors = [];
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--top" || a === "--min") {
      const key = a.slice(2);
      const v = argv[++i];
      if (!/^[1-9][0-9]*$/.test(v ?? "")) {
        errors.push(`${a} 需要正整数，收到：${JSON.stringify(v ?? "")}`);
      } else if (opts[key] !== undefined) {
        errors.push(`${a} 重复给出（${opts[key]} 与 ${v}）`);
      } else {
        opts[key] = Number(v);
      }
    } else if (a.startsWith("--")) {
      errors.push(`未知选项：${a}`);
    } else if (file !== undefined) {
      errors.push(`多余的位置参数：${a}`);
    } else {
      file = a;
    }
  }
  return { opts, file, errors };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const { opts, file, errors } = parseArgs(process.argv.slice(2));
  if (errors.length) {
    console.error(`用法：wf [--top N] [--min C] [文件]\n${errors.join("\n")}`);
    process.exit(2);
  }
  const src = file ? readFileSync(file, "utf8") : readFileSync(0, "utf8");
  console.log(format(tally(src), opts));
}
