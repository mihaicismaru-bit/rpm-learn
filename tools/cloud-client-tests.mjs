#!/usr/bin/env node
// Key allowlist and idle sign-out of the browser client.
import assert from 'node:assert/strict';
import { createSupabaseClient, validateCloudConfig } from '../product/cloud/supabase-client.mjs';

const supabaseUrl = 'https://example.test';
const jwt = role => 'x.' + Buffer.from(JSON.stringify({ role })).toString('base64url') + '.x';
const check = supabasePublishableKey => validateCloudConfig({ supabaseUrl, supabasePublishableKey });
check('sb_publishable_test_only'); check(jwt('anon'));
for (const key of ['sb_secret_abcdefghij', jwt('service_role'), jwt('postgres'), 'postgresql://user:password@host/db', 'sbp_0123456789abcdef'])
  assert.throws(() => check(key), { code: 'CLOUD_CONFIG_PUBLIC_KEY_REQUIRED' });

let time = 1_000_000; const saved = new Map(), calls = [];
const storage = { getItem: k => saved.get(k) ?? null, setItem: (k, v) => saved.set(k, v), removeItem: k => saved.delete(k) };
const fetchImpl = async url => {
  calls.push(new URL(url).pathname);
  const body = url.includes('/token') ? { access_token: 'a', refresh_token: 'r', expires_in: 86400 } : [];
  return { ok: true, status: 200, text: async () => JSON.stringify(body) };
};
const open = () => createSupabaseClient({ config: { supabaseUrl, supabasePublishableKey: 'sb_publishable_test_only' }, storage, fetchImpl, now: () => time });
const client = open();
await client.signIn('a', 'b');
time += 29 * 60_000; client.touch(); time += 29 * 60_000;
assert.equal(client.expireIdle(), false, 'activity keeps the session');
await client.rpc('rpm_my_context');
time += 2 * 60_000;
await assert.rejects(client.rpc('rpm_my_context'), { code: 'CLOUD_SESSION_EXPIRED' });
assert.equal(client.signedIn(), false); assert.equal(saved.size, 0); assert.ok(calls.includes('/auth/v1/logout'));
await client.signIn('a', 'b'); assert.equal(client.signedIn(), true, 'sign in again after a pause');
time += 31 * 60_000;
assert.equal(open().signedIn(), false, 'an old tab is not restored');
console.log('RPM_CLOUD_CLIENT_TESTS_PASS');
