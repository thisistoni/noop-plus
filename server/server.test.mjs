import assert from 'node:assert/strict'
import { createHash, generateKeyPairSync, randomUUID, sign as signWith } from 'node:crypto'
import { createServer } from 'node:http'
import { mkdtempSync, readdirSync, rmSync } from 'node:fs'
import { connect } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { after, before, test } from 'node:test'
import { hookConfig, sign, webhook } from './hook.mjs'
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
  assert.equal(as.client_id_metadata_document_supported, true); assert.deepEqual(as.token_endpoint_auth_methods_supported, ['none', 'private_key_jwt'])
  assert.deepEqual(as.token_endpoint_auth_signing_alg_values_supported, ['RS256', 'ES256'])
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

// Shaped like ChatGPT's document: it prefers a signed note (private_key_jwt) and also offers PKCE alone.
const rsa = generateKeyPairSync('rsa', { modulusLength: 2048 }), ec = generateKeyPairSync('ec', { namedCurve: 'P-256' }), other = generateKeyPairSync('rsa', { modulusLength: 2048 })
const jwk = (k, kid, alg) => ({ ...k.publicKey.export({ format: 'jwk' }), kid, alg, use: 'sig' })
const b64 = o => Buffer.from(JSON.stringify(o)).toString('base64url')
const note = (claims, { k = rsa, kid = 'r1', alg = 'RS256' } = {}) => {
  const data = b64({ alg, kid, typ: 'JWT' }) + '.' + b64(claims)
  return data + '.' + signWith('sha256', Buffer.from(data), alg === 'ES256' ? { key: k.privateKey, dsaEncoding: 'ieee-p1363' } : k.privateKey).toString('base64url')
}
const chat = 'https://chat.example/oauth/client.json', back = 'https://chat.example/connector_platform_oauth_redirect'
const chatDoc = (o = {}) => ({ client_id: chat, client_uri: 'https://chat.example/', redirect_uris: [back], client_name: 'Chat Example', token_endpoint_auth_method: 'private_key_jwt',
  token_endpoint_auth_methods_supported: ['none', 'private_key_jwt'], grant_types: ['authorization_code', 'refresh_token', 'urn:ietf:params:oauth:grant-type:jwt-bearer'], response_types: ['code'],
  token_endpoint_auth_signing_alg: 'RS256', jwks_uri: 'https://chat.example/oauth/jwks.json', ...o })
docs['https://chat.example/oauth/jwks.json'] = { keys: [jwk(rsa, 'r1', 'RS256'), jwk(ec, 'e1', 'ES256')] }
const claimsFor = (client, o = {}) => ({ iss: client, sub: client, aud: B + '/token', exp: Math.floor(Date.now() / 1000) + 300, iat: Math.floor(Date.now() / 1000), jti: randomUUID(), ...o })
const signed = (client_assertion, o = {}) => ({ client_assertion_type: 'urn:ietf:params:oauth:client-assertion-type:jwt-bearer', client_assertion, ...o })
/** Through /authorize, Approve on the phone, and back with a code. */
async function approved(p, name) {
  const { wait } = await open(p), ask = (await call('GET', '/api/asks', { token: phone })).j.asks.find(a => a.name === name)
  await call('POST', `/api/asks/${ask.id}`, { token: phone, body: { approve: true } })
  const u = new URL((await call('GET', wait)).h.get('location')); assert.equal(u.searchParams.get('iss'), B)
  return u.searchParams.get('code')
}
const swapAs = (p, grant, extra) => form('/token', { grant_type: 'authorization_code', code: grant, client_id: p.client_id, redirect_uri: p.redirect_uri, code_verifier: verifier, resource: B + '/mcp', ...extra })

