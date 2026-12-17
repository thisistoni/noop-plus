import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { after, before, test } from 'node:test'
import { fetchJson, isPublic, peer, TUNNEL, trustOk, tunnelUnset } from './net.mjs'
import { makeServer } from './server.mjs'
import { openStore } from './store.mjs'

let dir, store, server, B, phone
const docs = {}      // client ID documents the fake internet serves
const fetchClient = async u => { if (!docs[u]) throw new Error('not found'); return { body: docs[u], cache: 'max-age=0' } }
const call = async (m, p, { token, body, headers = {}, raw, base = B } = {}) => {
  const r = await fetch(base + p, { method: m, redirect: 'manual', headers: { ...body && !raw && { 'content-type': 'application/json' }, ...token && { authorization: 'Bearer ' + token }, ...headers }, body: raw ?? (body && JSON.stringify(body)) })
  const t = await r.text(); let j; try { j = JSON.parse(t) } catch {}
  return { status: r.status, j, t, h: r.headers }
}
const form = (p, o) => call('POST', p, { raw: new URLSearchParams(o).toString(), headers: { 'content-type': 'application/x-www-form-urlencoded' } })
const rpc = (token, method, params = {}, modern = true, headers = {}) => {
  const v = '2026-07-28'
  return call('POST', '/mcp', { token, headers: modern ? { 'mcp-protocol-version': v, 'mcp-method': method, ...params.name && { 'mcp-name': params.name }, ...headers } : headers,
    body: { jsonrpc: '2.0', id: 1, method, params: modern ? { ...params, _meta: { 'io.modelcontextprotocol/protocolVersion': v, 'io.modelcontextprotocol/clientCapabilities': {} } } : params } })
}
before(async () => {
  dir = mkdtempSync(join(tmpdir(), 'noop-')); store = openStore(dir); server = makeServer(store, { slow: 0, fetchClient })
  await new Promise(r => server.listen(0, '127.0.0.1', r)); B = `http://127.0.0.1:${server.address().port}`
})
after(() => { server.closeAllConnections(); server.close(); store.close(); rmSync(dir, { recursive: true }) })

test('a phone links once with the code', async () => {
  assert.equal((await call('GET', '/api/state')).status, 401)
  assert.equal((await call('POST', '/api/link', { body: { code: 'WRONG-WRONG' } })).status, 403)
  const c = store.linkCode(), r = await call('POST', '/api/link', { body: { code: c.toLowerCase().replace('-', ' '), name: 'Test' } })
  assert.equal(r.status, 200); phone = r.j.token
  assert.equal((await call('POST', '/api/link', { body: { code: c } })).status, 403)
  assert.ok(!JSON.stringify(store.all('SELECT * FROM token')).includes(phone), 'the token itself is never stored')
})

// What the app on the owner's phone sends today: no time zone, no naps, no logs.
const oldDay = (date, i) => ({ date, recovery: 40 + i, strain: 50, asleep_min: 420 + i, fell_asleep: '23:10', woke_up: '07:00', heart_by_hour: Array(24).fill(60) })
test('records are stored, replaced and dropped', async () => {
  const put = []
  for (let i = 0; i < 40; i++) {
    const date = new Date(Date.UTC(2026, 10, 1 + i)).toISOString().slice(0, 10)
    put.push({ kind: 'day', id: date, data: oldDay(date, i) })
    put.push({ kind: 'note', id: date, data: { date, yes: i % 4 ? [] : ['Alcohol'], no: i % 4 ? ['Alcohol'] : [] } })
  }
  put.push({ kind: 'workout', id: '2026-12-01T18:00 1764608400 0', data: { start: '2026-12-01T18:00', sport: 'Running', minutes: 40, average_bpm: 150 } }, { kind: 'workout', id: '2026-12-10T18:00 yoga', data: { start: '2026-12-10T18:00', sport: 'Yoga', minutes: 30 } })
  put.push({ kind: 'profile', id: 'me', data: { person: { age: 40 }, normal: { hrv_ms: { from: 40, to: 60 } }, strain_target: { from: 40, to: 60 } } })
  assert.equal((await call('POST', '/api/sync', { token: phone, body: { put } })).j.stored, 83)
  await call('POST', '/api/sync', { token: phone, body: { put: [{ kind: 'day', id: '2026-12-10', data: { ...oldDay('2026-12-10', 9), recovery: 99 } }], drop: [{ kind: 'workout', id: '2026-12-10T18:00 yoga' }] } })
  const s = (await call('GET', '/api/state', { token: phone })).j
  assert.deepEqual(s.records, { day: 40, note: 40, workout: 1, profile: 1 })
  assert.deepEqual(s.asks, [])
  assert.equal((await call('POST', '/api/sync', { token: phone, body: { put: [{ kind: 'meta', id: 'code', data: {} }] } })).status, 400)
})

