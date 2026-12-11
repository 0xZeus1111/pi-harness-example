import { test } from "node:test";
import assert from "node:assert/strict";
import { tally, format } from "./wf.js";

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
