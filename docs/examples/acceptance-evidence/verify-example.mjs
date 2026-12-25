import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const file = (name) => fileURLToPath(new URL(name, import.meta.url));
for (const [report, label, code, verdicts] of [
  ['omission', 'label', 1, ['met', 'untested']],
  ['positive', 'label', 0, ['met', 'met']],
  ['retry', 'color', 1, ['flaky']],
  ['first', 'color', 0, ['met']],
  ['failed-control', 'color', 1, ['failed']],
  ['not-present', 'color', 2, null],
]) {
  const result = spawnSync(process.execPath, [file('check.mjs'),
    file('fixtures/' + label + '.criteria.json'), file('fixtures/' + report + '.ctrf.json')],
    { encoding: 'utf8' });
  assert.equal(result.status, code, result.stderr);
  const output = JSON.parse(result.stdout);
  assert.equal(output.ok, code === 0);
  if (verdicts) assert.deepEqual(output.criteria.map(c => c.verdict), verdicts);
  else assert.match(output.error, /file not found/);
  console.log(report + ': ' + code);
}
const observed = JSON.parse(readFileSync(file('fixtures/observed-native.json'), 'utf8'));
const retry = observed.find(item => item.case === 'retry');
assert.equal(retry.runnerExit, 0);
assert.deepEqual(retry.native[0].attempts.map(a => a.status), ['failed', 'passed']);
const first = observed.find(item => item.case === 'first');
assert.equal(first.runnerExit, 0);
assert.deepEqual(first.native[0].attempts.map(a => a.status), ['passed']);
