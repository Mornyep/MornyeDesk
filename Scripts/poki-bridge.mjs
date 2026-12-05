#!/usr/bin/env node
// 把 iPhone 上 Poki 的状态同步给 Mornye Desk。
//
//   node Scripts/poki-bridge.mjs --login   第一次：向 Poki 申请授权（iPhone 上会弹"允许"，90 秒内点）
//   node Scripts/poki-bridge.mjs           问一次状态，写 ~/Library/Application Support/MornyeDesk/poki.json
//
// 由 launchd（Scripts/install-poki-bridge.sh 装的 local.mornye.poki-bridge）每 2 分钟跑一次。
// 连接地址读 ~/Library/Application Support/PokiLink/connectors.json 里的 "Claude Code"（Poki 里建的连接器）；
// 令牌存 ~/Library/Application Support/PokiLink/mornye-tokens.json（权限 600）。只调用 Poki 的 status 工具，
// 不看屏幕、不点任何东西。只依赖 Node 自带的模块。
import { createHash, randomBytes } from 'node:crypto';
import { readFileSync, writeFileSync, renameSync, mkdirSync, chmodSync, existsSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

const support = join(homedir(), 'Library/Application Support');
const linkDir = join(support, 'PokiLink');
const deskDir = join(support, 'MornyeDesk');
const tokensPath = join(linkDir, 'mornye-tokens.json');
const outPath = join(deskDir, 'poki.json');
const connector = JSON.parse(readFileSync(join(linkDir, 'connectors.json'), 'utf8'))['Claude Code'];
if (!connector) { console.error('connectors.json 里没有 "Claude Code" 连接器'); process.exit(1); }
const origin = new URL(connector).origin;
const b64u = b => Buffer.from(b).toString('base64url');

function saveTokens(t) {
  mkdirSync(linkDir, { recursive: true, mode: 0o700 });
  writeFileSync(tokensPath, JSON.stringify(t, null, 2), { mode: 0o600 });
  chmodSync(tokensPath, 0o600);
}

async function discover() {
  const first = await fetch(connector, { method: 'POST', headers: { 'content-type': 'application/json', accept: 'application/json, text/event-stream' }, body: '{}' });
  const prmUrl = first.headers.get('www-authenticate')?.match(/resource_metadata="([^"]+)"/)?.[1];
  if (!prmUrl) throw new Error(`没有拿到授权信息（HTTP ${first.status}）`);
  const prm = await (await fetch(prmUrl)).json();
  const issuer = new URL(prm.authorization_servers[0]);
  const as = await (await fetch(`${origin}/.well-known/oauth-authorization-server${issuer.pathname}`)).json();
  return { prm, as };
}

async function login() {
  const { prm, as } = await discover();
  const redirect = 'http://127.0.0.1:9/callback';
  const client = await (await fetch(as.registration_endpoint, { method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ client_name: 'Mornye Desk', redirect_uris: [redirect] }) })).json();
  const verifier = b64u(randomBytes(32));
  const params = new URLSearchParams({ response_type: 'code', client_id: client.client_id, redirect_uri: redirect,
    code_challenge: b64u(createHash('sha256').update(verifier).digest()), code_challenge_method: 'S256',
    state: 'mornye', resource: prm.resource, scope: 'poki' });
  console.log('请在 iPhone 上的 Poki 里点"允许"（90 秒内）……');
  const res = await fetch(`${as.authorization_endpoint}?${params}`, { redirect: 'manual' });
  const location = res.headers.get('location');
  const code = location && new URL(location).searchParams.get('code');
  if (!code) throw new Error(`没有拿到授权（${location ? new URL(location).searchParams.get('error') : res.status}）`);
  const tokens = await (await fetch(as.token_endpoint, { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'authorization_code', code, redirect_uri: redirect, code_verifier: verifier, client_id: client.client_id }) })).json();
  if (!tokens.access_token) throw new Error('换令牌失败');
  saveTokens({ client_id: client.client_id, token_endpoint: as.token_endpoint, ...tokens, obtained_at: Date.now() });
  console.log('授权完成。');
}

