// Noop+ server: keeps a copy of your readings, and lets AI apps read them if you switch that on.
import { createHash, timingSafeEqual } from 'node:crypto'
import { createReadStream, createWriteStream, existsSync, readdirSync, renameSync, rmSync, statSync, truncateSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { join } from 'node:path'
import { pipeline } from 'node:stream/promises'
import { Transform } from 'node:stream'
import { handle } from './mcp.mjs'
import * as pages from './pages.mjs'
import { KINDS, clean, code, hash, now, openStore } from './store.mjs'

const HOUR = 3600, DAY = 24 * HOUR, MAX_BACKUP = 4 * 2 ** 30, MAX_PIECE = 64 * 2 ** 20
class Stop extends Error { constructor(status, text, body) { super(text); this.status = status; this.body = body } }
const same = (a, b) => { const x = Buffer.from(hash(a)), y = Buffer.from(hash(b)); return timingSafeEqual(x, y) }
const isLocal = h => /^([\w-]+|[\w.-]+\.local|127(\.\d+){3}|10(\.\d+){3}|192\.168(\.\d+){2}|169\.254(\.\d+){2}|172\.(1[6-9]|2\d|3[01])(\.\d+){2}|\[[\da-f:]+\])(:\d+)?$/i.test(h)

export function makeServer(store, { publicUrl = process.env.PUBLIC_URL } = {}) {
  /** This server's address as seen from outside. Proxies often hide that they speak https, so only local addresses count as http. */
  const base = q => {
    if (publicUrl) return publicUrl.replace(/\/+$/, '')
    const h = String(q.headers['x-forwarded-host'] ?? q.headers.host ?? 'localhost').split(',')[0].trim()
    if (!/^[\w.\-:[\]]+$/.test(h)) throw new Stop(400, 'Bad host')
    return (isLocal(h) ? 'http://' : 'https://') + h
  }

  // Ten wrong codes in ten minutes from one address, or a hundred in all, then it waits. With 50 bits that leaves guessing hopeless.
  // Linking a phone and signing an AI app in count on their own, so a stranger at one door can't close the other.
  const wrong = { link: [], ai: [] }
  const guess = (door, q, ok) => {
    const l = wrong[door] = wrong[door].filter(x => x.at > now() - 600)
    const who = String(q.headers['cf-connecting-ip'] ?? q.headers['x-forwarded-for'] ?? q.socket.remoteAddress ?? '').split(',')[0].trim().slice(0, 60)
    if (l.length >= 100 || l.filter(x => x.who === who).length >= 10) throw new Stop(429, 'Too many wrong codes. Try again in ten minutes.')
    if (!ok) l.push({ at: now(), who })
    return ok
  }

  const read = async (q, max = 8 * 2 ** 20) => {
    const c = []; let n = 0
    for await (const x of q) { n += x.length; if (n > max) throw new Stop(413, 'Too much at once'); c.push(x) }
    return Buffer.concat(c).toString('utf8')
  }
  const readJson = async q => { try { return JSON.parse(await read(q) || '{}') } catch (e) { throw e instanceof Stop ? e : new Stop(400, 'That isn’t JSON') } }
  const bearer = q => /^Bearer (.+)$/i.exec(q.headers.authorization ?? '')?.[1]
  const json = (r, status, body, headers = {}) => { r.writeHead(status, { 'content-type': 'application/json', 'cache-control': 'no-store', ...headers }); r.end(JSON.stringify(body)) }
  const html = (r, status, body, to = '') => {
    r.writeHead(status, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store', 'x-frame-options': 'DENY', 'referrer-policy': 'no-referrer', 'x-content-type-options': 'nosniff',
      'content-security-policy': `default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'self' ${to}` })
    r.end(body)
  }

  const folder = join(store.dir, 'backups')
  const backups = () => readdirSync(folder).filter(f => /^\d+\.noopbak$/.test(f)).sort().reverse()

  // MARK: The phone's side

  const phone = {
    'GET /api/state': (q, r) => {
      json(r, 200, {
        epoch: store.meta('epoch'), synced: store.meta('synced') ?? null, records: store.counts(),
        backups: backups().map(f => ({ at: Number(f.split('.')[0]), bytes: statSync(join(folder, f)).size })),
        mcp: { on: store.meta('mcp') === 'on', url: base(q) + '/mcp' },
        apps: store.all('SELECT id, name, created, used FROM app WHERE approved = 1 ORDER BY created DESC')
      })
    },
    'POST /api/sync': async (q, r) => {
      const { put = [], drop = [] } = await readJson(q)
      const ok = x => x && KINDS.includes(x.kind) && typeof x.id === 'string' && x.id.length > 0 && x.id.length <= 120
      if (!Array.isArray(put) || !Array.isArray(drop) || !put.every(x => ok(x) && x.data && typeof x.data === 'object') || !drop.every(ok)) throw new Stop(400, 'Those records aren’t right')
      store.tx(() => { for (const x of put) store.put(x.kind, x.id, x.data); for (const x of drop) store.drop(x.kind, x.id); store.setMeta('synced', new Date().toISOString()) })
      json(r, 200, { epoch: store.meta('epoch'), stored: put.length, dropped: drop.length })
    },
    // Backups arrive in pieces, because proxies such as Cloudflare refuse large requests.
    'PUT /api/backup': async (q, r, url) => {
      const id = url.searchParams.get('id') ?? '', at = Number(url.searchParams.get('at')), part = join(folder, `${id}.part`)
      if (!/^[\w-]{8,64}$/.test(id) || !Number.isSafeInteger(at) || at < 0) throw new Stop(400, 'Which piece is this?')
      if (at > (existsSync(part) ? statSync(part).size : 0)) throw new Stop(409, 'A piece is missing')
      if (at === 0) writeFileSync(part, ''); else truncateSync(part, at)      // a piece sent twice replaces itself
      let n = 0
      const count = new Transform({ transform(c, _, f) { n += c.length; n > MAX_PIECE || at + n > MAX_BACKUP ? f(new Stop(413, 'That’s too large')) : f(null, c) } })
      await pipeline(q, count, createWriteStream(part, { flags: 'a' }))
      json(r, 200, { bytes: at + n })
    },
    'POST /api/backup': async (q, r) => {
      const { id, sha256 } = await readJson(q), part = join(folder, `${id}.part`)
      if (!/^[\w-]{8,64}$/.test(id ?? '') || !existsSync(part)) throw new Stop(404, 'That backup isn’t here')
      const sum = createHash('sha256'); await pipeline(createReadStream(part), sum)
      if (sum.digest('hex') !== sha256) { rmSync(part, { force: true }); throw new Stop(400, 'The backup didn’t arrive in one piece') }
      const at = Math.max(now(), Number(backups()[0]?.split('.')[0] ?? 0) + 1)
      renameSync(part, join(folder, `${at}.noopbak`))
      // The two newest stay, and the largest, so a new phone with little on it can't push out a long history.
      const size = f => statSync(join(folder, f)).size, all = backups(), big = all.reduce((a, b) => size(b) > size(a) ? b : a)
      for (const f of all.slice(2)) if (f !== big) rmSync(join(folder, f), { force: true })
      for (const f of readdirSync(folder)) if (f.endsWith('.part') && statSync(join(folder, f)).mtimeMs < Date.now() - DAY * 1000) rmSync(join(folder, f), { force: true })
      json(r, 200, { at, bytes: size(`${at}.noopbak`) })
    },
    'GET /api/backup': async (q, r, url) => {
      const want = url.searchParams.get('at'), b = want ? backups().find(f => f === want + '.noopbak') : backups()[0]
      if (!b) throw new Stop(404, 'There is no backup yet')
      r.writeHead(200, { 'content-type': 'application/octet-stream', 'content-length': statSync(join(folder, b)).size, 'cache-control': 'no-store' })
      await pipeline(createReadStream(join(folder, b)), r)
    },
    'PUT /api/mcp': async (q, r) => {
      const { on } = await readJson(q)
      if (typeof on !== 'boolean') throw new Stop(400, 'on must be true or false')
      store.setMeta('mcp', on ? 'on' : 'off'); json(r, 200, { on })
    },
    'POST /api/mcp/code': (q, r) => {
      const c = code(); store.setMeta('ai-code', JSON.stringify({ hash: hash(clean(c)), expires: now() + 600 })); json(r, 200, { code: c, expires: now() + 600 })
    },
    'POST /api/code': (q, r) => json(r, 200, { code: store.linkCode(true) }),
    'DELETE /api/link': (q, r) => { store.run('DELETE FROM token WHERE hash = ?', hash(bearer(q))); if (!store.linked()) announce(store); json(r, 200, {}) },
    'DELETE /api/data': (q, r) => {
      store.tx(() => { store.run('DELETE FROM record'); store.setMeta('synced', null) })
      for (const f of backups()) rmSync(join(folder, f), { force: true })
      json(r, 200, {})
    }
  }

  // MARK: Signing in an AI app (OAuth 2.1 with PKCE)

  const redirectOk = (app, u) => {
    let x; try { x = new URL(u) } catch { return false }
    const loop = h => ['localhost', '127.0.0.1', '[::1]'].includes(h)
    return JSON.parse(app.redirects).some(r => {
      const y = new URL(r)
      return r === u || (loop(x.hostname) && x.protocol === 'http:' && x.hostname === y.hostname && x.pathname === y.pathname && x.search === y.search)   // any port, RFC 8252
    })
  }
  /** Checks an authorization request. Nothing is sent to a redirect address that isn't registered. */
  const request = (p, b) => {
    const app = store.get('SELECT * FROM app WHERE id = ?', p.client_id ?? ''), to = p.redirect_uri
    if (!app || !to || !redirectOk(app, to)) return { page: pages.message('This link isn’t valid.', 'Remove the connection in your AI app and add it again.') }
    const error = p.response_type !== 'code' ? 'unsupported_response_type' : p.code_challenge_method !== 'S256' || !/^[\w-]{43}$/.test(p.code_challenge ?? '') ? 'invalid_request'
      : p.resource && p.resource.replace(/\/$/, '') !== b + '/mcp' ? 'invalid_target' : null
    return { app, to, error }
  }
  const send = (r, to, params) => { const u = new URL(to); for (const [k, v] of Object.entries(params)) if (v != null) u.searchParams.set(k, v); r.writeHead(302, { location: u.href, 'cache-control': 'no-store' }); r.end() }
  const FIELDS = ['client_id', 'redirect_uri', 'response_type', 'code_challenge', 'code_challenge_method', 'state', 'scope', 'resource']
  const pair = app => ({
    access_token: store.issue('access', { app, ttl: HOUR }), token_type: 'Bearer', expires_in: HOUR,
    refresh_token: store.issue('refresh', { app, ttl: 90 * DAY }), scope: 'read'
  })
  const resource = (q, r) => json(r, 200, { resource: base(q) + '/mcp', authorization_servers: [base(q)], scopes_supported: ['read'], bearer_methods_supported: ['header'], resource_name: 'Noop+' })
  const issuer = (q, r) => {
    const b = base(q)
    json(r, 200, { issuer: b, authorization_endpoint: b + '/authorize', token_endpoint: b + '/token', registration_endpoint: b + '/register', scopes_supported: ['read'], response_types_supported: ['code'],
      grant_types_supported: ['authorization_code', 'refresh_token'], token_endpoint_auth_methods_supported: ['none'], code_challenge_methods_supported: ['S256'], authorization_response_iss_parameter_supported: true })
  }

  const ai = {
    'GET /.well-known/oauth-protected-resource': resource,
    'GET /.well-known/oauth-protected-resource/mcp': resource,
    'GET /.well-known/oauth-authorization-server': issuer,
    'POST /register': async (q, r) => {
      const m = await readJson(q), u = m.redirect_uris
      const fine = x => { try { const y = new URL(x); return !y.hash && (y.protocol === 'https:' || (y.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(y.hostname))) } catch { return false } }
      if (!Array.isArray(u) || !u.length || u.length > 10 || !u.every(x => typeof x === 'string' && x.length < 500 && fine(x))) return json(r, 400, { error: 'invalid_redirect_uri' })
      store.sweep()
      if (store.get('SELECT COUNT(*) n FROM app WHERE approved = 0').n > 200) throw new Stop(429, 'Too many sign-ins waiting')
      const id = code() + code(), name = String(m.client_name ?? 'An AI app').replace(/[\x00-\x1f]/g, '').slice(0, 60)
      store.run('INSERT INTO app (id, name, redirects, created) VALUES (?, ?, ?, ?)', id, name, JSON.stringify(u), now())
      json(r, 201, { client_id: id, client_id_issued_at: now(), client_name: name, redirect_uris: u, grant_types: ['authorization_code', 'refresh_token'], response_types: ['code'], token_endpoint_auth_method: 'none' })
    },
    'GET /authorize': (q, r, url) => {
      const p = Object.fromEntries(url.searchParams), x = request(p, base(q))
      if (x.page) return html(r, 400, x.page)
      if (x.error) return send(r, x.to, { error: x.error, state: p.state, iss: base(q) })
      html(r, 200, pages.authorize(x.app.name, new URL(x.to).hostname, Object.fromEntries(FIELDS.filter(k => p[k] != null).map(k => [k, p[k]]))), new URL(x.to).origin)
    },
    'POST /authorize': async (q, r) => {
      const p = Object.fromEntries(new URLSearchParams(await read(q, 20_000))), x = request(p, base(q))
      if (x.page) return html(r, 400, x.page)
      if (x.error) return send(r, x.to, { error: x.error, state: p.state, iss: base(q) })
      const again = t => html(r, 400, pages.authorize(x.app.name, new URL(x.to).hostname, Object.fromEntries(FIELDS.filter(k => p[k] != null).map(k => [k, p[k]])), t), new URL(x.to).origin)
      const c = JSON.parse(store.meta('ai-code') ?? 'null')
      try { if (!guess('ai', q, !!c && c.expires > now() && same(c.hash, hash(clean(p.code))))) return again('That code isn’t right, or it’s older than ten minutes. Get a new one in Noop+.') }
      catch (e) { return again(e.message) }
      store.setMeta('ai-code', null)
      store.run('UPDATE app SET approved = 1 WHERE id = ?', x.app.id)
      send(r, x.to, { code: store.issue('grant', { app: x.app.id, ttl: 60, extra: { challenge: p.code_challenge, to: x.to } }), state: p.state, iss: base(q) })
    },
    'POST /token': async (q, r) => {
      const p = Object.fromEntries(new URLSearchParams(await read(q, 20_000))), no = () => json(r, 400, { error: 'invalid_grant' })
      if (p.resource && p.resource.replace(/\/$/, '') !== base(q) + '/mcp') return json(r, 400, { error: 'invalid_target' })
      if (p.grant_type === 'authorization_code') {
        const g = store.token('grant', p.code)
        if (!g) return no()
        store.run('DELETE FROM token WHERE hash = ?', g.hash)
        const e = JSON.parse(g.extra)
        if (g.app !== p.client_id || e.to !== p.redirect_uri || createHash('sha256').update(p.code_verifier ?? '').digest('base64url') !== e.challenge) return no()
        return json(r, 200, pair(g.app))
      }
      if (p.grant_type === 'refresh_token') {
        const g = store.token('refresh', p.refresh_token)
        if (!g || (p.client_id && g.app !== p.client_id)) return no()
        store.run('UPDATE token SET expires = MIN(expires, ?) WHERE hash = ?', now() + 60, g.hash)      // a minute of grace for a lost answer
        return json(r, 200, pair(g.app))
      }
      json(r, 400, { error: 'unsupported_grant_type' })
    },
    'POST /mcp': async (q, r) => {
      const o = q.headers.origin
      if (o && ![new URL(base(q)).origin, 'https://claude.ai', 'https://chatgpt.com'].includes(o) && !/^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(o)) throw new Stop(403, 'That website may not connect')
      const t = store.token('access', bearer(q))
      if (!t) return json(r, 401, { error: 'invalid_token' }, { 'www-authenticate': `Bearer resource_metadata="${base(q)}/.well-known/oauth-protected-resource/mcp", scope="read"` })
      let m; try { m = JSON.parse(await read(q, 2 ** 20)) } catch { return json(r, 400, { jsonrpc: '2.0', id: null, error: { code: -32700, message: 'Parse error' } }) }
      store.run('UPDATE app SET used = ? WHERE id = ?', now(), t.app)
      const a = handle(store, m, q.headers)
      a.body ? json(r, a.status, a.body) : r.writeHead(a.status).end()
    }
  }

  return createServer(async (q, r) => {
    try {
      const url = new URL(q.url, 'http://x'), key = `${q.method} ${url.pathname.replace(/(.)\/$/, '$1')}`
      if (key === 'GET /health') return json(r, 200, { ok: true })
      if (key === 'GET /') return html(r, 200, pages.home(store.linked() > 0))
      if (key === 'GET /robots.txt') { r.writeHead(200, { 'content-type': 'text/plain' }); return r.end('User-agent: *\nDisallow: /\n') }
      if (key === 'POST /api/link') {
        const b = await readJson(q), c = store.meta('code')
        if (!guess('link', q, !!c && same(clean(c), clean(b.code)))) throw new Stop(403, 'That code isn’t right.')
        store.setMeta('code', null)
        return json(r, 200, { token: store.issue('phone', { name: String(b.name ?? 'iPhone').slice(0, 60) }), epoch: store.meta('epoch') })
      }
      if (url.pathname.startsWith('/api/')) {
        if (!store.token('phone', bearer(q))) throw new Stop(401, 'This phone isn’t linked any more.')
        const app = /^DELETE \/api\/apps\/([\w-]+)$/.exec(key)
        if (app) { store.run('DELETE FROM app WHERE id = ?', app[1]); return json(r, 200, {}) }
        if (phone[key]) return await phone[key](q, r, url)
      } else if (ai[key] || url.pathname === '/mcp') {
        if (store.meta('mcp') !== 'on') throw new Stop(404, 'Access for AI apps is switched off.')
        if (ai[key]) return await ai[key](q, r, url)
        throw new Stop(405, 'Use POST', { allow: 'POST' })
      }
      throw new Stop(404, 'Nothing here')
    } catch (e) {
      if (!(e instanceof Stop)) console.error(new Date().toISOString(), q.method, q.url.split('?')[0], e.message)
      if (r.headersSent) return r.destroy()
      json(r, e.status ?? 500, { error: e instanceof Stop ? e.message : 'Something went wrong' }, e.body)
      q.resume()
    }
  })
}

function announce(store) {
  console.log(`\n  To link your iPhone, open Noop+ > Settings > Your server.\n  Enter this server's address and this code:\n\n      ${store.linkCode()}\n`)
}

if (import.meta.main) {
  const store = openStore(process.env.DATA ?? './data')
  if (process.argv[2] === 'code') { console.log(store.linkCode(true)); process.exit() }      // for a new phone when the old one is gone
  const port = Number(process.env.PORT ?? 8080), server = makeServer(store)
  server.requestTimeout = 30 * 60_000
  server.listen(port, () => { console.log(`Noop+ server is running on port ${port}.`); if (!store.linked()) announce(store) })
  setInterval(() => store.sweep(), HOUR * 1000).unref()
  for (const s of ['SIGTERM', 'SIGINT']) process.on(s, () => { server.close(); store.close(); process.exit() })
}