test('an app that proves itself with a signed note, like ChatGPT', async () => {
  docs[chat] = chatDoc()
  const p = { ...params(chat, back), scope: 'read' }, grant = await approved(p, 'Chat Example')
  const refused = { 'another key': note(claimsFor(chat), { k: other }), 'another audience': note(claimsFor(chat, { aud: 'https://elsewhere.example/token' })),
    'run out': note(claimsFor(chat, { exp: Math.floor(Date.now() / 1000) - 5 })), 'good for days': note(claimsFor(chat, { exp: Math.floor(Date.now() / 1000) + 3 * 86400 })),
    'another sender': note(claimsFor(chat, { iss: 'https://evil.example/client.json' })), 'another subject': note(claimsFor(chat, { sub: 'someone' })),
    'no signature': note(claimsFor(chat)).replace(/\.[^.]+$/, '.'), 'alg none': b64({ alg: 'none' }) + '.' + b64(claimsFor(chat)) + '.x' }
  for (const [why, jwt] of Object.entries(refused)) {
    const r = await swapAs(p, grant, signed(jwt)); assert.equal(r.status, 401, why); assert.equal(r.j.error, 'invalid_client', why)
  }
  assert.equal((await swapAs(p, grant, signed(note(claimsFor(chat)), { client_assertion_type: 'urn:other' }))).status, 401, 'another kind of assertion')
  const first = note(claimsFor(chat)), t = await swapAs(p, grant, signed(first))
  assert.equal(t.status, 200, 'a refused note doesn’t spend the code'); assert.equal(t.j.scope, 'read')
  assert.equal((await rpc(t.j.access_token, 'tools/list')).status, 200)
  const again = await form('/token', { grant_type: 'refresh_token', refresh_token: t.j.refresh_token, client_id: chat, ...signed(first) })
  assert.equal(again.status, 401, 'a note works once')
  const es = note(claimsFor(chat, { aud: B }), { k: ec, kid: 'e1', alg: 'ES256' })
  const n = await form('/token', { grant_type: 'refresh_token', refresh_token: t.j.refresh_token, ...signed(es) })
  assert.equal(n.status, 200, 'ES256, our issuer as audience, and the note standing in for client_id')
  // The same app without a note: its document offers none, so PKCE alone is enough.
  const plain = await swapAs(p, await approved(p, 'Chat Example')); assert.equal(plain.status, 200)
  assert.equal((await form('/token', { grant_type: 'refresh_token', refresh_token: plain.j.refresh_token, client_id: chat })).status, 200)
  assert.equal((await call('GET', '/api/state', { token: phone })).j.apps.filter(a => a.name === 'Chat Example').length, 1)
})