const sha = b => createHash('sha256').update(b).digest('hex')
const upload = async (b, id, sum = sha(b)) => {
  for (let at = 0; at < b.length; at += 1e6) assert.equal((await call('PUT', `/api/backup?id=${id}&at=${at}`, { token: phone, raw: b.subarray(at, at + 1e6) })).status, 200)
  return call('POST', '/api/backup', { token: phone, body: { id, sha256: sum } })
}
test('a backup comes back unchanged, and a damaged one is refused', async () => {
  const b = Buffer.alloc(3.5e6, 'noop+')
  assert.equal((await upload(b, 'damaged-1', 'nope')).status, 400)
  assert.equal((await call('GET', '/api/backup', { token: phone })).status, 404)
  assert.equal((await call('PUT', '/api/backup?id=../../evil&at=0', { token: phone, raw: 'x' })).status, 400)
  assert.equal((await call('PUT', '/api/backup?id=missing-1&at=500', { token: phone, raw: 'x' })).status, 409)
  await call('PUT', '/api/backup?id=backup-01&at=0', { token: phone, raw: b.subarray(0, 1e6) })
  assert.equal((await upload(b, 'backup-01')).j.bytes, 3.5e6, 'a piece sent twice counts once')
  const r = await fetch(B + '/api/backup', { headers: { authorization: 'Bearer ' + phone } })
  assert.equal(sha(Buffer.from(await r.arrayBuffer())), sha(b))
  for (const i of [2, 3, 4]) await upload(Buffer.from('small ' + i), 'backup-0' + i)
  assert.deepEqual((await call('GET', '/api/state', { token: phone })).j.backups.map(x => x.bytes), [7, 7, 3.5e6], 'the long history stays')
})

const verifier = 'v'.repeat(50), challenge = createHash('sha256').update(verifier).digest('base64url')
const to = 'https://claude.ai/api/mcp/auth_callback'
const params = (client_id, redirect_uri) => ({ client_id, redirect_uri, response_type: 'code', code_challenge: challenge, code_challenge_method: 'S256', state: 'abc', resource: B + '/mcp' })
/** Opens the sign-in page like a browser: /authorize sends it on to the page that waits for the app. */
async function open(p) {
  const a = await call('GET', '/authorize?' + new URLSearchParams(p))
  assert.equal(a.status, 303, a.t)
  const wait = a.h.get('location'), page = await call('GET', wait)
  return { wait, page, key: new URL(wait, B).searchParams.get('key') }
}
const register = async (redirect = to, name = 'Claude <b>') => (await call('POST', '/register', { body: { client_name: name, redirect_uris: [redirect] } })).j
/** The fallback: a code typed from the phone. */
async function signIn(redirect = to, use = redirect, name) {
  const c = await register(redirect, name), p = params(c.client_id, use), { wait, page, key } = await open(p)
  assert.equal(page.status, 200); if (!name) assert.ok(!page.t.includes('<b>,') && page.t.includes('&#60;b&#62;'))
  const typed = await call('GET', wait + '&type=1'); assert.ok(typed.t.includes('name="code"') && typed.t.includes(key))
  const code = (await call('POST', '/api/mcp/code', { token: phone })).j.code
  const bad = await form('/authorize', { ...p, key, code: 'AAAAA-AAAAA' }); assert.equal(bad.status, 400)
  const r = await form('/authorize', { ...p, key, code }); assert.equal(r.status, 302, r.t)
  const u = new URL(r.h.get('location')); assert.equal(u.searchParams.get('state'), 'abc'); assert.equal(u.searchParams.get('iss'), B)
  assert.equal((await form('/authorize', { ...p, code })).status, 400, 'an access code works once')
  return { p, grant: u.searchParams.get('code'), at: u }
}
const swap = (p, grant, v = verifier) => form('/token', { grant_type: 'authorization_code', code: grant, client_id: p.client_id, redirect_uri: p.redirect_uri, code_verifier: v })

test('AI access is off until it’s switched on', async () => {
  const r0 = await call('POST', '/mcp', { body: {} }); assert.equal(r0.status, 401, 'a 401 lets the app say what’s wrong, a 404 looks like a wrong address')
  assert.equal(r0.j.error_description, 'Access for AI apps is switched off in Noop+.')
  const c = await register(), off = await call('GET', '/authorize?' + new URLSearchParams(params(c.client_id, to)))
  assert.equal(off.status, 403); assert.ok(off.t.includes('switched off'))
  await call('PUT', '/api/mcp', { token: phone, body: { on: true } })
  const r = await call('POST', '/mcp', { body: {} }); assert.equal(r.status, 401)
  assert.ok(!r.h.get('www-authenticate').includes('error='), 'no token sent, so no error')
  const meta = /resource_metadata="([^"]+)"/.exec(r.h.get('www-authenticate'))[1]
  assert.equal((await (await fetch(meta)).json()).resource, B + '/mcp')
  const as = await (await fetch(B + '/.well-known/oauth-authorization-server')).json()
  assert.equal(as.client_id_metadata_document_supported, true); assert.deepEqual(as.token_endpoint_auth_methods_supported, ['none'])
  assert.equal((await call('GET', '/mcp')).status, 405)
  assert.equal((await call('DELETE', '/mcp')).status, 405)
  const bad = await call('POST', '/mcp', { token: 'nope', body: {} })
  assert.ok(bad.h.get('www-authenticate').includes('error="invalid_token"'))
})

