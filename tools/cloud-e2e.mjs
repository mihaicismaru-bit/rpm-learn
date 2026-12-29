#!/usr/bin/env node
// TEST ONLY. Full path in a real Chromium: learner -> teacher -> learner -> teacher -> employer.
// The local gateway stands in for Supabase Auth and PostgREST and runs the real SQL functions on
// PostgreSQL as the `authenticated` role. It does not prove how a hosted Supabase project behaves.
// Needs PG* variables for a database prepared with infra/supabase/tests_000_auth_shim.sql, 001, 003, 004, 005 and 010.
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { execFile, spawn } from 'node:child_process';
import { setTimeout as sleep } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { build } from './build-cloudflare-pages.mjs';

const WEB = 18770, API = 18771, CDP = 18772;
const dist = fileURLToPath(new URL('../dist/', import.meta.url));
const PASSWORD = crypto.randomUUID();
const users = { 'cursant@rpm-demo.test': 1, 'profesor@rpm-demo.test': 2, 'angajator@rpm-demo.test': 3 };
const SIGNATURES = {
  rpm_my_context: [], rpm_teacher_learners: ['p_tenant'], rpm_employer_learners: ['p_tenant'],
  rpm_lesson_state: ['p_tenant', 'p_enrollment', 'p_lesson', 'p_version'],
  rpm_append_event: ['p_tenant', 'p_enrollment', 'p_record'], rpm_append_review: ['p_tenant', 'p_enrollment', 'p_record'],
  rpm_append_validation: ['p_tenant', 'p_enrollment', 'p_record'], rpm_publish_summary: ['p_tenant', 'p_enrollment', 'p_lesson', 'p_version']
};
const tokens = new Map();
let refreshes = 0;

function callSql(name, args, subject) {
  const names = SIGNATURES[name];
  if (!names || Object.keys(args).sort().join() !== [...names].sort().join()) return Promise.resolve([404, { message: 'NO_FUNCTION' }]);
  const vars = ['-v', 'claims=' + JSON.stringify({ sub: subject })];
  names.forEach(n => vars.push('-v', `${n}=${args[n]}`));
  const sql = `SET ROLE authenticated; SELECT set_config('request.jwt.claims', :'claims', false) \\g /dev/null\nSELECT to_json(public.${name}(${names.map(n => `${n} => :'${n}'`).join(', ')}));\n`;
  return new Promise(resolve => {
    const child = execFile('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose', ...vars], { maxBuffer: 1e8 }, (error, stdout, stderr) => {
      if (!error) return resolve([200, JSON.parse(stdout)]);
      const [, state, message] = stderr.match(/ERROR:\s+(\w{5}): (.*)/) ?? [null, 'XX000', stderr];
      resolve([state === '42501' ? 403 : 400, { code: state, message }]);
    });
    child.stdin.end(sql);
  });
}
const api = http.createServer(async (req, res) => {
  const reply = (status, body) => { res.writeHead(status, { 'Content-Type': 'application/json', 'Access-Control-Allow-Origin': `http://127.0.0.1:${WEB}`, 'Access-Control-Allow-Headers': 'apikey,authorization,content-type' }); res.end(body === null ? '' : JSON.stringify(body)); };
  if (req.method === 'OPTIONS') return reply(204, null);
  let raw = ''; for await (const chunk of req) raw += chunk;
  const body = raw ? JSON.parse(raw) : {};
  const issue = subject => {
    const access = crypto.randomUUID(), refresh = crypto.randomUUID();
    tokens.set(access, subject); tokens.set(refresh, subject);
    return reply(200, { access_token: access, refresh_token: refresh, expires_in: 3600 });
  };
  if (req.url.startsWith('/auth/v1/token?grant_type=password')) {
    const n = users[body.email];
    return n && body.password === PASSWORD ? issue(`a1000000-0000-4000-8000-00000000000${n}`) : reply(400, { error_code: 'invalid_credentials' });
  }
  if (req.url.startsWith('/auth/v1/token?grant_type=refresh_token')) {
    const subject = tokens.get(body.refresh_token);
    refreshes++; tokens.delete(body.refresh_token);
    return subject ? issue(subject) : reply(400, { error_code: 'refresh_token_not_found' });
  }
  const token = (req.headers.authorization ?? '').replace('Bearer ', '');
  if (req.url.startsWith('/auth/v1/logout')) { tokens.delete(token); return reply(204, null); }
  if (!tokens.has(token)) return reply(401, { message: 'JWT invalid' });
  return reply(...await callSql(req.url.replace('/rest/v1/rpc/', ''), body, tokens.get(token)));
});
// Serves dist/ with the generated _headers rules, so the CSP is tested as well.
function headerRules() {
  const rules = []; let current;
  for (const line of fs.readFileSync(dist + '_headers', 'utf8').split('\n')) {
    if (line.startsWith('/')) rules.push(current = { pattern: line, headers: [] });
    else if (line.trim()) { const i = line.indexOf(':'); current.headers.push([line.slice(0, i).trim(), line.slice(i + 1).trim()]); }
  }
  return rules;
}
const TYPES = { '.html': 'text/html; charset=utf-8', '.mjs': 'text/javascript', '.css': 'text/css', '.json': 'application/json' };
function webServer() {
  const rules = headerRules();
  return http.createServer((req, res) => {
    const url = new URL(req.url, 'http://x').pathname;
    if (url === '/') { res.writeHead(302, { Location: '/product/cloud/' }); return res.end(); }
    const file = path.join(dist, url.endsWith('/') ? url + 'index.html' : url);
    if (!file.startsWith(dist) || !fs.existsSync(file)) { res.writeHead(404); return res.end(); }
    for (const rule of rules) if (rule.pattern.endsWith('*') ? url.startsWith(rule.pattern.slice(0, -1)) : url === rule.pattern) rule.headers.forEach(h => res.setHeader(...h));
    res.writeHead(200, { 'Content-Type': TYPES[path.extname(file)] ?? 'application/octet-stream' }); res.end(fs.readFileSync(file));
  });
}
async function poll(task, label, limit = 150) {
  let last;
  for (let i = 0; i < limit; i++) { try { last = await task(); if (last) return last; } catch (e) { last = e.message; } await sleep(100); }
  throw new Error(`E2E_TIMEOUT ${label}: ${last}`);
}

