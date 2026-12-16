import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { after, before, test } from 'node:test'
import { makeServer } from './server.mjs'
import { openStore } from './store.mjs'

let dir, store, server, B, phone
const call = async (m, p, { token, body, headers = {}, raw } = {}) => {
  const r = await fetch(B + p, { method: m, redirect: 'manual', headers: { ...body && !raw && { 'content-type': 'application/json' }, ...token && { authorization: 'Bearer ' + token }, ...headers }, body: raw ?? (body && JSON.stringify(body)) })
  const t = await r.text(); let j; try { j = JSON.parse(t) } catch {}
  return { status: r.status, j, t, h: r.headers }
}
const form = (p, o) => call('POST', p, { raw: new URLSearchParams(o).toString(), headers: { 'content-type': 'application/x-www-form-urlencoded' } })
const rpc = (token, method, params = {}, modern = true) => {
  const v = '2026-07-28'
  return call('POST', '/mcp', { token, headers: modern ? { 'mcp-protocol-version': v, 'mcp-method': method, ...params.name && { 'mcp-name': params.name } } : {},
    body: { jsonrpc: '2.0', id: 1, method, params: modern ? { ...params, _meta: { 'io.modelcontextprotocol/protocolVersion': v, 'io.modelcontextprotocol/clientCapabilities': {} } } : params } })
}
before(async () => {
  dir = mkdtempSync(join(tmpdir(), 'noop-')); store = openStore(dir); server = makeServer(store, {})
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

test('records are stored, replaced and dropped', async () => {
  const put = []
  for (let i = 0; i < 40; i++) {
    const date = new Date(Date.UTC(2026, 10, 1 + i)).toISOString().slice(0, 10)
    put.push({ kind: 'day', id: date, data: { date, recovery: 40 + i, strain: 50, asleep_min: 420 + i, heart_by_hour: Array(24).fill(60) } })
    put.push({ kind: 'note', id: date, data: { date, yes: i % 4 ? [] : ['Alcohol'], no: i % 4 ? ['Alcohol'] : [] } })
  }
  put.push({ kind: 'workout', id: '2026-12-01T18:00 running', data: { start: '2026-12-01T18:00', sport: 'Running', minutes: 40 } }, { kind: 'workout', id: '2026-12-10T18:00 yoga', data: { start: '2026-12-10T18:00', sport: 'Yoga', minutes: 30 } })
  assert.equal((await call('POST', '/api/sync', { token: phone, body: { put } })).j.stored, 82)
  await call('POST', '/api/sync', { token: phone, body: { put: [{ kind: 'day', id: '2026-12-10', data: { date: '2026-12-10', recovery: 99 } }], drop: [{ kind: 'workout', id: '2026-12-10T18:00 yoga' }] } })
  const s = (await call('GET', '/api/state', { token: phone })).j
  assert.deepEqual(s.records, { day: 40, note: 40, workout: 1 })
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
async function signIn(redirect = to, use = redirect) {
  const c = (await call('POST', '/register', { body: { client_name: 'Claude <b>', redirect_uris: [redirect] } })).j
  const p = { client_id: c.client_id, redirect_uri: use, response_type: 'code', code_challenge: challenge, code_challenge_method: 'S256', state: 'abc', resource: B + '/mcp' }
  const page = await call('GET', '/authorize?' + new URLSearchParams(p))
  assert.equal(page.status, 200); assert.ok(!page.t.includes('<b>,') && page.t.includes('&#60;b&#62;'))
  const code = (await call('POST', '/api/mcp/code', { token: phone })).j.code
  const bad = await form('/authorize', { ...p, code: 'AAAAA-AAAAA' }); assert.equal(bad.status, 400)
  const r = await form('/authorize', { ...p, code }); assert.equal(r.status, 302)
  const u = new URL(r.h.get('location')); assert.equal(u.searchParams.get('state'), 'abc'); assert.equal(u.searchParams.get('iss'), B)
  assert.equal((await form('/authorize', { ...p, code })).status, 400, 'an access code works once')
  return { p, grant: u.searchParams.get('code'), at: u }
}

test('AI access is off until it’s switched on', async () => {
  for (const [m, p] of [['POST', '/mcp'], ['GET', '/.well-known/oauth-protected-resource/mcp'], ['POST', '/register']]) assert.equal((await call(m, p, { body: m === 'POST' ? {} : undefined })).status, 404)
  await call('PUT', '/api/mcp', { token: phone, body: { on: true } })
  const r = await call('POST', '/mcp', { body: {} }); assert.equal(r.status, 401)
  const meta = /resource_metadata="([^"]+)"/.exec(r.h.get('www-authenticate'))[1]
  assert.equal((await (await fetch(meta)).json()).resource, B + '/mcp')
  assert.equal((await call('GET', '/mcp')).status, 405)
})

let access, refresh
test('signing in an AI app', async () => {
  const { p, grant } = await signIn()
  const swap = { grant_type: 'authorization_code', code: grant, client_id: p.client_id, redirect_uri: to, code_verifier: verifier }
  const t = await form('/token', swap); assert.equal(t.status, 200); ({ access_token: access, refresh_token: refresh } = t.j)
  assert.equal((await form('/token', swap)).j.error, 'invalid_grant', 'a grant works once')
  const n = await form('/token', { grant_type: 'refresh_token', refresh_token: refresh, client_id: p.client_id }); assert.equal(n.status, 200)
  access = n.j.access_token
  const x = await signIn(); assert.equal((await form('/token', { ...swap, client_id: x.p.client_id, code: x.grant, code_verifier: 'wrong' })).j.error, 'invalid_grant')
})

test('a local app may use any port, a stranger’s address is never followed', async () => {
  assert.equal((await signIn('http://localhost/callback', 'http://localhost:3118/callback')).at.port, '3118')
  const c = (await call('POST', '/register', { body: { redirect_uris: [to] } })).j
  const r = await call('GET', '/authorize?' + new URLSearchParams({ client_id: c.client_id, redirect_uri: 'https://evil.example/x', response_type: 'code' }))
  assert.equal(r.status, 400); assert.equal(r.h.get('location'), null)
  assert.equal((await call('POST', '/register', { body: { redirect_uris: ['http://evil.example/x'] } })).status, 400)
  assert.equal((await call('POST', '/register', { body: { redirect_uris: ['javascript:alert(1)'] } })).status, 400)
})

test('the new MCP version', async () => {
  const d = (await rpc(access, 'server/discover')).j.result
  assert.ok(d.supportedVersions.includes('2026-07-28')); assert.equal(d.resultType, 'complete'); assert.ok(d.ttlMs && d.cacheScope)
  const l = (await rpc(access, 'tools/list')).j.result.tools
  assert.ok(l.length >= 6 && l.every(t => t.annotations.readOnlyHint && t.inputSchema.type === 'object' && !('run' in t)))
  const t = (await rpc(access, 'tools/call', { name: 'get_today', arguments: {} })).j.result.structuredContent
  assert.equal(t.today.recovery, 99); assert.equal(t.today.heart_by_hour, undefined)
  assert.equal((await rpc(access, 'nope')).status, 404)
  const bad = await call('POST', '/mcp', { token: access, body: { jsonrpc: '2.0', id: 1, method: 'tools/list', params: { _meta: { 'io.modelcontextprotocol/protocolVersion': '1900-01-01' } } } })
  assert.equal(bad.status, 400); assert.equal(bad.j.error.code, -32022)
  const mis = await call('POST', '/mcp', { token: access, headers: { 'mcp-protocol-version': '2026-07-28', 'mcp-method': 'ping' }, body: { jsonrpc: '2.0', id: 1, method: 'tools/list', params: { _meta: { 'io.modelcontextprotocol/protocolVersion': '2026-07-28' } } } })
  assert.equal(mis.j.error.code, -32020)
})

test('the earlier MCP versions', async () => {
  const i = await rpc(access, 'initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'x', version: '1' } }, false)
  assert.equal(i.j.result.protocolVersion, '2025-06-18')
  assert.equal((await call('POST', '/mcp', { token: access, body: { jsonrpc: '2.0', method: 'notifications/initialized' } })).status, 202)
  assert.equal((await rpc(access, 'tools/list', {}, false)).j.result.resultType, undefined)
})

test('the tools answer from what was synced', async () => {
  const use = async (name, a = {}) => (await rpc(access, 'tools/call', { name, arguments: a })).j.result
  assert.equal((await use('get_days', { from: '2026-12-01', to: '2026-12-03' })).structuredContent.days.length, 3)
  assert.equal((await use('get_days', { from: '2020-01-01', to: '2026-12-03' })).isError, true)
  assert.equal((await use('get_days', { from: "' OR 1=1", to: 'x' })).isError, true)
  const t = (await use('get_trend', { metric: 'recovery', from: '2026-11-01', to: '2026-12-10', by: 'month' })).structuredContent.periods
  assert.deepEqual(t.map(x => [x.month, x.average, x.days]), [['2026-11', 54.5, 30], ['2026-12', 76.5, 10]])
  assert.equal((await use('get_workouts', { from: '2026-12-01', to: '2026-12-01' })).structuredContent.count, 1)
  assert.equal((await use('get_heart_rate', { date: '2026-12-01' })).structuredContent.hours.length, 24)
  const h = (await use('get_habits')).structuredContent.habits[0]
  assert.equal(h.habit, 'Alcohol'); assert.equal(h.days_with, 10); assert.equal(h.days_without, 30)
})

test('revoking an app and switching access off both end it', async () => {
  const a = (await call('GET', '/api/state', { token: phone })).j.apps
  assert.ok(a.length >= 1); assert.ok(a.some(x => x.used))
  await call('PUT', '/api/mcp', { token: phone, body: { on: false } }); assert.equal((await rpc(access, 'tools/list')).status, 404)
  await call('PUT', '/api/mcp', { token: phone, body: { on: true } }); assert.equal((await rpc(access, 'tools/list')).status, 200)
  for (const x of a) await call('DELETE', '/api/apps/' + x.id, { token: phone })
  assert.equal((await rpc(access, 'tools/list')).status, 401)
  assert.equal((await call('POST', '/api/sync', { token: access, body: {} })).status, 401)
})

test('guessing codes is cut short, deleting leaves nothing', async () => {
  let s; for (let i = 0; i < 12; i++) s = (await call('POST', '/api/link', { body: { code: 'AAAAA-AAAA' + i } })).status
  assert.equal(s, 429)
  await call('DELETE', '/api/data', { token: phone })
  const st = (await call('GET', '/api/state', { token: phone })).j; assert.deepEqual(st.records, {}); assert.deepEqual(st.backups, [])
  await call('DELETE', '/api/link', { token: phone }); assert.equal((await call('GET', '/api/state', { token: phone })).status, 401)
})

test('wrong codes at one door leave the other open, and other addresses too', async () => {
  const server = makeServer(store, {}); await new Promise(r => server.listen(0, '127.0.0.1', r))
  const link = (who, code = 'WRONG-WRONG') => fetch(`http://127.0.0.1:${server.address().port}/api/link`, { method: 'POST', headers: { 'content-type': 'application/json', 'cf-connecting-ip': who }, body: JSON.stringify({ code }) }).then(r => r.status)
  for (let i = 0; i < 10; i++) assert.equal(await link('1.1.1.1'), 403)
  assert.equal(await link('1.1.1.1'), 429)
  assert.equal(await link('2.2.2.2', store.linkCode()), 200)
  server.closeAllConnections(); server.close()
})

test('only real home addresses count as local', async () => {
  const at = async host => { const r = await call('GET', '/.well-known/oauth-protected-resource/mcp', { headers: { 'x-forwarded-host': host } }); return JSON.stringify(r.j ?? r.t) }
  store.setMeta('mcp', 'on')
  for (const h of ['noop.local', '192.168.1.5:8080', 'localhost:8080', '10.0.0.2']) assert.ok((await at(h)).includes('http://' + h), h)
  for (const h of ['10.evil.com', 'a.local.evil.com', '127.0.0.1.evil.com', 'noop.example.com']) assert.ok((await at(h)).includes('https://' + h), h)
})