let access, refresh, claude
test('signing in an AI app with a typed code', async () => {
  const { p, grant } = await signIn(); claude = p
  const t = await swap(p, grant); assert.equal(t.status, 200); ({ access_token: access, refresh_token: refresh } = t.j)
  assert.equal((await swap(p, grant)).j.error, 'invalid_grant', 'a grant works once')
  const x = await signIn(to, to, 'Other'); assert.equal((await swap(x.p, x.grant, 'wrong')).j.error, 'invalid_grant')
})

test('refreshing: client_id is needed, and the minute of grace works once', async () => {
  assert.equal((await form('/token', { grant_type: 'refresh_token', refresh_token: refresh })).j.error, 'invalid_grant')
  const old = refresh, n = await form('/token', { grant_type: 'refresh_token', refresh_token: old, client_id: claude.client_id }); assert.equal(n.status, 200)
  const again = await form('/token', { grant_type: 'refresh_token', refresh_token: old, client_id: claude.client_id }); assert.equal(again.status, 200, 'a lost answer can be asked for again')
  assert.equal((await rpc(n.j.access_token, 'tools/list')).status, 401, 'the first answer is replaced by the second')
  assert.equal((await form('/token', { grant_type: 'refresh_token', refresh_token: old, client_id: claude.client_id })).j.error, 'invalid_grant', 'only once')
  access = again.j.access_token; refresh = again.j.refresh_token
})

test('approving in the app: the page shows a word, the phone sees the same one', async () => {
  const c = await register(to, 'ChatGPT'), p = params(c.client_id, to), { wait, page } = await open(p)
  const word = />([A-Z]+)<\/div>/.exec(page.t)[1]
  assert.ok(page.t.includes('http-equiv="refresh"'), 'the page reloads by itself')
  const asks = (await call('GET', '/api/asks', { token: phone })).j.asks.filter(a => a.name === 'ChatGPT')
  assert.equal(asks.length, 1); assert.deepEqual([asks[0].name, asks[0].host, asks[0].kind, asks[0].word], ['ChatGPT', 'claude.ai', 'web', word])
  assert.equal((await call('GET', '/api/state', { token: phone })).j.asks[0].id, asks[0].id)
  assert.equal((await call('GET', wait)).status, 200, 'still waiting')
  assert.equal((await call('POST', `/api/asks/${asks[0].id}`, { token: phone, body: { approve: true } })).status, 200)
  const r = await call('GET', wait); assert.equal(r.status, 302)
  const u = new URL(r.h.get('location')); assert.equal(u.searchParams.get('state'), 'abc')
  assert.equal((await swap(p, u.searchParams.get('code'))).status, 200)
  assert.equal((await call('GET', wait)).status, 400, 'it works once')
  assert.equal((await call('POST', `/api/asks/${asks[0].id}`, { token: phone, body: { approve: true } })).status, 404)
  assert.equal((await call('POST', `/api/asks/${asks[0].id}`, { body: { approve: true } })).status, 401, 'only the phone answers')
})

test('refusing in the app sends the app away with access_denied', async () => {
  const c = await register(to, 'Someone'), { wait } = await open(params(c.client_id, to))
  const id = (await call('GET', '/api/asks', { token: phone })).j.asks.find(a => a.name === 'Someone').id
  await call('POST', `/api/asks/${id}`, { token: phone, body: { approve: false } })
  const r = await call('GET', wait); assert.equal(r.status, 302); assert.equal(new URL(r.h.get('location')).searchParams.get('error'), 'access_denied')
})

test('connecting the same app again replaces the older entry', async () => {
  const claudes = async () => (await call('GET', '/api/state', { token: phone })).j.apps.filter(a => a.name === 'Claude <b>')
  assert.equal((await claudes()).length, 1)
  const x = await signIn(); claude = x.p
  const now = await claudes()
  assert.equal(now.length, 1, 'two sign-ins of Claude, one entry'); assert.ok(now[0].host === 'claude.ai' && now[0].created > 0 && 'used' in now[0])
  assert.equal((await rpc(access, 'tools/list')).status, 401, 'the older connection ended with it')
  access = (await swap(claude, x.grant)).j.access_token
  assert.equal((await rpc(access, 'tools/list')).status, 200)
})

