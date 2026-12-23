import { readFileSync, statSync } from 'node:fs';

const idPattern = /^[0-9]+\.[a-z][a-z0-9-]*$/;
const tagPattern = /\[okproof:([0-9]+\.[a-z][a-z0-9-]*)\]/g;
const statuses = new Set(['passed', 'failed', 'skipped']);

function readJson(path) {
  if (!path) throw new Error('Both a criteria file and a report file are required.');
  const info = statSync(path);
  if (!info.isFile() || info.size > 1024 * 1024) throw new Error('Expected a regular fixture JSON file no larger than 1 MiB.');
  return JSON.parse(readFileSync(path, 'utf8'));
}

export function evaluate(input, report) {
  const { criteria } = input ?? {};
  const tests = report?.results?.tests;
  if (!Array.isArray(criteria) || !criteria.length || !Array.isArray(tests)) {
    throw new Error('Expected nonempty criteria and a normalized CTRF tests array.');
  }
  const claims = new Map();
  for (const item of criteria) {
    const { id, text, requiredLevel } = item ?? {};
    if (typeof id !== 'string' || !idPattern.test(id) || claims.has(id) ||
        typeof text !== 'string' || !text.trim() || requiredLevel !== 2 ||
        Object.keys(item).length !== 3) {
      throw new Error('Each fixture criterion needs a unique stable ID, text, and requiredLevel 2 only.');
    }
    claims.set(id, []);
  }
  for (const test of tests) {
    if (typeof test?.name !== 'string' || !statuses.has(test?.status) ||
        (test.flaky !== undefined && typeof test.flaky !== 'boolean')) {
      throw new Error('Unexpected test record; expected normalized CTRF fields.');
    }
    const assertions = test.extra?.assertions;
    if (assertions !== undefined && (!Number.isSafeInteger(assertions) || assertions < 0)) {
      throw new Error('Assertion count, when supplied, must be a nonnegative integer.');
    }
    for (const [, id] of test.name.matchAll(tagPattern)) claims.get(id)?.push(test);
  }
  const result = criteria.map(({ id, text, requiredLevel }) => {
    const evidence = claims.get(id);
    let verdict = 'untested', level = 0;
    if (evidence.some(test => test.status === 'failed')) verdict = 'failed';
    else if (evidence.some(test => test.flaky)) verdict = 'flaky';
    else if (evidence.some(test => test.status === 'skipped')) verdict = 'skipped';
    else if (evidence.length) {
      const sufficient = evidence.every(test => test.extra?.assertions > 0);
      verdict = sufficient ? 'met' : 'unproven';
      level = sufficient ? 2 : 1;
    }
    return { id, text, requiredLevel, verdict, level };
  });
  return { ok: result.every(c => c.verdict === 'met'), criteria: result };
}

try {
  const [input, report] = process.argv.slice(2);
  const decision = evaluate(readJson(input), readJson(report));
  console.log(JSON.stringify(decision));
  process.exitCode = decision.ok ? 0 : 1;
} catch (error) {
  console.log(JSON.stringify({ ok: false, error: 'Cannot evaluate fixture input: ' + (error.code === 'ENOENT' ? 'file not found' : error.message) }));
  process.exitCode = 2;
}
