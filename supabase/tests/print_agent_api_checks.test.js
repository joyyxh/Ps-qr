// Checks for the print-agent edge function's pure parts. They need no network and no
// Supabase project. Run with:  node --test supabase/tests/print_agent_api_checks.test.js
//
// The database behaviour is covered by supabase/tests/stage8_print_tests.sql.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';

const source = await readFile(new URL('../functions/print-agent/index.ts', import.meta.url), 'utf8');

// The browser-side and edge-side rules must agree with public.print_code_hash.
// The SQL keeps letters and digits and upper-cases them, so do the same here.
function normaliseCode(code) {
  return code.replace(/[^A-Za-z0-9]/g, '').toUpperCase();
}

test('a pairing code is compared without dashes and in capitals', () => {
  assert.equal(normaliseCode('abcd-2345'), 'ABCD2345');
  assert.equal(normaliseCode(' ab cd-23 45 '), 'ABCD2345');
  const hash = createHash('sha256').update(normaliseCode('abcd-2345'), 'utf8').digest('hex');
  assert.equal(hash.length, 64);
});

test('the edge function hashes the code with the same rule as the database', () => {
  assert.match(source, /code\.replace\(\/\[\^A-Za-z0-9\]\/g, ""\)\.toUpperCase\(\)/);
});

test('the raw token never reaches the database call', () => {
  // The rpc calls pass p_token_hash, which is computed with sha256Hex(token).
  assert.match(source, /p_token_hash: await sha256Hex\(token\)/);
  assert.match(source, /p_token_hash: tokenHash/);
  assert.doesNotMatch(source, /p_token: /);
});

test('storage paths are removed from the claim response before it reaches the agent', () => {
  assert.match(source, /const \{ storage_path: _path, \.\.\.safe \} = job;/);
});

test('database error text is never returned to the agent', () => {
  assert.match(source, /console\.error\(`print-agent: \$\{name\} failed/);
  assert.doesNotMatch(source, /message: String\(.*\)\s*\}\)/);
});

test('only the five agent actions are routed', () => {
  assert.match(source, /new Set\(\["pair", "heartbeat", "claim", "printing", "finish"\]\)/);
});

test('rate limits use the agent token and one shared pairing counter, never a caller-supplied address', () => {
  assert.match(source, /`agent:\$\{tokenHash\}`/);
  assert.match(source, /\["pair:all", 10, 600\]/);
  assert.doesNotMatch(source, /agent-ip:/);
});

// Evaluates the real limitsFor() from the source (types stripped), so the test fails if the function changes.
async function loadLimitsFor() {
  const match = source.match(/function limitsFor\(action: string, tokenHash: string \| null\): Array<\[string, number, number\]> \{[\s\S]*?\n\}\n/);
  assert.ok(match, 'limitsFor is present');
  const js = match[0]
    .replace('(action: string, tokenHash: string | null): Array<[string, number, number]>', '(action, tokenHash)');
  return new Function(`${js}; return limitsFor;`)();
}

test('spoofed and rotated forwarding headers cannot change any rate-limit key', async () => {
  const limitsFor = await loadLimitsFor();
  // limitsFor takes no request, so no header can reach it; the keys are the same however the caller rotates identity.
  const first = JSON.stringify([limitsFor('pair', null), limitsFor('claim', 'abc')]);
  for (let i = 0; i < 50; i += 1) {
    assert.equal(JSON.stringify([limitsFor('pair', null), limitsFor('claim', 'abc')]), first);
  }
  assert.equal(limitsFor.length, 2, 'limitsFor accepts only an action and a token hash');
  assert.deepEqual(limitsFor('pair', null), [['pair:all', 10, 600]]);
  assert.deepEqual(limitsFor('claim', 'abc'), [['agent:abc', 240, 60]]);
  assert.deepEqual(limitsFor('heartbeat', null), []);
});

test('the function never reads a caller-controlled address header', () => {
  const code = source.split('\n').filter((line) => !line.trim().startsWith('//')).join('\n');
  assert.doesNotMatch(code, /x-forwarded-for/i);
  assert.doesNotMatch(code, /cf-connecting-ip/i);
  assert.doesNotMatch(code, /x-real-ip/i);
  assert.doesNotMatch(code, /clientIp/);
  assert.doesNotMatch(code, /headers\.get\("(?!authorization|content-length)/);
});

test('the existing numbers are unchanged: 240 per token per minute, 10 pairings per 10 minutes', () => {
  assert.match(source, /\[`agent:\$\{tokenHash\}`, 240, 60\]/);
  assert.match(source, /\["pair:all", 10, 600\]/);
});

test('a lost or cancelled job is reported to the agent as 409 lease_lost', () => {
  assert.match(source, /lease_lost/);
  assert.match(source, /409/);
});