test('a local app may use any port, an app scheme gets a warning, a stranger’s address is never followed', async () => {
  const { grant, p, at } = await signIn('http://localhost/callback', 'http://localhost:3118/callback', 'Claude Code'); assert.equal(at.port, '3118')
  access = (await swap(p, grant)).j.access_token
  const cur = await register('cursor://anysphere.cursor-mcp/oauth/callback', 'Cursor'), page = (await open(params(cur.client_id, 'cursor://anysphere.cursor-mcp/oauth/callback'))).page
  assert.equal(page.status, 200); assert.ok(page.t.includes('opens <b>cursor://anysphere.cursor-mcp</b> links'))
  assert.match(page.h.get('content-security-policy'), /form-action 'self' cursor:/)
  const c = await register()
  const r = await call('GET', '/authorize?' + new URLSearchParams({ client_id: c.client_id, redirect_uri: 'https://evil.example/x', response_type: 'code' }))
  assert.equal(r.status, 400); assert.equal(r.h.get('location'), null)
  for (const u of ['http://evil.example/x', 'javascript:alert(1)', 'data:text/html,x', 'file:///etc/passwd', 'https://x.example/#frag'])
    assert.equal((await call('POST', '/register', { body: { redirect_uris: [u] } })).status, 400, u)
  const up = await call('GET', '/authorize?' + new URLSearchParams({ ...params(c.client_id, to), resource: B.replace('http://', 'HTTP://') + ':80'.slice(3) + '/mcp/' }))
  assert.equal(up.status, 303, 'the address may be written in other letters, with a slash at the end')
})

test('apps that name themselves with a client ID document', async () => {
  const id = 'https://claude.ai/oauth/claude-code-client-metadata'
  docs[id] = { client_id: id, client_name: 'Claude Code', redirect_uris: ['http://localhost/callback', 'http://127.0.0.1/callback'], token_endpoint_auth_method: 'none' }
  const p = params(id, 'http://localhost:5555/callback'), { page, wait } = await open(p)
  assert.ok(page.t.includes('Its details come from <b>claude.ai</b>'))
  const ask = (await call('GET', '/api/asks', { token: phone })).j.asks.find(a => a.name === 'Claude Code')
  assert.equal(ask.from, 'claude.ai'); assert.equal(ask.kind, 'computer')
  await call('POST', `/api/asks/${ask.id}`, { token: phone, body: { approve: true } })
  const u = new URL((await call('GET', wait)).h.get('location'))
  const t = await swap(p, u.searchParams.get('code')); assert.equal(t.status, 200)
  const n = await form('/token', { grant_type: 'refresh_token', refresh_token: t.j.refresh_token, client_id: id }); assert.equal(n.status, 200)
  access = n.j.access_token
  const apps = (await call('GET', '/api/state', { token: phone })).j.apps.filter(a => a.name === 'Claude Code')
  assert.equal(apps.length, 2, 'Claude Code on a second computer leaves the first one signed in'); assert.ok(apps.every(a => /^[\w-]+$/.test(a.id)), 'the phone can revoke it by id')
  docs['https://evil.example/doc'] = { client_id: 'https://evil.example/other', client_name: 'X', redirect_uris: [to] }
  assert.equal((await call('GET', '/authorize?' + new URLSearchParams(params('https://evil.example/doc', to)))).status, 400, 'the document must name itself')
  docs['https://evil.example/doc2'] = { client_id: 'https://evil.example/doc2', client_name: 'X', redirect_uris: ['javascript:alert(1)'] }
  assert.equal((await call('GET', '/authorize?' + new URLSearchParams(params('https://evil.example/doc2', 'javascript:alert(1)')))).status, 400)
  const gone = await call('GET', '/authorize?' + new URLSearchParams(params('https://nowhere.example/doc', to)))
  assert.equal(gone.status, 400); assert.ok(gone.t.includes('couldn’t check this app'))
})

test('client ID documents are only read from public https addresses', async () => {
  for (const u of ['https://127.0.0.1/x', 'https://localhost/x', 'https://[::1]/x', 'http://example.com/x', 'https://10.0.0.1/x', 'https://example.com:8443/x', 'https://169.254.169.254/latest'])
    await assert.rejects(fetchJson(u), /private|https/, u)
})

test('which addresses are public', () => {
  for (const a of ['81.2.3.4', '8.8.8.8', '104.18.0.1', '::ffff:8.8.8.8', '2606:4700::1', '2a02:8388::7']) assert.equal(isPublic(a), true, a)
  for (const a of ['10.0.0.1', '127.0.0.1', '172.18.0.3', '192.168.1.5', '100.64.0.1', '169.254.169.254', '0.0.0.0', '::ffff:10.0.0.1', '::ffff:7f00:1', '::ffff:a00:1', '::', '::1', 'fe80::1', 'fd00::1', '64:ff9b::a00:1', 'nonsense', '', undefined])
    assert.equal(isPublic(a), false, String(a))
})

test('which address a request comes from', () => {
  const q = (remote, headers = {}) => ({ socket: { remoteAddress: remote }, headers })
  assert.equal(peer(q('::ffff:172.18.0.3', { 'x-forwarded-for': '6.6.6.6', 'cf-connecting-ip': '7.7.7.7' })), '172.18.0.3', 'headers count only when set up')
  assert.equal(peer(q('172.18.0.3', { 'x-forwarded-for': '6.6.6.6, 81.2.3.4' }), '1'), '81.2.3.4', 'what Traefik added, not what was sent')
  assert.equal(peer(q('172.18.0.3', { 'x-forwarded-for': '162.158.1.1', 'cf-connecting-ip': '81.2.3.4' }), '1'), '81.2.3.4', 'through Cloudflare')
  assert.equal(peer(q('172.18.0.3', { 'x-forwarded-for': '81.9.9.9', 'cf-connecting-ip': '1.1.1.1' }), '1'), '81.9.9.9', 'CF-Connecting-IP from someone who isn’t Cloudflare')
})

