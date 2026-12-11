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

export function format(freq) {
  return [...freq.entries()]
    .sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))
    .map(([w, c]) => `${c}\t${w}`)
    .join("\n");
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const src = process.argv[2] ? readFileSync(process.argv[2], "utf8") : readFileSync(0, "utf8");
  console.log(format(tally(src)));
}
