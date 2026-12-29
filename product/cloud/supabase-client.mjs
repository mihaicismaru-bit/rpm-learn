// Dependency-free Supabase client: password sign-in, session refresh and RPC calls only.
// The publishable key is public by design. All authority sits in the database functions.
export class CloudError extends Error {
  constructor(code, status = 0) { super(code); this.name = 'CloudError'; this.code = code; this.status = status; }
}
const SESSION_KEY = 'rpm-cloud-session-v1';
const IDLE_LIMIT_MS = 30 * 60_000;

export function validateCloudConfig(config) {
  let url;
  try { url = new URL(config?.supabaseUrl); } catch { throw new CloudError('CLOUD_CONFIG_MISSING'); }
  const local = ['127.0.0.1', 'localhost'].includes(url.hostname);
  if (url.protocol !== 'https:' && !(local && url.protocol === 'http:')) throw new CloudError('CLOUD_CONFIG_INSECURE_URL');
  const key = config.supabasePublishableKey;
  if (typeof key !== 'string' || key.length < 10) throw new CloudError('CLOUD_CONFIG_MISSING');
  // Only the two public key formats pass. Any other value may be a secret and must not be published.
  if (!/^sb_publishable_[\w-]+$/.test(key) && jwtRole(key) !== 'anon') throw new CloudError('CLOUD_CONFIG_PUBLIC_KEY_REQUIRED');
  return Object.freeze({ url: url.origin, key });
}
function jwtRole(key) {
  try { return JSON.parse(atob(key.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'))).role ?? null; } catch { return null; }
}

export function createSupabaseClient({ config, storage, fetchImpl = (...args) => globalThis.fetch(...args), now = () => Date.now() }) {
  const { url, key } = validateCloudConfig(config);
  let session = null, refreshing = null;
  try { session = JSON.parse(storage?.getItem(SESSION_KEY) ?? 'null'); } catch { session = null; }

  function save(next) {
    session = next;
    try { next ? storage?.setItem(SESSION_KEY, JSON.stringify(next)) : storage?.removeItem(SESSION_KEY); } catch { /* memory only */ }
  }
  const idle = () => session !== null && now() - (session.activeAt ?? 0) > IDLE_LIMIT_MS;
  let savedAt = 0;
  function touch() {
    if (!session || idle()) return;
    session.activeAt = now();
    if (now() - savedAt > 10_000) { savedAt = now(); save(session); }
  }
  function expireIdle() {
    if (!idle()) return false;
    signOut(); return true;
  }
  async function signOut() {
    const token = session?.access;
    save(null);
    if (token) try { await send('/auth/v1/logout?scope=local', {}, token); } catch { /* the local session is already gone */ }
  }
  async function send(path, body, token) {
    let response;
    try {
      response = await fetchImpl(url + path, { method: 'POST', cache: 'no-store', credentials: 'omit',
        headers: { apikey: key, 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
        body: JSON.stringify(body) });
    } catch { throw new CloudError('CLOUD_OFFLINE'); }
    const text = await response.text();
    let data = null;
    try { data = text ? JSON.parse(text) : null; } catch { throw new CloudError('CLOUD_RESPONSE_INVALID', response.status); }
    if (!response.ok) {
      const code = data?.error_code ?? data?.message ?? data?.msg ?? 'CLOUD_REQUEST_FAILED';
      throw new CloudError(String(code).slice(0, 120), response.status);
    }
    return data;
  }
  function accept(data) {
    if (!data?.access_token || !data?.refresh_token) throw new CloudError('CLOUD_SESSION_INVALID');
    save({ access: data.access_token, refresh: data.refresh_token, expiresAt: now() + Number(data.expires_in ?? 3600) * 1000, activeAt: session?.activeAt ?? now() });
  }
  async function refresh() {
    refreshing ??= (async () => {
      try { accept(await send('/auth/v1/token?grant_type=refresh_token', { refresh_token: session.refresh })); }
      catch (error) {
        if (error.code === 'CLOUD_OFFLINE') throw error;
        save(null); throw new CloudError('CLOUD_SESSION_EXPIRED', 401);
      } finally { refreshing = null; }
    })();
    return refreshing;
  }
  expireIdle();
  return Object.freeze({
    signedIn: () => session !== null,
    async signIn(email, password) { session = null; accept(await send('/auth/v1/token?grant_type=password', { email, password })); },
    signOut, touch, expireIdle,
    async rpc(name, args = {}) {
      if (expireIdle() || !session) throw new CloudError('CLOUD_SESSION_EXPIRED', 401);
      if (session.expiresAt - now() < 60_000) await refresh();
      try { return await send('/rest/v1/rpc/' + name, args, session.access); }
      catch (error) {
        if (error.status !== 401 || !session) throw error;
        await refresh();
        return send('/rest/v1/rpc/' + name, args, session.access);
      }
    }
  });
}