test('which address a request through a Cloudflare tunnel comes from', () => {
  const q = (remote, headers = {}) => ({ socket: { remoteAddress: remote }, headers })
  const proxied = q('172.18.0.3', { 'x-forwarded-for': '172.18.0.9', 'cf-connecting-ip': '81.2.3.4' })                // tunnel, Traefik, server
  const straight = q('::ffff:172.18.0.9', { 'x-forwarded-for': '6.6.6.6, 81.2.3.4', 'cf-connecting-ip': '81.2.3.4' })   // tunnel, server
  assert.equal(peer(proxied, TUNNEL), '81.2.3.4'); assert.equal(peer(straight, TUNNEL), '81.2.3.4')
  assert.equal(peer(q('172.18.0.3', { 'x-forwarded-for': '172.18.0.9', 'cf-connecting-ip': '2a02:8388::7' }), TUNNEL), '2a02:8388::7')
  assert.equal(peer(q('172.18.0.3', { 'x-forwarded-for': '81.9.9.9', 'cf-connecting-ip': '1.1.1.1' }), TUNNEL), '81.9.9.9', 'past the tunnel to the proxy, with a made-up header')
  assert.equal(peer(q('81.9.9.9', { 'cf-connecting-ip': '1.1.1.1' }), TUNNEL), '81.9.9.9', 'straight to the server, with a made-up header')
  assert.equal(peer(q('192.168.1.5'), TUNNEL), '192.168.1.5', 'from the home network'); assert.equal(peer(q('172.18.0.3', { 'cf-connecting-ip': 'nonsense' }), TUNNEL), '172.18.0.3')
  assert.equal(peer(proxied, '1'), '172.18.0.9', 'a number never trusts it from a private address'); assert.equal(peer(proxied), '172.18.0.3')
  assert.ok(tunnelUnset(proxied) && tunnelUnset(proxied, '1') && !tunnelUnset(proxied, TUNNEL) && !tunnelUnset(q('192.168.1.5')))
  assert.ok(!tunnelUnset(q('172.18.0.3', { 'x-forwarded-for': '162.158.1.1', 'cf-connecting-ip': '81.2.3.4' }), '1'), 'Cloudflare without a tunnel is fine')
  assert.ok([undefined, '', '1', '2', TUNNEL].every(trustOk) && !['yes', 'cloudflare', '-1'].some(trustOk))
})

test('the new MCP version', async () => {
  const d = (await rpc(access, 'server/discover')).j.result
  assert.ok(d.supportedVersions.includes('2026-07-28')); assert.equal(d.resultType, 'complete'); assert.ok(d.ttlMs && d.cacheScope)
  const l = (await rpc(access, 'tools/list')).j.result.tools
  assert.deepEqual(l.map(t => t.name), ['get_today', 'get_days', 'compare_periods', 'get_trend', 'get_habit_effect', 'list_workouts', 'get_heart_rate', 'list_options'])
  assert.ok(l.every(t => t.annotations.readOnlyHint && t.annotations.idempotentHint && t.annotations.openWorldHint === false && t.inputSchema.type === 'object' && t.outputSchema.type === 'object' && !('run' in t)))
  const t = (await rpc(access, 'tools/call', { name: 'get_today', arguments: {} })).j.result.structuredContent
  assert.equal(t.today.date, '2026-12-10'); assert.equal(t.today.heart_by_hour, undefined); assert.equal(t.yesterday.date, '2026-12-09')
  assert.ok(t.data_as_of.days_since_sync < 1 && t.not_sent_yet.includes('naps'))
  assert.equal((await rpc(access, 'nope')).status, 404)
  const bad = await call('POST', '/mcp', { token: access, body: { jsonrpc: '2.0', id: 1, method: 'tools/list', params: { _meta: { 'io.modelcontextprotocol/protocolVersion': '1900-01-01' } } } })
  assert.equal(bad.status, 400); assert.equal(bad.j.error.code, -32022)
  const mis = await call('POST', '/mcp', { token: access, headers: { 'mcp-protocol-version': '2026-07-28', 'mcp-method': 'ping' }, body: { jsonrpc: '2.0', id: 1, method: 'tools/list', params: { _meta: { 'io.modelcontextprotocol/protocolVersion': '2026-07-28' } } } })
  assert.equal(mis.j.error.code, -32020)
  const b64 = await rpc(access, 'tools/call', { name: 'list_options', arguments: {} }, true, { 'mcp-name': '=?base64?' + Buffer.from('list_options').toString('base64') + '?=' })
  assert.equal(b64.status, 200, 'an encoded Mcp-Name is decoded first')
  assert.equal((await call('POST', '/mcp', { token: access, headers: { origin: 'https://claude.com' }, body: { jsonrpc: '2.0', id: 1, method: 'ping' } })).status, 200)
})

