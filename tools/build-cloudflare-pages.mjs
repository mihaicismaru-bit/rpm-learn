#!/usr/bin/env node
// Builds the static site for Cloudflare Pages into dist/. No dependencies and no secrets.
// Copies only the browser modules that the pages import, so SQL, docs and tests are not served.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { validateCloudConfig } from '../product/cloud/supabase-client.mjs';

const root = fileURLToPath(new URL('..', import.meta.url));
const out = path.join(root, 'dist');

export function collect(entry, seen = new Set()) {
  if (seen.has(entry)) return seen;
  seen.add(entry);
  const source = fs.readFileSync(entry, 'utf8');
  for (const [, spec] of source.matchAll(/(?:^|[\s;}])(?:import|export)\s*(?:[\w*{][^'"]*?\sfrom\s*|[{*][^'"]*?from\s*)?['"](\.[^'"]+)['"]/g)) {
    collect(path.resolve(path.dirname(entry), spec), seen);
  }
  return seen;
}
export function build(env = process.env) {
  const config = { supabaseUrl: env.RPM_SUPABASE_URL ?? '', supabasePublishableKey: env.RPM_SUPABASE_PUBLISHABLE_KEY ?? '' };
  const configured = Boolean(config.supabaseUrl || config.supabasePublishableKey);
  const origin = configured ? validateCloudConfig(config).url : null;
  fs.rmSync(out, { recursive: true, force: true });
  const files = collect(path.join(root, 'product/cloud/cloud-app.mjs'));
  collect(path.join(root, 'product/app.mjs'), files);
  for (const page of ['product/index.html', 'product/cloud/index.html', 'product/cloud/cloud.css']) files.add(path.join(root, page));
  for (const file of files) {
    const relative = path.relative(root, file);
    if (relative.startsWith('..')) throw new Error('RPM_BUILD_PATH_ESCAPE:' + relative);
    fs.mkdirSync(path.dirname(path.join(out, relative)), { recursive: true });
    fs.copyFileSync(file, path.join(out, relative));
  }
  if (configured) fs.writeFileSync(path.join(out, 'product/cloud/config.json'), JSON.stringify(config) + '\n');
  const shared = ['  X-Content-Type-Options: nosniff', '  X-Frame-Options: DENY', '  Referrer-Policy: no-referrer',
    '  Permissions-Policy: camera=(), microphone=(), geolocation=()', '  X-Robots-Tag: noindex'];
  const csp = (style, connect) => `  Content-Security-Policy: default-src 'none'; script-src 'self'; img-src data:; style-src ${style}; connect-src ${connect}; base-uri 'none'; form-action 'self'; frame-ancestors 'none'`;
  fs.writeFileSync(path.join(out, '_headers'), ['/*', ...shared, '',
    '/product/', csp("'self' 'unsafe-inline'", "'self'"), '',
    '/product/cloud/*', csp("'self'", ["'self'", origin].filter(Boolean).join(' ')), ''].join('\n'));
  fs.writeFileSync(path.join(out, '_redirects'), '/ /product/cloud/ 302\n');
  return { files: files.size, configured };
}
if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const result = build();
  console.log(`RPM_PAGES_BUILD_PASS files=${result.files} supabase=${result.configured ? 'configured' : 'NOT_CONFIGURED'}`);
}
