import { defineConfig } from '@playwright/test';
if (!['omission','positive','retry','first'].includes(process.env.CASE)) throw new Error('Set CASE to a fixture name.');
export default defineConfig({ testMatch: 'controls.spec.mjs', workers: 1, retries: 1, forbidOnly: true });