test('the earlier MCP versions', async () => {
  const i = await rpc(access, 'initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'x', version: '1' } }, false)
  assert.equal(i.j.result.protocolVersion, '2025-06-18')
  assert.equal((await call('POST', '/mcp', { token: access, body: { jsonrpc: '2.0', method: 'notifications/initialized' } })).status, 202)
  assert.equal((await rpc(access, 'tools/list', {}, false)).j.result.resultType, undefined)
})

const use = async (name, a = {}) => (await rpc(access, 'tools/call', { name, arguments: a })).j.result
test('the tools answer from what the phone sends today', async () => {
  assert.equal((await use('get_days', { from: '2026-12-01', to: '2026-12-03' })).structuredContent.days.length, 3)
  const d = (await use('get_days', { from: '2026-12-01', to: '2026-12-01' })).structuredContent.days[0]
  assert.deepEqual(d.noted_about_the_day_before, { yes: [], no: ['Alcohol'] })
  assert.deepEqual(Object.keys((await use('get_days', { from: '2026-12-01', to: '2026-12-01', fields: ['recovery'] })).structuredContent.days[0]), ['date', 'recovery'])
  for (const [a, why] of [[{ from: '2020-01-01', to: '2026-12-03' }, 'too long'], [{ from: "' OR 1=1", to: 'x' }, 'not dates'], [{ from: '2026-02-30', to: '2026-03-01' }, 'no such day'], [{ from: '2026-12-03', to: '2026-12-01' }, 'backwards']]) {
    const r = await use('get_days', a); assert.equal(r.isError, true, why); assert.ok(r.content[0].text.length > 10)
  }
  assert.equal((await use('get_trend', { metric: 'recovery', from: '2026-12-10', to: '2026-11-01' })).isError, true)
  const t = (await use('get_trend', { metric: 'recovery', from: '2026-11-01', to: '2026-12-10', by: 'month' })).structuredContent
  assert.deepEqual(t.periods.map(x => [x.start, x.average, x.days]), [['2026-11-01', 54.5, 30], ['2026-12-01', 76.5, 10]]); assert.equal(t.unit, '0–100')
  const n = (await use('get_trend', { metric: 'nap_min', from: '2026-11-01', to: '2026-12-10' })).structuredContent
  assert.deepEqual(n.not_sent_yet, ['naps'])
  const c = (await use('compare_periods', { metrics: ['recovery', 'asleep_min'], periods: [{ from: '2026-11-01', to: '2026-11-30', label: 'November' }, { from: '2026-12-01', to: '2026-12-10' }] })).structuredContent
  assert.equal(c.periods[0].readings.recovery.days, 30); assert.equal(c.periods[1].change_from_first.recovery, 22)
  assert.equal((await use('compare_periods', { metrics: ['coffee'], periods: [{ from: '2026-11-01', to: '2026-11-30' }] })).isError, true)
  const w = (await use('list_workouts', { sport: 'run' })).structuredContent
  assert.equal(w.total, 1); assert.equal(w.workouts[0].start, '2026-12-01T18:00', 'no time zone yet, so no offset'); assert.equal(w.workouts[0].minute_heart_rate, false)
  assert.ok((await use('list_workouts', { sport: 'swim' })).structuredContent.note.includes('Running'))
  const hr = (await use('get_heart_rate', { workout_id: w.workouts[0].id })).structuredContent
  assert.equal(hr.resolution, 'hour'); assert.equal(hr.readings.length, 1); assert.ok(hr.note.includes('hasn’t sent'))
  assert.equal((await use('get_heart_rate', { date: '2026-12-01' })).structuredContent.readings.length, 24)
  assert.equal((await use('get_heart_rate', { workout_id: 'nope' })).isError, true)
  assert.equal((await use('get_heart_rate', {})).isError, true)
  const h = (await use('get_habit_effect', { habit: 'alcohol' })).structuredContent.effects[0]
  assert.deepEqual([h.habit, h.source, h.with.days, h.without.days, h.enough_days], ['Alcohol', 'answer', 10, 30, true]); assert.ok(h.says.includes('10 days with it'))
  assert.ok((await use('get_habit_effect', { habit: 'Sauna' })).content[0].text.includes('Alcohol'), 'says what there is')
  const o = (await use('list_options')).structuredContent
  assert.equal(o.days, 40); assert.deepEqual(o.sports, [{ name: 'Running', workouts: 1 }]); assert.ok(o.metrics.some(m => m.name === 'light_min'))
})

test('the tools serve what newer phones send: time zone, naps, logs, minute heart rate', async () => {
  const minute = Array.from({ length: 40 }, (_, i) => i === 3 ? 0 : 120 + i)
  const put = [
    { kind: 'profile', id: 'me', data: { tz: 'Europe/Vienna', sleep_tonight: { need_min: 480, debt_min: 35, bed_by: '22:40' } } },
    { kind: 'workout', id: '2026-12-01T18:00 1764608400 0', data: { start: '2026-12-01T18:00', sport: 'Running', minutes: 40, heart_by_minute: minute } },
    { kind: 'workout', id: '2026-07-01T07:00 1782882000 0', data: { start: '2026-07-01T07:00', sport: 'Cycling', minutes: 60 } }
  ]
  // Coffee logged at 15:00 on six days, each followed by a night: the morning after is the next date.
  for (let i = 0; i < 20; i++) {
    const date = new Date(Date.UTC(2026, 10, 11 + i)).toISOString().slice(0, 10)
    put.push({ kind: 'day', id: date, data: { ...oldDay(date, 10 + i), sleep_score: i < 7 && i > 0 ? 60 : 80, naps: i === 5 ? [{ start: date + 'T14:00', end: date + 'T14:25', asleep_min: 22 }] : [], sleep_need_min: 470, sleep_debt_min: 20, stress: 1.2, unrecorded_min: 30, logs: i < 6 ? [{ at: date + 'T15:00', what: 'Coffee' }] : [] } })
  }
  await call('POST', '/api/sync', { token: phone, body: { put } })
  const t = (await use('get_today')).structuredContent
  assert.equal(t.data_as_of.time_zone, 'Europe/Vienna'); assert.match(t.data_as_of.now_local, /\+0[12]:00$/); assert.deepEqual(t.sleep_tonight, { need_min: 480, debt_min: 35, bed_by: '22:40' })
  const w = (await use('list_workouts', {})).structuredContent.workouts
  assert.deepEqual(w.map(x => x.start), ['2026-12-01T18:00+01:00', '2026-07-01T07:00+02:00'], 'winter and summer time')
  const hr = (await use('get_heart_rate', { workout_id: w[0].id })).structuredContent
  assert.equal(hr.resolution, 'minute'); assert.equal(hr.readings.length, 39); assert.equal(hr.readings[0].at, '2026-12-01T18:00+01:00'); assert.equal(hr.highest, 159)
  const d = (await use('get_days', { from: '2026-11-16', to: '2026-11-16' })).structuredContent.days[0]
  assert.equal(d.naps[0].start, '2026-11-16T14:00+01:00'); assert.equal(d.logs[0].at, '2026-11-16T15:00+01:00'); assert.equal(d.stress, 1.2)
  assert.deepEqual((await use('get_trend', { metric: 'nap_min', from: '2026-11-16', to: '2026-11-16', by: 'day' })).structuredContent.periods.map(p => p.average), [22])
  const e = (await use('get_habit_effect', { habit: 'coffee', metric: 'sleep_score' })).structuredContent.effects[0]
  assert.deepEqual([e.source, e.with.days, e.with.average, e.without.average, e.difference, e.enough_days], ['log', 6, 60, 80, -20, true])
  const few = (await use('get_habit_effect', { habit: 'coffee', metric: 'recovery' })).structuredContent.effects[0]
  assert.equal(typeof few.enough_days, 'boolean')
  assert.deepEqual((await use('list_options')).structuredContent.not_sent_yet, undefined, 'everything has arrived now')
})

test('/mcp is rate limited per app', async () => {
  let s; for (let i = 0; i < 125; i++) s = (await call('POST', '/mcp', { token: access, body: { jsonrpc: '2.0', id: 1, method: 'ping' } })).status
  assert.equal(s, 429)
})

test('revoking an app and switching access off both end it', async () => {
  const a = (await call('GET', '/api/state', { token: phone })).j.apps
  assert.ok(a.length >= 1); assert.ok(a.some(x => x.used))
  for (const x of a) await call('DELETE', '/api/apps/' + x.id, { token: phone })
  assert.equal((await rpc(access, 'tools/list')).status, 401)
  const { p, grant } = await signIn(); const t = (await swap(p, grant)).j
  await call('PUT', '/api/mcp', { token: phone, body: { on: false } })
  assert.equal((await rpc(t.access_token, 'tools/list')).status, 401)
  assert.equal((await form('/token', { grant_type: 'refresh_token', refresh_token: t.refresh_token, client_id: p.client_id })).j.error, 'invalid_grant', 'switching off ends every connection')
  await call('PUT', '/api/mcp', { token: phone, body: { on: true } })
  assert.equal((await rpc(t.access_token, 'tools/list')).status, 401)
  assert.deepEqual((await call('GET', '/api/state', { token: phone })).j.apps, [])
  assert.equal((await call('POST', '/api/sync', { token: t.access_token, body: {} })).status, 401)
})

test('wrong codes: a header can’t dodge the limit, a new code starts afresh, and no code survives 50 guesses', async () => {
  const link = (code = 'WRONG-WRONG', headers = {}) => call('POST', '/api/link', { body: { code }, headers }).then(r => r.status)
  store.linkCode(true)
  for (let i = 0; i < 10; i++) assert.equal(await link('WRONG-WRONG', { 'x-forwarded-for': `9.9.9.${i}`, 'cf-connecting-ip': `8.8.8.${i}` }), 403)
  assert.equal(await link(), 429, 'made-up addresses don’t count')
  assert.equal(await link(store.linkCode()), 429, 'not even the right code while it waits')
  store.linkCode(true)
  assert.equal(await link(), 403, 'a new code starts afresh')
  // Behind a proxy that's set up, each address counts on its own, and 50 wrong guesses in all replace the code.
  const s2 = makeServer(store, { slow: 0, trustProxy: '1' }); await new Promise(r => s2.listen(0, '127.0.0.1', r))
  const base = `http://127.0.0.1:${s2.address().port}`, before = store.linkCode()
  for (let i = 0; i < 50; i++) await call('POST', '/api/link', { base, body: { code: 'WRONG-WRONG' }, headers: { 'x-forwarded-for': `9.9.${i >> 3}.${i}` } })
  assert.notEqual(store.linkCode(), before, 'the code was replaced')
  assert.equal((await call('POST', '/api/link', { base, body: { code: before }, headers: { 'x-forwarded-for': '5.5.5.5' } })).status, 403)
  s2.closeAllConnections(); s2.close()
})

test('through a tunnel, a stranger’s wrong codes don’t lock the owner out', async () => {
  const s2 = makeServer(store, { slow: 0, trustProxy: TUNNEL }); await new Promise(r => s2.listen(0, '127.0.0.1', r))
  const base = `http://127.0.0.1:${s2.address().port}`, code = store.linkCode(true)
  const link = (c, ip) => call('POST', '/api/link', { base, body: { code: c }, headers: { 'x-forwarded-for': '172.18.0.9', 'cf-connecting-ip': ip } }).then(r => r.status)
  for (let i = 0; i < 10; i++) assert.equal(await link('WRONG-WRONG', '81.9.9.9'), 403)
  assert.equal(await link(code, '81.9.9.9'), 429, 'the stranger waits')
  assert.equal(await link(code, '81.2.3.4'), 200, 'the owner doesn’t')
  s2.closeAllConnections(); s2.close()
})

test('wrong codes at the sign-in page leave the phone link open, and a new code from the app works', async () => {
  const { p, key } = await (async () => { const c = await register(); const p = params(c.client_id, to); return { p, ...(await open(p)) } })()
  await call('POST', '/api/mcp/code', { token: phone })
  for (let i = 0; i < 10; i++) await form('/authorize', { ...p, key, code: 'AAAAA-AAAAA' })
  const locked = await form('/authorize', { ...p, key, code: 'AAAAA-AAAAA' }); assert.ok(locked.t.includes('approve the sign-in there'))
  assert.equal((await call('POST', '/api/link', { body: { code: store.linkCode() }, headers: {} })).status, 200, 'the other door is open')
  const code = (await call('POST', '/api/mcp/code', { token: phone })).j.code
  assert.equal((await form('/authorize', { ...p, key, code })).status, 302)
})

test('a data folder from the version before keeps working', () => {
  const old = mkdtempSync(join(tmpdir(), 'noop-old-')), db = new DatabaseSync(join(old, 'noop.db'))
  db.exec(`CREATE TABLE meta (k TEXT PRIMARY KEY, v TEXT NOT NULL); CREATE TABLE record (kind TEXT, id TEXT, json TEXT NOT NULL, PRIMARY KEY (kind, id));
    CREATE TABLE app (id TEXT PRIMARY KEY, name TEXT, redirects TEXT, created INTEGER, used INTEGER, approved INTEGER DEFAULT 0);
    CREATE TABLE token (hash TEXT PRIMARY KEY, kind TEXT, app TEXT REFERENCES app(id) ON DELETE CASCADE, name TEXT, created INTEGER, expires INTEGER, extra TEXT);
    INSERT INTO app VALUES ('A', 'Claude', '["https://claude.ai/api/mcp/auth_callback"]', 1, 2, 1); INSERT INTO record VALUES ('day', '2026-12-01', '{"date":"2026-12-01","recovery":50}')`)
  db.close()
  const s = openStore(old)
  assert.ok(s.get("SELECT COUNT(*) n FROM pragma_table_info('app') WHERE name IN ('client', 'host')").n === 2)
  assert.ok(s.fields().has('day.recovery') && !s.fields().has('day.naps'))
  s.close(); rmSync(old, { recursive: true })
})

test('deleting leaves nothing, unlinking ends the phone', async () => {
  await call('DELETE', '/api/data', { token: phone })
  const st = (await call('GET', '/api/state', { token: phone })).j; assert.deepEqual(st.records, {}); assert.deepEqual(st.backups, [])
  await call('DELETE', '/api/link', { token: phone }); assert.equal((await call('GET', '/api/state', { token: phone })).status, 401)
})

test('only real home addresses count as local', async () => {
  const at = async host => { const r = await call('GET', '/.well-known/oauth-protected-resource/mcp', { headers: { 'x-forwarded-host': host } }); return JSON.stringify(r.j ?? r.t) }
  for (const h of ['noop.local', '192.168.1.5:8080', 'localhost:8080', '10.0.0.2']) assert.ok((await at(h)).includes('http://' + h), h)
  for (const h of ['10.evil.com', 'a.local.evil.com', '127.0.0.1.evil.com', 'noop.example.com']) assert.ok((await at(h)).includes('https://' + h), h)
})