test('an app whose document allows only a signed note needs one, and secrets are never offered', async () => {
  const id = 'https://strict.example/client.json', to2 = 'https://strict.example/back'
  docs[id] = chatDoc({ client_id: id, client_name: 'Strict', redirect_uris: [to2], token_endpoint_auth_methods_supported: ['private_key_jwt'] })
  const p = params(id, to2), grant = await approved(p, 'Strict')
  assert.equal((await swapAs(p, grant)).j.error, 'invalid_client', 'no note')
  assert.equal((await swapAs(p, grant, signed(note(claimsFor(id))))).status, 200)
  const page = async (m, i) => { docs[i] = { client_id: i, client_name: 'X', redirect_uris: [to2], ...m }; return call('GET', '/authorize?' + new URLSearchParams(params(i, to2))) }
  for (const [m, i] of [[{ token_endpoint_auth_method: 'client_secret_basic' }, 'https://secret.example/a'], [{ token_endpoint_auth_method: 'client_secret_post', token_endpoint_auth_methods_supported: ['client_secret_post', 'client_secret_basic'] }, 'https://secret.example/b'],
    [{ token_endpoint_auth_method: 'private_key_jwt' }, 'https://secret.example/no-keys']]) {
    const r = await page(m, i); assert.equal(r.status, 400, i); assert.ok(r.t.includes('signs in a way Noop+ doesn’t offer'), i)
  }
  // Claude's document says none, so a note from it is refused rather than taken on trust.
  const claudeId = 'https://claude.ai/oauth/claude-code-client-metadata'
  assert.equal((await form('/token', { grant_type: 'refresh_token', refresh_token: 'x', client_id: claudeId, ...signed(note(claimsFor(claudeId))) })).status, 401)
  assert.equal((await form('/token', { grant_type: 'refresh_token', refresh_token: 'x', ...signed(note(claimsFor('https://unknown.example/c'))) })).j.error, 'invalid_client')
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

test('once the phone is linked, wrong codes don’t open the link again', async () => {
  const s2 = makeServer(store, { slow: 0, trustProxy: '1' }); await new Promise(r => s2.listen(0, '127.0.0.1', r))
  const base = `http://127.0.0.1:${s2.address().port}`, lines = [], log = console.log; store.setMeta('code', null)
  console.log = l => lines.push(l)
  try { for (let i = 0; i < 60; i++) assert.equal((await call('POST', '/api/link', { base, body: { code: 'WRONG-WRONG' }, headers: { 'x-forwarded-for': `9.8.${i >> 3}.${i}` } })).status, 403) }
  finally { console.log = log }
  assert.equal(store.meta('code'), undefined, 'no new code'); assert.deepEqual(lines, [], 'and none in the log')
  s2.closeAllConnections(); s2.close()
})

/** Sends headers and a little of a body, then nothing. Resolves with how long the server kept it open, and what it said. */
const unfinished = (port, head, sent = 'x', stop = 3000) => new Promise(done => {
  const t = Date.now(), so = connect(port, '127.0.0.1', () => so.write(head + sent)); let got = ''
  so.on('data', x => got += x); so.on('error', () => {}); so.on('close', () => done({ ms: Date.now() - t, got }))
  const end = setTimeout(() => so.destroy(), stop); so.on('close', () => clearTimeout(end))
})
test('without a token a request reads a few KB at most and has seconds to arrive, the phone’s backup has its time', async () => {
  const s2 = makeServer(store, { slow: 0, wait: 300 }); await new Promise(r => s2.listen(0, '127.0.0.1', r))
  const base = `http://127.0.0.1:${s2.address().port}`, port = s2.address().port, big = n => JSON.stringify({ code: 'x'.repeat(n) })
  assert.equal((await call('POST', '/api/link', { base, raw: big(3000), headers: { 'content-type': 'application/json' } })).status, 413)
  assert.equal((await call('POST', '/register', { base, raw: JSON.stringify({ redirect_uris: ['https://a.example/cb'], client_name: 'x'.repeat(9000) }), headers: { 'content-type': 'application/json' } })).status, 413)
  assert.equal((await form('/token', { grant_type: 'refresh_token', refresh_token: 'x'.repeat(9000) })).status, 413)
  assert.equal((await call('POST', '/register', { base, body: { redirect_uris: Array(10).fill('https://a.example/' + 'c'.repeat(450)), client_name: 'Claude' } })).status, 201, 'a real one fits')
  for (const path of ['/api/link', '/register', '/api/sync', '/nothing']) {
    const r = await unfinished(port, `POST ${path} HTTP/1.1\r\nHost: x\r\nContent-Type: application/json\r\nContent-Length: 1000\r\n\r\n`)
    assert.ok(r.ms < 2000, `${path} closed after ${r.ms} ms`)
  }
  assert.ok((await unfinished(port, 'POST /api/link HTTP/1.1\r\nHost: x\r\n', '')).ms < 2000, 'headers that never end, too')
  const token = store.issue('phone'), r = await unfinished(port, `PUT /api/backup?id=slow-upload-1&at=0 HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer ${token}\r\nContent-Length: 1000\r\n\r\n`, 'x', 1500)
  assert.ok(r.ms >= 1400 && !r.got, 'a slow backup piece from the phone isn’t cut off')
  store.run('DELETE FROM token WHERE hash = ?', createHash('sha256').update(token).digest('hex'))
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
  await call('PUT', '/api/backup?id=cut-short-1&at=0', { token: phone, raw: 'half a backup' })
  await call('DELETE', '/api/data', { token: phone })
  const st = (await call('GET', '/api/state', { token: phone })).j; assert.deepEqual(st.records, {}); assert.deepEqual(st.backups, [])
  assert.deepEqual(readdirSync(join(dir, 'backups')), [], 'no piece of an upload stays either')
  await call('DELETE', '/api/link', { token: phone }); assert.equal((await call('GET', '/api/state', { token: phone })).status, 401)
})

test('only real home addresses count as local', async () => {
  const at = async host => { const r = await call('GET', '/.well-known/oauth-protected-resource/mcp', { headers: { 'x-forwarded-host': host } }); return JSON.stringify(r.j ?? r.t) }
  for (const h of ['noop.local', '192.168.1.5:8080', 'localhost:8080', '10.0.0.2']) assert.ok((await at(h)).includes('http://' + h), h)
  for (const h of ['10.evil.com', 'a.local.evil.com', '127.0.0.1.evil.com', 'noop.example.com']) assert.ok((await at(h)).includes('https://' + h), h)
})

// MARK: Webhooks

const SECRET = 'whsec_' + Buffer.alloc(32, 7).toString('base64'), KEY = Buffer.alloc(32, 7)
const until = async f => { for (let i = 0; i < 300 && !f(); i++) await new Promise(r => setTimeout(r, 10)) }
const vienna = (n = 0) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Vienna' }).format(Date.now() + n * 864e5)
/** Something like Home Assistant: keeps what arrives, and answers with the status `answer` gives for the nth request. */
async function receiver(answer = () => 200) {
  const got = [], s = createServer((q, r) => { let b = ''; q.on('data', x => b += x); q.on('end', () => { got.push({ h: q.headers, body: b }); r.writeHead(answer(got.length)).end() }) })
  await new Promise(r => s.listen(0, '127.0.0.1', r))
  return { got, url: `http://127.0.0.1:${s.address().port}/hook`, close: () => { s.closeAllConnections(); s.close() } }
}
/** A server with its own data folder and a linked phone. Give `at` to start again on the same folder. */
async function hooked(o = {}, at = mkdtempSync(join(tmpdir(), 'noop-hook-'))) {
  const st = openStore(at), sv = makeServer(st, { slow: 0, ...o.hook !== undefined ? { hook: o.hook(st) } : {} })
  await new Promise(r => sv.listen(0, '127.0.0.1', r))
  const base = `http://127.0.0.1:${sv.address().port}`, token = st.issue('phone')
  const sync = put => call('POST', '/api/sync', { base, token, body: { put } })
  return { st, at, sync, close: (keep = false) => { sv.closeAllConnections(); sv.close(); st.close(); if (!keep) rmSync(at, { recursive: true }) } }
}
const dayOf = (date, x = {}) => ({ kind: 'day', id: date, data: { date, strain: 30, hrv_ms: 55, ...x } })
const TZ = { kind: 'profile', id: 'me', data: { tz: 'Europe/Vienna' } }, FIRST = [TZ, dayOf('2021-03-01', { recovery: 50 })]     // a first sync, which is silent

test('the webhook signature matches the Standard Webhooks example', () => {
  const key = Buffer.from('MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw', 'base64')
  assert.equal(sign(key, 'msg_p5jXN8AQM9LWM0D4loKWxJek', 1614265330, '{"test": 2432232314}'), 'v1,g0hM9SsE+OTPJTGt/tmIKtSyZlE3uFJELVlNIOLJ1OE=')
})

test('webhooks are off by default, and plain http to a public address or a short secret turns them off with a line in the log', async () => {
  const lines = [], warn = l => lines.push(l)
  assert.equal(hookConfig(undefined, SECRET, warn), null); assert.equal(lines.length, 0, 'unset is silent')
  for (const [u, s, why] of [['https://ha.example/x', undefined, /WEBHOOK_SECRET isn’t/], ['https://ha.example/x', 'short', /too short/], ['https://ha.example/x', 'whsec_' + 'x'.repeat(20), /too short/],
    ['http://8.8.8.8/hook', SECRET, /Use https/], ['http://[2606:4700::1]/hook', SECRET, /Use https/], ['ftp://ha.example/x', SECRET, /http or https/], ['nonsense', SECRET, /isn’t an address/]]) {
    assert.equal(hookConfig(u, s, warn), null, u); assert.match(lines.at(-1), why)
  }
  assert.ok(!lines.join().includes(SECRET.slice(6)), 'the secret never shows')
  for (const u of ['https://ha.example/api/webhook/x', 'http://192.168.1.5:8123/api/webhook/x', 'http://homeassistant.local:8123/x', 'http://n8n:5678/webhook/x']) assert.ok(hookConfig(u, SECRET, warn), u)
  const x = await hooked()     // no option: from the environment, which the tests leave unset
  await x.sync(FIRST); await x.sync([dayOf(vienna(), { recovery: 70, sleep_score: 80 })])
  assert.deepEqual(x.st.all('SELECT * FROM hook'), []); assert.equal(x.st.meta('hook-days'), undefined)
  x.close()
})

test('a webhook says a day is ready once, signed, and later only when a score really changed', async () => {
  const rx = await receiver(), x = await hooked({ hook: st => webhook(st, { url: rx.url, secret: SECRET, settle: 0 }) }), today = vienna()
  await x.sync([TZ, dayOf('2021-03-01', { recovery: 50, sleep_score: 60 }), dayOf(today)])
  await x.sync([dayOf('2021-03-02', { recovery: 50, sleep_score: 60 }), dayOf(today)])
  await new Promise(r => setTimeout(r, 100)); assert.equal(rx.got.length, 0, 'no scores yet, and old days never count')
  await x.sync([dayOf(today, { recovery: 70, sleep_score: 80 })]); await until(() => rx.got.length)
  const { h, body } = rx.got[0], b = JSON.parse(body)
  assert.deepEqual(Object.keys(b), ['event', 'id', 'time', 'date', 'recovery', 'sleep_score']); assert.deepEqual([b.event, b.date, b.recovery, b.sleep_score], ['day.ready', today, 70, 80])
  assert.equal(h['webhook-id'], b.id); assert.match(b.id, /^msg_/); assert.ok(Math.abs(Number(h['webhook-timestamp']) - Date.now() / 1000) < 5)
  assert.equal(h['webhook-signature'], sign(KEY, b.id, h['webhook-timestamp'], body)); assert.equal(h['content-type'], 'application/json')
  for (let i = 0; i < 3; i++) await x.sync([dayOf(today, { recovery: 70, sleep_score: 80, strain: 40 + i, hrv_ms: 60 + i })])
  await new Promise(r => setTimeout(r, 100)); assert.equal(rx.got.length, 1, 'sent once: strain and other readings don’t count')
  await x.sync([dayOf(today, { recovery: 72, sleep_score: 80 })]); await until(() => rx.got.length > 1)
  assert.deepEqual(JSON.parse(rx.got[1].body).event, 'day.changed'); assert.notEqual(rx.got[1].h['webhook-id'], b.id)
  x.close(); rx.close()
})

test('a first sync is silent, and many syncs in a row send one webhook', async () => {
  const rx = await receiver(), x = await hooked({ hook: st => webhook(st, { url: rx.url, secret: SECRET, settle: 150 }) })
  await x.sync([TZ, dayOf(vienna(-1), { recovery: 60, sleep_score: 70 }), dayOf(vienna(), { recovery: 70, sleep_score: 80 })])
  await x.sync([dayOf(vienna(), { recovery: 70, sleep_score: 80 })])
  await new Promise(r => setTimeout(r, 300)); assert.equal(rx.got.length, 0, 'a first sync or a restore only notes what’s there')
  for (const r of [71, 72, 73]) await x.sync([dayOf(vienna(), { recovery: r, sleep_score: 80 })])
  await new Promise(r => setTimeout(r, 400))
  assert.equal(rx.got.length, 1); assert.deepEqual([JSON.parse(rx.got[0].body).event, JSON.parse(rx.got[0].body).recovery], ['day.changed', 73])
  x.close(); rx.close()
})

test('a failed webhook is tried again after a restart with the same id, and gives up with one line', async () => {
  let down = true
  const rx = await receiver(() => down ? 500 : 204), make = st => webhook(st, { url: rx.url, secret: SECRET, settle: 0, pauses: [200] })
  const a = await hooked({ hook: make })
  await a.sync(FIRST); await a.sync([dayOf(vienna(), { recovery: 70, sleep_score: 80 })]); await until(() => rx.got.length)
  await until(() => a.st.get('SELECT tries FROM hook')?.tries === 1)
  a.close(true); down = false
  const b = await hooked({ hook: make }, a.at)
  await until(() => rx.got.length > 1)
  assert.equal(rx.got[1].h['webhook-id'], rx.got[0].h['webhook-id'], 'the receiver can tell it’s the same event'); assert.equal(rx.got[1].body, rx.got[0].body)
  await until(() => !b.st.get('SELECT * FROM hook')); assert.equal(b.st.get('SELECT * FROM hook'), undefined)
  b.close(); down = true
  const lines = [], c = await hooked({ hook: st => webhook(st, { url: rx.url, secret: SECRET, settle: 0, pauses: [20, 20], warn: l => lines.push(l) }) })
  await c.sync(FIRST); await c.sync([dayOf(vienna(), { recovery: 70, sleep_score: 80 })])
  await until(() => lines.length); await new Promise(r => setTimeout(r, 100))
  assert.equal(rx.got.length, 5); assert.equal(lines.length, 1); assert.match(lines[0], /^Webhook to 127\.0\.0\.1:\d+ gave up on day\.ready for \d{4}-\d{2}-\d{2} after 3 tries: it answered 500\.$/)
  c.close(); rx.close()
})

test('an older webhook never arrives after a newer one for the same day', async () => {
  // It fails once and waits; meanwhile the score changes. The receiver must end with the new score.
  const rx = await receiver(n => n === 1 ? 500 : 204), x = await hooked({ hook: st => webhook(st, { url: rx.url, secret: SECRET, settle: 0, pauses: [300] }) })
  await x.sync(FIRST); await x.sync([dayOf(vienna(), { recovery: 50, sleep_score: 60 })]); await until(() => x.st.get('SELECT tries FROM hook')?.tries === 1)
  await x.sync([dayOf(vienna(), { recovery: 80, sleep_score: 60 })]); await new Promise(r => setTimeout(r, 600))
  const got = rx.got.map(g => JSON.parse(g.body))
  assert.deepEqual(got.map(b => [b.event, b.recovery]), [['day.ready', 50], ['day.ready', 80]], 'the receiver never had day.ready, so the new one says so')
  assert.notEqual(got[1].id, got[0].id, 'a new id, so a receiver that saw the first one doesn’t skip it'); x.close(); rx.close()
  // A change while the first one is on its way goes out after it.
  let hold; const slow = createServer((q, r) => { q.resume(); q.on('end', () => (hold ??= r) === r && got2.length === 0 ? setTimeout(() => r.writeHead(204).end(), 200) : r.writeHead(204).end()); q.on('data', b => got2.push(JSON.parse(b))) }), got2 = []
  await new Promise(r => slow.listen(0, '127.0.0.1', r))
  const y = await hooked({ hook: st => webhook(st, { url: `http://127.0.0.1:${slow.address().port}/`, secret: SECRET, settle: 0 }) })
  await y.sync(FIRST); await y.sync([dayOf(vienna(), { recovery: 50, sleep_score: 60 })]); await until(() => got2.length)
  await y.sync([dayOf(vienna(), { recovery: 80, sleep_score: 60 })]); await until(() => got2.length > 1)
  assert.deepEqual(got2.map(b => [b.event, b.recovery]), [['day.ready', 50], ['day.changed', 80]])
  y.close(); slow.closeAllConnections(); slow.close()
})

test('a webhook gives up at once on 401 or 410, retries 408 and 429, and says why when nobody answers', async () => {
  for (const [code, want] of [[410, 1], [401, 1], [429, 2], [408, 2]]) {
    const lines = [], rx = await receiver(n => n === 1 ? code : 204), x = await hooked({ hook: st => webhook(st, { url: rx.url, secret: SECRET, settle: 0, pauses: [20], warn: l => lines.push(l) }) })
    await x.sync(FIRST); await x.sync([dayOf(vienna(), { recovery: 70 })]); await until(() => !x.st.get('SELECT * FROM hook') && rx.got.length)
    await new Promise(r => setTimeout(r, 60)); assert.equal(rx.got.length, want, String(code))
    if (want === 1) assert.match(lines[0], new RegExp(`after 1 try: it answered ${code}\\.$`))
    x.close(); rx.close()
  }
  // Nothing listens: on a name with an IPv4 and an IPv6 address the error has no message of its own.
  const free = createServer(); await new Promise(r => free.listen(0, '127.0.0.1', r)); const port = free.address().port; free.close()
  const lines = [], x = await hooked({ hook: st => webhook(st, { url: `http://localhost:${port}/`, secret: SECRET, settle: 0, pauses: [], warn: l => lines.push(l) }) })
  await x.sync(FIRST); await x.sync([dayOf(vienna(), { recovery: 70 })]); await until(() => lines.length)
  assert.match(lines[0], /after 1 try: \w+\.$/); assert.doesNotMatch(lines[0], /: \.$/); x.close()
})

test('a receiver that answers a byte at a time is cut off after the timeout', async () => {
  const drip = createServer({}, () => {}); drip.on('connection', so => { so.write('HTTP/1.1 200 OK\r\nX-Slow: '); const t = setInterval(() => so.write('x'), 50); so.on('close', () => clearInterval(t)); so.on('error', () => {}) })
  await new Promise(r => drip.listen(0, '127.0.0.1', r))
  const lines = [], x = await hooked({ hook: st => webhook(st, { url: `http://127.0.0.1:${drip.address().port}/`, secret: SECRET, settle: 0, pauses: [], timeout: 300, warn: l => lines.push(l) }) })
  await x.sync(FIRST); await x.sync([dayOf(vienna(), { recovery: 70 })]); await until(() => lines.length)
  assert.match(lines[0] ?? '', /no answer in time\.$/); x.close(); drip.closeAllConnections(); drip.close()
})

test('a busy database during a webhook is a line in the log and a later try, not a crash', async () => {
  const lines = [], rx = await receiver(), x = await hooked({ hook: st => {
    let n = 0; const run = st.run, get = st.get, busy = () => Object.assign(new Error('database is locked'), { code: 'ERR_SQLITE_ERROR' })
    st.run = (sql, ...a) => { if (sql.startsWith('DELETE FROM hook') && !n++) throw busy(); return run(sql, ...a) }            // in the promise after sending
    st.get = (sql, ...a) => { if (sql.includes('ORDER BY next') && n === 1 && !st.once) { st.once = 1; throw busy() } return get(sql, ...a) }   // in the timer
    return webhook(st, { url: rx.url, secret: SECRET, settle: 0, pauses: [50], warn: l => lines.push(l) })
  } })
  await x.sync(FIRST); await x.sync([dayOf(vienna(), { recovery: 70 })])
  await until(() => rx.got.length > 1 && !x.st.get('SELECT * FROM hook'))
  assert.equal(rx.got.length, 2, 'sent again, with the same id'); assert.equal(rx.got[1].h['webhook-id'], rx.got[0].h['webhook-id'])
  assert.ok(lines.length >= 1 && lines.every(l => /waits: database is locked\.$/.test(l)), lines.join('\n')); x.close(); rx.close()
})

test('plain http goes to a home network only, however the address is written', async () => {
  const lines = [], warn = l => lines.push(l)
  for (const u of ['http://[::ffff:808:808]/', 'http://[::ffff:8.8.8.8]/', 'http://[64:ff9b::808:808]/', 'http://[2002:808:808::1]/', 'http://[2001:0::1]/', 'http://192.88.99.1/', 'http://198.18.0.1/', 'http://[::]/'])
    assert.equal(hookConfig(u, SECRET, warn), null, u)
  for (const u of ['http://[::ffff:192.168.1.5]:8123/x', 'http://[fd7a:115c:a1e0::1]/x', 'http://100.101.1.2/x', 'http://172.18.0.4:5678/x', 'http://[fe80::1]/x'])
    assert.ok(hookConfig(u, SECRET, warn), u)
  assert.ok(!isPublic('::ffff:808:808') && !isPublic('64:ff9b::808:808'), 'and the check for AI apps’ addresses still counts those as private')
  const rx = await receiver(), port = rx.url.split(':')[2].split('/')[0], x = await hooked({ hook: st => webhook(st, { url: `http://[::ffff:127.0.0.1]:${port}/`, secret: SECRET, settle: 0, pauses: [], warn }) })
  await x.sync(FIRST); await x.sync([dayOf(vienna(), { recovery: 70 })]).catch(() => {}); await new Promise(r => setTimeout(r, 300))
  x.close(); rx.close()
})

test('a first sync is silent in every time zone, also before the phone has sent its own', async () => {
  const utc = n => new Date(Date.now() + n * 864e5).toISOString().slice(0, 10)
  for (const tz of ['Pacific/Kiritimati', 'Etc/GMT+12', 'Pacific/Auckland', 'America/Los_Angeles']) {
    const rx = await receiver(), x = await hooked({ hook: st => webhook(st, { url: rx.url, secret: SECRET, settle: 0 }) })
    const days = [1, 0, -1, -2].map(n => dayOf(utc(n), { recovery: 60, sleep_score: 70 }))
    await x.sync(days)                                                            // newest first, the profile comes later
    await x.sync([{ kind: 'profile', id: 'me', data: { tz } }]); await x.sync(days)
    await new Promise(r => setTimeout(r, 100)); assert.equal(rx.got.length, 0, tz); x.close(); rx.close()
  }
})
