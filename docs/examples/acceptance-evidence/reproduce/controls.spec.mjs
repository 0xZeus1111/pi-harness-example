import { expect, test } from '@playwright/test';
const mode = process.env.CASE;
const token = (kind) => ({shape: 'circle', marker: 'dot', color: 'blue'})[kind];
if (mode === 'omission' || mode === 'positive') {
  test('shape is circle [okproof:92.shape]', () => expect(token('shape')).toBe('circle'));
  if (mode === 'positive') {
    test('marker is dot [okproof:92.marker]', () => expect(token('marker')).toBe('dot'));
  }
} else {
  test('color is blue [okproof:91.color]', ({}, info) => {
    const color = mode === 'retry' && info.retry === 0 ? 'amber' : token('color');
    expect(color).toBe('blue');
  });
}