async function refresh(t) {
  const fresh = await (await fetch(t.token_endpoint, { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'refresh_token', refresh_token: t.refresh_token, client_id: t.client_id }) })).json();
  if (!fresh.access_token) throw new Error('刷新令牌失败，需要重新 --login');
  const next = { ...t, ...fresh, obtained_at: Date.now() };
  saveTokens(next);
  return next;
}

/** 流式 HTTP 的 MCP 回复可能是 JSON，也可能是 SSE；取出 JSON-RPC 结果。 */
async function rpcBody(res) {
  const text = await res.text();
  if (text.trimStart().startsWith('{')) return JSON.parse(text);
  const data = text.split('\n').filter(l => l.startsWith('data:')).map(l => l.slice(5).trim()).filter(Boolean).pop();
  return data ? JSON.parse(data) : null;
}

async function callStatus(t) {
  const headers = { authorization: `Bearer ${t.access_token}`, 'content-type': 'application/json',
    accept: 'application/json, text/event-stream', 'mcp-protocol-version': '2025-06-18' };
  const init = await fetch(connector, { method: 'POST', headers, body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'initialize',
    params: { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'mornye-desk', version: '1' } } }) });
  if (init.status === 401) return { unauthorized: true };
  if (!init.ok) return { offline: init.status };
  await rpcBody(init);
  const session = init.headers.get('mcp-session-id');
  if (session) headers['mcp-session-id'] = session;
  const res = await fetch(connector, { method: 'POST', headers,
    body: JSON.stringify({ jsonrpc: '2.0', id: 2, method: 'tools/call', params: { name: 'status', arguments: {} } }) });
  if (!res.ok) return { offline: res.status };
  const body = await rpcBody(res);
  const text = (body?.result?.content ?? []).filter(c => c.type === 'text').map(c => c.text).join('\n');
  return { text };
}

/** status 的几行字 → Mornye Desk 的会话状态。 */
function toSession(text) {
  const line = p => text.split('\n').find(l => l.startsWith(p))?.slice(p.length).trim();
  const approval = line('approval waiting on the phone:');
  const running = line('running:');
  const handoff = text.split('\n').find(l => /hand|your turn|轮到你/i.test(l) && !l.startsWith('runner:'));
  if (approval) return { state: 'waiting', tool: 'Poki', detail: `手机上等你批准：${approval.slice(0, 60)}` };
  if (handoff) return { state: 'waiting', tool: 'Poki', detail: '手机上轮到你操作' };
  if (running) return { state: 'working', tool: 'Poki', detail: `手机上：${running.slice(0, 60)}` };
  return null;   // 闲着就不出现在 Mornye Desk 里
}

function writeDesk(session) {
  mkdirSync(deskDir, { recursive: true });
  const now = new Date().toISOString();
  const sessions = session ? { 'poki-iphone': { source: 'poki', cwd: 'iPhone · Poki', updated_at: now, started_at: now, ...session } } : {};
  const tmp = `${outPath}.tmp`;
  writeFileSync(tmp, JSON.stringify({ sessions, checked_at: now }));
  renameSync(tmp, outPath);
}

async function poll() {
  if (!existsSync(tokensPath)) { console.error('还没授权：先运行 --login'); process.exit(2); }
  let t = JSON.parse(readFileSync(tokensPath, 'utf8'));
  const expires = t.obtained_at + (t.expires_in ?? 3600) * 1000 - 60_000;
  if (Date.now() > expires && t.refresh_token) t = await refresh(t);
  let r = await callStatus(t);
  if (r.unauthorized && t.refresh_token) { t = await refresh(t); r = await callStatus(t); }
  if (r.unauthorized) { console.error('授权失效，需要重新 --login'); process.exit(3); }
  if (r.offline) { writeDesk(null); console.log(`Poki 不在线（HTTP ${r.offline}）`); return; }
  const s = toSession(r.text);
  writeDesk(s);
  console.log(s ? `${s.state}: ${s.detail}` : '空闲');
}

(process.argv.includes('--login') ? login() : poll()).catch(e => { console.error(String(e.message ?? e)); process.exit(1); });