build({ RPM_SUPABASE_URL: `http://127.0.0.1:${API}`, RPM_SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_test_only' });
const web = webServer().listen(WEB, '127.0.0.1'); api.listen(API, '127.0.0.1');
const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'rpm-cloud-e2e-'));
const chromePath = [process.env.RPM_CHROME, '/usr/bin/google-chrome', '/usr/bin/chromium'].find(p => p && fs.existsSync(p));
if (!chromePath) throw new Error('E2E_CHROME_MISSING');
const chrome = spawn(chromePath, ['--headless=new', '--no-sandbox', '--disable-gpu', '--disable-dev-shm-usage', '--no-first-run',
  '--window-size=420,860', `--remote-debugging-port=${CDP}`, '--remote-allow-origins=*', `--user-data-dir=${profile}`, 'about:blank'], { stdio: 'ignore' });
let socket;
try {
  const target = await poll(async () => (await (await fetch(`http://127.0.0.1:${CDP}/json`)).json()).find(t => t.type === 'page'), 'chrome', 300);
  socket = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });
  let id = 0; const pending = new Map(), problems = [];
  socket.onmessage = ({ data }) => {
    const m = JSON.parse(data);
    if (m.method === 'Runtime.exceptionThrown') problems.push(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text);
    if (m.method === 'Log.entryAdded' && /Content Security Policy/.test(m.params.entry.text)) problems.push(m.params.entry.text);
    if (pending.has(m.id)) { const p = pending.get(m.id); pending.delete(m.id); m.error ? p.reject(new Error(m.error.message)) : p.resolve(m.result); }
  };
  const call = (method, params = {}) => new Promise((resolve, reject) => { pending.set(++id, { resolve, reject }); socket.send(JSON.stringify({ id, method, params })); });
  await call('Page.enable'); await call('Runtime.enable'); await call('Log.enable');
  const js = async expression => {
    const r = await call('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text);
    return r.result.value;
  };
  const text = () => js("document.querySelector('main').innerText");
  const see = wanted => poll(async () => { const t = await text(); return t.includes(wanted) || Promise.reject(new Error(t.slice(0, 400))); }, 'text ' + wanted);
  const click = async (selector, contains = '') => poll(() => js(`(()=>{const n=[...document.querySelectorAll(${JSON.stringify(selector)})].find(b=>b.innerText.includes(${JSON.stringify(contains)})&&!b.disabled&&b.offsetParent);if(!n)return false;n.click();return true})()`), `click ${selector} ${contains}`);
  const shot = async name => { if (process.env.RPM_SHOTS) fs.writeFileSync(path.join(process.env.RPM_SHOTS, name + '.png'), Buffer.from((await call('Page.captureScreenshot', { captureBeyondViewport: true })).data, 'base64')); };
  const login = async (email, password = PASSWORD) => {
    await see('Autentificare');
    await js(`document.querySelector('[name=email]').value=${JSON.stringify(email)};document.querySelector('[name=password]').value=${JSON.stringify(password)}`);
    await click('#login button');
  };
  const logout = () => click('#out');

  await call('Page.navigate', { url: `http://127.0.0.1:${WEB}/` });
  await login('cursant@rpm-demo.test', 'wrong'); await see('Emailul sau parola nu sunt corecte.'); await shot('0-login');
  await login('cursant@rpm-demo.test'); await see('Ascultă și alege sensul.'); await shot('1-cursant');
  await click('.answer', 'Am terminat.'); await see('Mai încearcă.'); await see('0 din 8');
  await sleep(1200);
  await click('.answer', 'Nu înțeleg.'); await see('1 din 8');
  // A reload, with an access token that the server no longer accepts.
  await js(`(()=>{const k='rpm-cloud-session-v1',s=JSON.parse(sessionStorage[k]);s.access='expired';sessionStorage[k]=JSON.stringify(s)})()`);
  await call('Page.reload'); await see('1 din 8'); assert.ok(refreshes >= 1, 'token refresh');
  await click('.answer', 'Mai încet, vă rog.'); await see('2 din 8');
  for (const word of ['MAI', 'ÎNCET', 'VĂ', 'ROG']) await click('.token', word);
  await click('#order'); await see('3 din 8');
  await click('.answer', 'Vreau să aud din nou.'); await see('4 din 8');
  await click('.answer', 'Unde scriu?'); await see('5 din 8');
  await click('#speak'); await see('Profesorul verifică exercițiul'); await logout();

  await login('profesor@rpm-demo.test'); await click('.learner', 'Cursant 01'); await see('De verificat'); await shot('2-profesor');
  await click('.review', 'Acceptat'); await see('6/8'); await logout();

  await login('angajator@rpm-demo.test'); await see('Cursant 01'); await see('75%'); await shot('3-angajator');
  assert.ok(!/Nu înțeleg|vorbire|cursant@/.test(await text()), 'employer privacy'); await logout();

  await login('cursant@rpm-demo.test'); await click('.answer', 'Este corect?'); await see('Checkpoint');
  await click('#checkpoint'); await see('Alegeți câte un răspuns');
  await js("[['cp0','Nu înțeleg.'],['cp1','Repetați, vă rog.'],['cp2','Am terminat.']].forEach(([n,v])=>[...document.getElementsByName(n)].find(x=>x.value===v).click())");
  await click('#checkpoint'); await click('#complete'); await see('Lecția este terminată'); await logout();

  await login('profesor@rpm-demo.test'); await click('.learner', 'Cursant 01'); await click('#final'); await see('validată de profesor'); await logout();
  await login('angajator@rpm-demo.test'); await see('100%'); await see('Da'); await see('Conformitatea legală nu este stabilită'); await shot('4-angajator-final');
  assert.deepEqual(problems, []);
  console.log('RPM_CLOUD_E2E_PASS login token-refresh learner teacher-review employer-privacy completion final-validation csp');
} finally {
  socket?.close(); chrome.kill('SIGKILL'); web.close(); api.close(); web.closeAllConnections(); api.closeAllConnections();
  await sleep(300); fs.rmSync(profile, { recursive: true, force: true, maxRetries: 5 });
}
