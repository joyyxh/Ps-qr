// Workflow safety: a normal push or pull request must never create data on the staging project or publish anything.
// Workflows that create owners/orders/files or send test traffic to staging, or that delete customer files, must be
// manual-only (workflow_dispatch). The release publisher may only start from its one request file.
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const DIR = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', '..', '.github', 'workflows');
const read = (f) => readFileSync(path.join(DIR, f), 'utf8');
// the text of the top-level `on:` block (until the next top-level key), comments removed
function onBlock(text) {
  const lines = text.split('\n');
  const start = lines.findIndex((l) => /^on:\s*$/.test(l));
  assert.ok(start >= 0, 'has an on: block');
  const out = [];
  for (let i = start + 1; i < lines.length; i++) {
    if (/^\S/.test(lines[i])) break;
    out.push(lines[i].replace(/#.*$/, ''));
  }
  return out.join('\n');
}
const triggers = (text) => [...onBlock(text).matchAll(/^  ([a-z_]+):/gm)].map((m) => m[1]);

const MANUAL_ONLY = [
  'staging-owner-smoke.yml', // places a cash order on the staging QA shop per run
  'owner-auth-staging.yml', // creates staging owner accounts per run
  'rate-limit-identity-probe.yml', // sends test traffic to staging
  'cleanup-files.yml', // deletes expired customer files when its secrets are set
];

for (const f of MANUAL_ONLY) {
  test(`${f} runs only when started by hand`, () => {
    assert.deepEqual(triggers(read(f)), ['workflow_dispatch']);
  });
}

test('the release publisher can only start from its single request file', () => {
  const block = onBlock(read('apk-release.yml'));
  assert.deepEqual(triggers(read('apk-release.yml')), ['push']);
  const paths = [...block.matchAll(/^\s+- '([^']+)'/gm)].map((m) => m[1]);
  assert.deepEqual(paths, ['.github/apk-release-request.txt']);
});

test('no workflow that runs on push or pull_request calls the staging data APIs', () => {
  const callsStaging = /(rest\/v1\/rpc|auth\/v1|functions\/v1|live\/|owner-auth-live|smoke-customer|smoke-owner)/;
  for (const f of readdirSync(DIR).filter((n) => n.endsWith('.yml'))) {
    const t = read(f);
    const trig = triggers(t);
    if (!trig.includes('push') && !trig.includes('pull_request')) continue;
    if (!/nbzojqlqkrydcjtogwrb/.test(t)) continue;
    // a push-triggered workflow may mention the staging URL (build config) but must not send traffic to it
    const body = t.replace(/^\s*#.*$/gm, '');
    const lines = body.split('\n').filter((l) => callsStaging.test(l) && !/grep|echo|description/.test(l));
    assert.deepEqual(lines, [], `${f} runs on push and appears to call staging: ${lines.join(' | ')}`);
  }
});

// A browser or desktop test that submits the sign-in form sends a request to the owner-auth function, which writes a rate-limit
// counter. Such a test may run on push only if it intercepts that request (answers it locally and blocks everything else that
// would reach the hosted project); otherwise only manual-only workflows may run it.
test('sign-in tests that run on push are shielded from the hosted project', () => {
  const root = path.join(DIR, '..', '..');
  const candidates = [];
  for (const dir of ['desktop/tests', 'web/tests/browser', 'web/tests', 'admin/tests']) {
    const abs = path.join(root, dir);
    let names = [];
    try { names = readdirSync(abs); } catch { continue; }
    for (const n of names) {
      if (!/\.(cjs|mjs|js)$/.test(n)) continue;
      const text = readFileSync(path.join(abs, n), 'utf8');
      if (/#auth-form button\[type=submit\]/.test(text)) candidates.push({ n, text });
    }
  }
  assert.ok(candidates.length >= 2, 'expected to find the desktop and the staging-owner-smoke sign-in tests');
  for (const { n, text } of candidates) {
    // shielded: it intercepts every request to the hosted project (mock handler or answer-locally-and-block)
    const shielded = /\.route\(\s*\/(\^https[^,]*)?supabase/.test(text);
    if (shielded) continue;
    for (const f of readdirSync(DIR).filter((x) => x.endsWith('.yml'))) {
      if (!read(f).includes(n)) continue;
      assert.deepEqual(triggers(read(f)), ['workflow_dispatch'], `${n} sends a real sign-in to staging but ${f} can run on push`);
    }
  }
  const desktop = candidates.find((c) => c.n === 'smoke.cjs');
  assert.ok(desktop && /blockedbyclient/.test(desktop.text), 'the desktop smoke test must intercept its sign-in request');
});
