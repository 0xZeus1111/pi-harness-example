import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { writeFileSync, unlinkSync } from "node:fs";
import { tally, format, parseArgs } from "./wf.js";

test("tally: 大小写归一，非字母数字为分隔符", () => {
  const f = tally("Hello, hello World! hello");
  assert.equal(f.get("hello"), 3);
  assert.equal(f.get("world"), 1);
});
test("format: 按频次降序，同频按字典序", () => {
  assert.equal(format(tally("b a x")), "1\ta\n1\tb\n1\tx");
});
test("format: 空输入输出空串", () => {
  assert.equal(format(tally("...")), "");
});

// ── --top / --min 输出过滤（只看高频词）──

test("format: top 只留频次最高的 N 行，不足 N 全量", () => {
  const f = tally("a a a b b c");
  assert.equal(format(f, { top: 2 }), "3\ta\n2\tb");
  assert.equal(format(f, { top: 99 }), "3\ta\n2\tb\n1\tc");
});
test("format: min 丢掉出现次数少于 C 的噪音词", () => {
  const f = tally("a a b");
  assert.equal(format(f, { min: 2 }), "2\ta");
});
test("format: min+top 组合，先过滤后取前 N", () => {
  const f = tally("a a a b b c c c d"); // a:3 c:3 b:2 d:1
  assert.equal(format(f, { min: 2, top: 2 }), "3\ta\n3\tc");
});
test("format: 无选项输出与基线行为逐字节一致（回归红线）", () => {
  const f = tally("b a x a");
  assert.equal(format(f, {}), format(f));
});
test("parseArgs: 合法值正常解析；非法值报错并携带可读信息", () => {
  assert.deepEqual(parseArgs(["--top", "3", "--min", "2", "f.txt"]), {
    opts: { top: 3, min: 2 }, file: "f.txt", errors: [],
  });
  for (const bad of ["0", "-1", "1.5", "abc", ""]) {
    const r = parseArgs(["--top", bad]);
    assert.ok(r.errors.length > 0, `--top ${JSON.stringify(bad)} 应报错`);
    assert.match(r.errors[0], /--top/);
  }
  assert.ok(parseArgs(["--top"]).errors.length > 0); // 缺参数值
  assert.ok(parseArgs(["--top", "3", "--top", "2"]).errors.length > 0); // 重复给值
  assert.ok(parseArgs(["--bogus"]).errors.length > 0); // 未知选项
  assert.deepEqual(parseArgs([]), { opts: {}, file: undefined, errors: [] }); // 无参数：保持 stdin 行为
});

// ── 进程级：钉用户真正看得见的 stdout / stderr / 退出码 ──

const FIX = ".tmp-wf-fixture.txt";
writeFileSync(FIX, "a a a b b c\n");
const run = (args) =>
  execFileSync("node", ["wf.js", ...args, FIX], { encoding: "utf8" });

test("进程级：--top 2 真实执行，stdout 恰为 2 行头部词", () => {
  const out = run(["--top", "2"]);
  assert.equal(out.trimEnd(), "3\ta\n2\tb");
  assert.equal(out.trim().split("\n").length, 2);
});
test("进程级：非法参数 stderr + 非零退出；无参数输出与基线一致", () => {
  let err;
  try {
    run(["--top", "0"]);
  } catch (e) {
    err = e;
  }
  assert.ok(err, "非法值应非零退出");
  assert.notEqual(err.status, 0);
  assert.match(err.stderr, /--top/);
  assert.equal(run([]).trimEnd(), "3\ta\n2\tb\n1\tc"); // 回归红线
  unlinkSync(FIX);
});
