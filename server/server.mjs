// Noop+ server: keeps a copy of your readings, and lets AI apps read them if you switch that on.
import { createHash, timingSafeEqual } from 'node:crypto'
import { createReadStream, createWriteStream, existsSync, readdirSync, renameSync, rmSync, statSync, truncateSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { join } from 'node:path'
import { pipeline } from 'node:stream/promises'
import { Transform } from 'node:stream'
import { webhook } from './hook.mjs'
import { ALG_NAMES, ASSERTION, assertions, peek } from './jwt.mjs'
import { handle } from './mcp.mjs'
import { fetchJson, peer, TUNNEL, trustOk, tunnelUnset } from './net.mjs'
import * as pages from './pages.mjs'
import { KINDS, clean, code, hash, now, openStore, secret } from './store.mjs'

const HOUR = 3600, DAY = 24 * HOUR, MAX_BACKUP = 4 * 2 ** 30, MAX_PIECE = 64 * 2 ** 20
class Stop extends Error { constructor(status, text, body) { super(text); this.status = status; this.body = body } }
const same = (a, b) => { const x = Buffer.from(hash(a)), y = Buffer.from(hash(b)); return timingSafeEqual(x, y) }
const LOOP = ['localhost', '127.0.0.1', '[::1]']
// Schemes an app may return to besides https and a local http address (RFC 8252 7.1), like cursor://. Never these:
const NOT_APPS = ['http', 'https', 'javascript', 'data', 'file', 'vbscript', 'blob', 'about', 'ftp', 'ws', 'wss', 'filesystem', 'view-source', 'chrome', 'intent', 'mailto', 'tel', 'sms', 'jar']
/** Where a sign-in may return to: https anywhere, http only on this computer, or an app's own scheme. */
const returnOk = x => {
  let y; try { y = new URL(x) } catch { return false }
  if (y.hash || typeof x !== 'string' || x.length >= 500) return false
  if (y.protocol === 'https:') return true
  if (y.protocol === 'http:') return LOOP.includes(y.hostname)
  const scheme = y.protocol.slice(0, -1).toLowerCase()
  return /^[a-z][a-z0-9+.-]*$/.test(scheme) && !NOT_APPS.includes(scheme) && x.length > y.protocol.length + 1
}
/** How the sign-in page and the phone name a return address: web, computer (local) or app (its own scheme). */
const where = to => {
  const u = new URL(to)
  if (u.protocol === 'https:' || u.protocol === 'http:') return { host: u.hostname, kind: LOOP.includes(u.hostname) ? 'computer' : 'web', csp: u.origin }
  return { host: u.protocol + '//' + u.host, kind: 'app', csp: u.protocol }
}
/** Same address, however it's written: case of the host, a default port, a slash at the end. */
const sameUrl = (a, b) => { try { const x = new URL(a), y = new URL(b); return x.origin === y.origin && x.pathname.replace(/\/+$/, '') === y.pathname.replace(/\/+$/, '') && !x.search && !x.hash } catch { return false } }
const WORDS = ('amber apple arrow bamboo beach berry birch cactus canyon cedar cherry cloud clover coral comet cotton daisy delta dune ember falcon fern fig forest frost garden ginger glacier ' +
  'harbor hazel honey island ivy jade kiwi lagoon lemon lily lotus maple meadow melon mint moss ocean olive orbit orchid otter panda pearl pebble pepper pine plum poppy quartz rain raven reef ' +
  'river robin sage shell slate snow sparrow spruce stone sun tide tulip valley velvet violet walnut willow winter zebra').split(' ')
const sleep = ms => new Promise(r => setTimeout(r, ms))
const isLocal = h => /^([\w-]+|[\w.-]+\.local|127(\.\d+){3}|10(\.\d+){3}|192\.168(\.\d+){2}|169\.254(\.\d+){2}|172\.(1[6-9]|2\d|3[01])(\.\d+){2}|\[[\da-f:]+\])(:\d+)?$/i.test(h)

export function makeServer(store, { publicUrl = process.env.PUBLIC_URL, trustProxy = process.env.TRUST_PROXY?.trim(), slow = 1000, fetchClient = fetchJson, hook = webhook(store), wait = 10_000 } = {}) {
  /** This server's address as seen from outside. Proxies often hide that they speak https, so only local addresses count as http. */
  const base = q => {
    if (publicUrl) return publicUrl.replace(/\/+$/, '')
    const h = String(q.headers['x-forwarded-host'] ?? q.headers.host ?? 'localhost').split(',')[0].trim()
    if (!/^[\w.\-:[\]]+$/.test(h)) throw new Stop(400, 'Bad host')
    return (isLocal(h) ? 'http://' : 'https://') + h
  }

  // Codes have 50 bits. Two limits keep guessing hopeless without letting a stranger lock the owner out:
  // ten wrong codes from one address wait ten minutes, and each code takes 50 wrong guesses in all, then it's
  // replaced. A new code starts both afresh, and approving in the app needs no code at all.
  // Linking a phone and signing an AI app in count on their own, so a stranger at one door can't close the other.
  const who = q => peer(q, trustProxy)
  if (!trustOk(trustProxy)) console.warn(`TRUST_PROXY is "${trustProxy}", which isn't a number or ${TUNNEL}, so it's ignored.`)
  let hinted = false
  const hint = q => {
    if (hinted || !tunnelUnset(q, trustProxy)) return
    hinted = true
    console.warn(`Requests seem to come through a Cloudflare tunnel, so all visitors look like one. If the tunnel is the only way to this server, set TRUST_PROXY=${TUNNEL}.`)
  }
  const wrong = { link: [], ai: [] }, tries = { link: { code: '', n: 0 }, ai: { code: '', n: 0 } }
  const current = door => door === 'link' ? hash(store.meta('code') ?? '') : JSON.parse(store.meta('ai-code') ?? '{}').hash ?? ''
  const guess = async (door, q, ok) => {
    const c = current(door), from = who(q)
    const l = wrong[door] = wrong[door].filter(x => x.at > now() - 600 && x.code === c)
    if (l.filter(x => x.who === from).length >= 10) throw new Stop(429, door === 'ai' ? 'Too many wrong codes. Get a new code in Noop+, or approve the sign-in there.' : 'Too many wrong codes. Try again in ten minutes.')
    if (ok) return true
    l.push({ at: now(), who: from, code: c })
    if (tries[door].code !== c) tries[door] = { code: c, n: 0 }
    if (++tries[door].n >= 50) { if (door === 'ai') store.setMeta('ai-code', null); else if (store.meta('code')) { store.linkCode(true); announce(store) } }
    await sleep(slow)
    return false
  }

  // Small unless the phone's token says otherwise: whatever works without a token reads a few KB at most.
  const read = async (q, max = 8000) => {
    const c = []; let n = 0
    for await (const x of q) { n += x.length; if (n > max) throw new Stop(413, 'Too much at once'); c.push(x) }
    return Buffer.concat(c).toString('utf8')
  }
  const readJson = async (q, max) => { try { return JSON.parse(await read(q, max) || '{}') } catch (e) { throw e instanceof Stop ? e : new Stop(400, 'That isn’t JSON') } }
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

  const hostOf = a => a.host ?? (() => { try { return where(JSON.parse(a.redirects)[0]).host } catch { return '' } })()
  const apps = () => store.all('SELECT * FROM app WHERE approved = 1 ORDER BY created DESC').map(a => ({ id: a.id, name: a.name, host: hostOf(a), created: a.created, used: a.used ?? null }))
  /** Sign-ins waiting for a yes in the app. The app shows the name, where it returns to and the word, and the page shows the same word. */
  const asks = () => store.all('SELECT ask.*, app.name, app.client FROM ask JOIN app ON app.id = ask.app WHERE ask.answer IS NULL AND ask.expires > ? ORDER BY ask.created DESC', now()).map(a => {
    const w = where(JSON.parse(a.params).redirect_uri)
    return { id: a.id, name: a.name, host: w.host, kind: w.kind, from: a.client ? new URL(a.client).hostname : null, word: a.word, created: a.created, expires: a.expires }
  })

  const phone = {
    'GET /api/state': (q, r) => {
      json(r, 200, {
        epoch: store.meta('epoch'), synced: store.meta('synced') ?? null, records: store.counts(),
        backups: backups().map(f => ({ at: Number(f.split('.')[0]), bytes: statSync(join(folder, f)).size })),
        mcp: { on: store.meta('mcp') === 'on', url: base(q) + '/mcp' },
        apps: apps(), asks: asks()
      })
    },
    // The format is in README.md, "What the phone sends". Fields the server doesn't know yet are kept as they are.
    'POST /api/sync': async (q, r) => {
      const { put = [], drop = [] } = await readJson(q, 8 * 2 ** 20)
      const ok = x => x && KINDS.includes(x.kind) && typeof x.id === 'string' && x.id.length > 0 && x.id.length <= 120
      if (!Array.isArray(put) || !Array.isArray(drop) || !put.every(x => ok(x) && x.data && typeof x.data === 'object' && !Array.isArray(x.data)) || !drop.every(ok)) throw new Stop(400, 'Those records aren’t right')
      const empty = !store.last('day')
      store.tx(() => { for (const x of put) store.put(x.kind, x.id, x.data); for (const x of drop) store.drop(x.kind, x.id); store.setMeta('synced', new Date().toISOString()) })
      json(r, 200, { epoch: store.meta('epoch'), stored: put.length, dropped: drop.length })
      // After the answer, so a webhook never slows a sync down or breaks it. A first sync into an empty server only notes what's there.
      try { hook.days(put.filter(x => x.kind === 'day').map(x => ({ date: x.id, ...x.data })), empty) } catch (e) { console.error(new Date().toISOString(), 'webhook', e.message) }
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
    // Switching it off ends every connection, so switching it on again starts clean.
    'PUT /api/mcp': async (q, r) => {
      const { on } = await readJson(q)
      if (typeof on !== 'boolean') throw new Stop(400, 'on must be true or false')
      store.tx(() => { store.setMeta('mcp', on ? 'on' : 'off'); if (!on) { store.run('DELETE FROM app'); store.setMeta('ai-code', null) } })
      json(r, 200, { on })
    },
    'POST /api/mcp/code': (q, r) => {
      const c = code(); store.setMeta('ai-code', JSON.stringify({ hash: hash(clean(c)), expires: now() + 600 })); json(r, 200, { code: c, expires: now() + 600 })
    },
    'GET /api/asks': (q, r) => json(r, 200, { asks: asks() }),
    'POST /api/code': (q, r) => json(r, 200, { code: store.linkCode(true) }),
    'DELETE /api/link': (q, r) => { store.run('DELETE FROM token WHERE hash = ?', hash(bearer(q))); if (!store.linked()) announce(store); json(r, 200, {}) },
    'DELETE /api/data': (q, r) => {
      store.tx(() => { store.run('DELETE FROM record'); store.run('DELETE FROM hook'); for (const k of ['synced', 'fields', 'hook-days']) store.setMeta(k, null) })
      for (const f of readdirSync(folder)) if (/^[\w-]+\.(noopbak|part)$/.test(f)) rmSync(join(folder, f), { force: true })
      json(r, 200, {})
    }
  }
  /** Yes or no from the app to a waiting sign-in. The page sees it on its next reload. */
  const answer = async (q, r, id) => {
    const { approve } = await readJson(q)
    if (typeof approve !== 'boolean') throw new Stop(400, 'approve must be true or false')
    if (!store.get('SELECT id FROM ask WHERE id = ? AND answer IS NULL AND expires > ?', id, now())) throw new Stop(404, 'That sign-in has run out. Start it again in the AI app.')
    store.run('UPDATE ask SET answer = ? WHERE id = ?', approve ? 1 : 0, id)
    json(r, 200, { approved: approve })
  }

  // MARK: Signing in an AI app (OAuth 2.1 with PKCE)

  const clip = s => String(s ?? '').replace(/[\x00-\x1f\x7f]/g, '').trim().slice(0, 60)
  const clientId = app => app.client ?? app.id
  const docs = new Map()      // apps' own descriptions, kept as long as they say, at most a day
  const WAYS = ['none', 'private_key_jwt']
  /**
   * How an app may prove itself at /token, out of what its document offers and what we can check: PKCE alone (none),
   * or a note signed with a key it publishes (private_key_jwt). The list in token_endpoint_auth_methods_supported is
   * the set, the older singular field one more; neither means none. Null when nothing is left, as with
   * client_secret_basic, which needs a secret this server never hands out.
   */
  const ways = m => {
    const many = Array.isArray(m.token_endpoint_auth_methods_supported) ? m.token_endpoint_auth_methods_supported : []
    const one = m.token_endpoint_auth_method ?? (many.length ? null : 'none')
    const keys = Array.isArray(m.jwks?.keys) ? { jwks: m.jwks.keys.slice(0, 20) } : typeof m.jwks_uri === 'string' && /^https:\/\//i.test(m.jwks_uri) && m.jwks_uri.length < 500 ? { jwks_uri: m.jwks_uri } : null
    const w = WAYS.filter(x => (x === one || many.includes(x)) && (x === 'none' || keys))
    return w.length ? { ways: w, ...w.includes('private_key_jwt') && keys } : null
  }
  const signedBy = assertions(fetchClient)
  /**
   * Whether the app asking at /token is who it says. With a signed note, its own keys must have signed it; without
   * one, its document must allow PKCE alone. Apps that registered here, and ones from before this was stored, only
   * ever could do the latter.
   */
  const authentic = async (q, app, id, p) => {
    const auth = JSON.parse(app?.auth ?? 'null') ?? { ways: ['none'] }
    // The reason goes to the log: an AI app only shows its user that signing in failed.
    const no = x => { console.error(new Date().toISOString(), 'POST /token', 'invalid_client:', x); return false }
    if (!app) return no('unknown app')
    if (p.client_assertion == null && p.client_assertion_type == null) return auth.ways.includes('none') || no('the app sent no signed note, and its document allows nothing else')
    if (p.client_assertion_type !== ASSERTION) return no('client_assertion_type is not jwt-bearer')
    if (!auth.ways.includes('private_key_jwt')) return no('the app sent a signed note, but its document offers no keys')
    const b = base(q)
    return signedBy(p.client_assertion, { client: id, auth, audiences: [b, b + '/token'], why: x => no('the signed note was refused, ' + x) })
  }
  /**
   * The app behind a client_id. Either it registered here, or the client_id is an https address of a document that
   * describes the app (a Client ID Metadata Document), which is read from a public address only.
   */
  const client = async id => {
    if (typeof id !== 'string' || !id || id.length > 500) return {}
    if (!/^https:\/\//i.test(id)) return { app: store.get('SELECT * FROM app WHERE id = ? AND client IS NULL', id) }
    let u; try { u = new URL(id) } catch { return {} }
    if (u.pathname === '/' || u.hash) return {}
    let d = docs.get(id)
    if (!d || d.until < now()) {
      const wrongDoc = ['This app’s details aren’t right.', `Noop+ couldn’t use what ${u.hostname} says about this app. Try again later, or remove the connection in your AI app and add it again.`]
      let got; try { got = await fetchClient(id) } catch { return { problem: ['Noop+ couldn’t check this app.', `It couldn’t read the app’s details from ${u.hostname}. Try again in a minute.`] } }
      const m = got?.body
      if (!m || typeof m !== 'object' || m.client_id !== id || !Array.isArray(m.redirect_uris) || !m.redirect_uris.length || m.redirect_uris.length > 10 || !m.redirect_uris.every(returnOk)) return { problem: wrongDoc }
      const auth = ways(m)
      if (!auth) return { problem: ['This app signs in a way Noop+ doesn’t offer.', 'Remove the connection in your AI app and add it again. If it asks, choose automatic registration.'] }
      const age = Number(/max-age=(\d+)/.exec(got.cache ?? '')?.[1] ?? HOUR)
      d = { name: clip(m.client_name) || u.hostname, redirects: JSON.stringify(m.redirect_uris), auth: JSON.stringify(auth), until: now() + Math.min(DAY, Math.max(60, age)) }
      if (docs.size > 100) docs.delete(docs.keys().next().value)
      docs.set(id, d)
    }
    let app = store.get('SELECT * FROM app WHERE client = ?', id)
    if (!app) {
      store.sweep()
      if (store.get('SELECT COUNT(*) n FROM app WHERE approved = 0').n > 200) return { problem: ['Too many sign-ins are waiting.', 'Try again in an hour.'] }
      store.run('INSERT INTO app (id, name, redirects, created, client, auth) VALUES (?, ?, ?, ?, ?, ?)', code() + code(), d.name, d.redirects, now(), id, d.auth)
    } else if (app.name !== d.name || app.redirects !== d.redirects || app.auth !== d.auth) store.run('UPDATE app SET name = ?, redirects = ?, auth = ? WHERE id = ?', d.name, d.redirects, d.auth, app.id)
    return { app: store.get('SELECT * FROM app WHERE client = ?', id) }
  }
  const redirectOk = (app, u) => {
    let x; try { x = new URL(u) } catch { return false }
    return JSON.parse(app.redirects).some(r => {
      const y = new URL(r)
      return r === u || (LOOP.includes(x.hostname) && x.protocol === 'http:' && y.protocol === 'http:' && x.hostname === y.hostname && x.pathname === y.pathname && x.search === y.search)   // any port, RFC 8252
    })
  }
  /** Checks an authorization request. Nothing is sent to a redirect address that isn't registered. */
  const request = async (p, b) => {
    const c = await client(p.client_id), app = c.app, to = p.redirect_uri
    if (c.problem) return { page: pages.message(...c.problem) }
    if (!app || !to || !redirectOk(app, to)) return { page: pages.message('This link isn’t valid.', 'Remove the connection in your AI app and add it again.') }
    const error = p.response_type !== 'code' ? 'unsupported_response_type' : p.code_challenge_method !== 'S256' || !/^[\w-]{43,128}$/.test(p.code_challenge ?? '') ? 'invalid_request'
      : p.resource && !sameUrl(p.resource, b + '/mcp') ? 'invalid_target' : null
    const w = where(to)
    return { app, to, error, w, info: { app: app.name, host: w.host, kind: w.kind, from: app.client ? new URL(app.client).hostname : null } }
  }
  const send = (r, to, params) => { const u = new URL(to); for (const [k, v] of Object.entries(params)) if (v != null) u.searchParams.set(k, v); r.writeHead(302, { location: u.href, 'cache-control': 'no-store' }); r.end() }
  const FIELDS = ['client_id', 'redirect_uri', 'response_type', 'code_challenge', 'code_challenge_method', 'state', 'scope', 'resource']
  const pick = p => Object.fromEntries([...FIELDS, 'key'].filter(k => p[k] != null).map(k => [k, p[k]]))
  const pair = (app, from = null) => ({
    access_token: store.issue('access', { app, ttl: HOUR, extra: from && { from } }), token_type: 'Bearer', expires_in: HOUR,
    refresh_token: store.issue('refresh', { app, ttl: 90 * DAY, extra: from && { from } }), scope: 'read'
  })
  const off = r => html(r, 403, pages.message('AI access is switched off.', 'In Noop+, open Settings, Your server, and switch on Let other AI apps read my data. Then try again.'))
  /** The person said yes. The app is listed in Noop+, an earlier connection of the same app goes, and it gets a grant for one minute. */
  const grant = (r, q, x, p) => {
    store.tx(() => {
      store.run('UPDATE app SET approved = 1, host = ?, created = ? WHERE id = ?', x.w.host, now(), x.app.id)
      // An app on a computer looks the same on every computer, so there only one that hasn't been used for a week goes.
      const home = /^(localhost|127\.|\[?::1)/.test(x.w.host)
      for (const a of store.all('SELECT * FROM app WHERE approved = 1 AND id != ? AND name = ?', x.app.id, x.app.name)) if (hostOf(a) === x.w.host && (!home || (a.used ?? a.created ?? 0) < now() - 7 * DAY)) store.run('DELETE FROM app WHERE id = ?', a.id)
      store.run("DELETE FROM token WHERE app = ? AND kind IN ('access', 'refresh')", x.app.id)
    })
    send(r, x.to, { code: store.issue('grant', { app: x.app.id, ttl: 60, extra: { challenge: p.code_challenge, to: x.to } }), state: p.state, iss: base(q) })
  }
  const resource = (q, r) => json(r, 200, { resource: base(q) + '/mcp', authorization_servers: [base(q)], scopes_supported: ['read'], bearer_methods_supported: ['header'], resource_name: 'Noop+' })
  const issuer = (q, r) => {
    const b = base(q)
    json(r, 200, { issuer: b, authorization_endpoint: b + '/authorize', token_endpoint: b + '/token', registration_endpoint: b + '/register', scopes_supported: ['read'], response_types_supported: ['code'],
      grant_types_supported: ['authorization_code', 'refresh_token'], token_endpoint_auth_methods_supported: WAYS, token_endpoint_auth_signing_alg_values_supported: ALG_NAMES, code_challenge_methods_supported: ['S256'], authorization_response_iss_parameter_supported: true,
      client_id_metadata_document_supported: true })
  }
  const calls = new Map()      // app → times of its requests in the last minute
  const busy = app => { const t = Date.now(), l = (calls.get(app) ?? []).filter(x => x > t - 60_000); l.push(t); calls.set(app, l); if (calls.size > 500) calls.delete(calls.keys().next().value); return l.length > 120 }

  const ai = {
    'GET /.well-known/oauth-protected-resource': resource,
    'GET /.well-known/oauth-protected-resource/mcp': resource,
    'GET /.well-known/oauth-authorization-server': issuer,
    // Kept for apps that can't name themselves with a client ID document yet.
    'POST /register': async (q, r) => {
      const m = await readJson(q), u = m.redirect_uris
      if (!Array.isArray(u) || !u.length || u.length > 10 || !u.every(returnOk)) return json(r, 400, { error: 'invalid_redirect_uri' })
      store.sweep()
      if (store.get('SELECT COUNT(*) n FROM app WHERE approved = 0').n > 200) throw new Stop(429, 'Too many sign-ins waiting')
      const id = code() + code(), name = clip(m.client_name) || 'An AI app'
      store.run('INSERT INTO app (id, name, redirects, created) VALUES (?, ?, ?, ?)', id, name, JSON.stringify(u), now())
      json(r, 201, { client_id: id, client_id_issued_at: now(), client_name: name, redirect_uris: u, grant_types: ['authorization_code', 'refresh_token'], response_types: ['code'], token_endpoint_auth_method: 'none' })
    },
    // Starts a sign-in the app can approve, then sends the browser to the page that waits for it.
    'GET /authorize': async (q, r, url) => {
      const p = Object.fromEntries(url.searchParams), b = base(q)
      if (store.meta('mcp') !== 'on') return off(r)
      const x = await request(p, b)
      if (x.page) return html(r, 400, x.page)
      if (x.error) return send(r, x.to, { error: x.error, state: p.state, iss: b })
      store.sweep()
      // At most five waiting from one address and twenty in all, so strangers can't fill the list in the app.
      const from = who(q)
      const older = [...store.all('SELECT id FROM ask WHERE who = ? ORDER BY created DESC', from).slice(4), ...store.all('SELECT id FROM ask ORDER BY created DESC').slice(19)]
      for (const a of older) store.run('DELETE FROM ask WHERE id = ?', a.id)
      const taken = new Set(store.all('SELECT word FROM ask').map(a => a.word)), free = WORDS.filter(w => !taken.has(w))
      const key = secret(), word = free[Math.floor(Math.random() * free.length)].toUpperCase()
      store.run('INSERT INTO ask VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)', secret().slice(0, 12), hash(key), x.app.id, word, JSON.stringify(pick(p)), from, now(), now() + 600)
      r.writeHead(303, { location: '/authorize/wait?key=' + key, 'cache-control': 'no-store' }); r.end()
    },
    'GET /authorize/wait': async (q, r, url) => {
      const key = url.searchParams.get('key') ?? '', a = key && store.get('SELECT * FROM ask WHERE key = ? AND expires > ?', hash(key), now())
      if (!a) return html(r, 400, pages.message('This sign-in has run out.', 'Start again in your AI app.'))
      const p = JSON.parse(a.params), x = await request(p, base(q))
      if (x.page) return html(r, 400, x.page)
      if (a.answer !== null) store.run('DELETE FROM ask WHERE id = ?', a.id)
      if (a.answer === 1) return grant(r, q, x, p)
      if (a.answer === 0) return send(r, x.to, { error: 'access_denied', error_description: 'Refused in Noop+', state: p.state, iss: base(q) })
      const wait = '/authorize/wait?key=' + encodeURIComponent(key)
      if (url.searchParams.has('type')) return html(r, 200, pages.authorize({ ...x.info, fields: { ...pick(p), key } }), x.w.csp)
      html(r, 200, pages.approve({ ...x.info, word: a.word, wait, typeUrl: wait + '&type=1' }), x.w.csp)
    },
    // The typed code, for an older Noop+ or when the phone can't be reached.
    'POST /authorize': async (q, r) => {
      const p = Object.fromEntries(new URLSearchParams(await read(q))), b = base(q)
      if (store.meta('mcp') !== 'on') return off(r)
      const x = await request(p, b)
      if (x.page) return html(r, 400, x.page)
      if (x.error) return send(r, x.to, { error: x.error, state: p.state, iss: b })
      const again = t => html(r, 400, pages.authorize({ ...x.info, fields: pick(p), problem: t }), x.w.csp)
      const c = JSON.parse(store.meta('ai-code') ?? 'null')
      try { if (!await guess('ai', q, !!c && c.expires > now() && same(c.hash, hash(clean(p.code))))) return again('That code isn’t right, or it’s older than ten minutes. Get a new one in Noop+.') }
      catch (e) { if (e instanceof Stop) return again(e.message); throw e }
      store.setMeta('ai-code', null)
      if (p.key) store.run('DELETE FROM ask WHERE key = ?', hash(p.key))
      grant(r, q, x, p)
    },
    'POST /token': async (q, r) => {
      const p = Object.fromEntries(new URLSearchParams(await read(q))), no = () => json(r, 400, { error: 'invalid_grant' })
      if (p.resource && !sameUrl(p.resource, base(q) + '/mcp')) return json(r, 400, { error: 'invalid_target' })
      const owner = id => store.get('SELECT * FROM app WHERE id = ?', id)
      // The app proves itself before its code is spent, so a bad note can't burn a good code. A note may stand in for client_id.
      const id = p.client_id ?? (p.client_assertion ? peek(p.client_assertion) : undefined)
      const app = typeof id === 'string' && id ? store.get(/^https:\/\//i.test(id) ? 'SELECT * FROM app WHERE client = ?' : 'SELECT * FROM app WHERE id = ? AND client IS NULL', id) : null
      if ((app || p.client_assertion != null || p.client_assertion_type != null) && !await authentic(q, app, id, p)) return json(r, 401, { error: 'invalid_client' })
      p.client_id = id
      if (p.grant_type === 'authorization_code') {
        const g = store.token('grant', p.code)
        if (!g) return no()
        store.run('DELETE FROM token WHERE hash = ?', g.hash)
        const e = JSON.parse(g.extra), a = owner(g.app)
        if (!a || clientId(a) !== p.client_id || e.to !== p.redirect_uri || createHash('sha256').update(p.code_verifier ?? '').digest('base64url') !== e.challenge) return no()
        return json(r, 200, pair(g.app))
      }
      if (p.grant_type === 'refresh_token') {
        const g = store.token('refresh', p.refresh_token), a = g && owner(g.app)
        if (!g || !a || clientId(a) !== p.client_id) return no()
        // A minute of grace for a lost answer, used once: the second try replaces what the first one got, and ends the old token.
        if (JSON.parse(g.extra ?? '{}')?.spent) { store.run("DELETE FROM token WHERE json_extract(extra, '$.from') = ?", g.hash); store.run('DELETE FROM token WHERE hash = ?', g.hash) }
        else store.run('UPDATE token SET expires = MIN(expires, ?), extra = ? WHERE hash = ?', now() + 60, JSON.stringify({ spent: 1 }), g.hash)
        return json(r, 200, pair(g.app, g.hash))
      }
      json(r, 400, { error: 'unsupported_grant_type' })
    },
    'POST /mcp': async (q, r) => {
      const o = q.headers.origin
      if (o && ![new URL(base(q)).origin, 'https://claude.ai', 'https://claude.com', 'https://chatgpt.com'].includes(o) && !/^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(o)) throw new Stop(403, 'That website may not connect')
      const sent = bearer(q), on = store.meta('mcp') === 'on', t = on && store.token('access', sent)
      if (!t) {
        q.resume()
        return json(r, 401, { error: 'invalid_token', error_description: on ? 'Sign in again.' : 'Access for AI apps is switched off in Noop+.' },
          { 'www-authenticate': `Bearer resource_metadata="${base(q)}/.well-known/oauth-protected-resource/mcp", scope="read"` + (sent ? ', error="invalid_token"' : '') })
      }
      clearTimeout(q.wait)
      if (busy(t.app)) { q.resume(); return json(r, 429, { jsonrpc: '2.0', id: null, error: { code: -32000, message: 'Too many requests. Wait a minute, then try again.' } }, { 'retry-after': '60' }) }
      let m; try { m = JSON.parse(await read(q, 2 ** 20)) } catch { return json(r, 400, { jsonrpc: '2.0', id: null, error: { code: -32700, message: 'Parse error' } }) }
      store.run('UPDATE app SET used = ? WHERE id = ?', now(), t.app)
      const a = handle(store, m, q.headers)
      a.body ? json(r, a.status, a.body) : r.writeHead(a.status).end()
    }
  }

  // A request without a token has `wait` in all, headers included; the phone's and an app's get the half hour, for backups.
  const server = createServer({ headersTimeout: wait, requestTimeout: 30 * 60_000, connectionsCheckingInterval: Math.min(wait, 1000) }, async (q, r) => {
    q.wait = setTimeout(() => (q.complete && r.writableFinished) || q.destroy(new Stop(408, 'Too slow')), wait).unref()
    try {
      hint(q)
      const url = new URL(q.url, 'http://x'), key = `${q.method} ${url.pathname.replace(/(.)\/$/, '$1')}`
      if (key === 'GET /health') return json(r, 200, { ok: true })
      if (key === 'GET /') return html(r, 200, pages.home(store.linked() > 0))
      if (key === 'GET /robots.txt') { r.writeHead(200, { 'content-type': 'text/plain' }); return r.end('User-agent: *\nDisallow: /\n') }
      if (key === 'POST /api/link') {
        const b = await readJson(q, 2000), c = store.meta('code')
        if (!await guess('link', q, !!c && same(clean(c), clean(b.code)))) throw new Stop(403, 'That code isn’t right.')
        store.setMeta('code', null)
        return json(r, 200, { token: store.issue('phone', { name: String(b.name ?? 'iPhone').slice(0, 60) }), epoch: store.meta('epoch') })
      }
      if (url.pathname.startsWith('/api/')) {
        if (!store.token('phone', bearer(q))) throw new Stop(401, 'This phone isn’t linked any more.')
        clearTimeout(q.wait)
        const app = /^DELETE \/api\/apps\/([\w-]+)$/.exec(key), ask = /^POST \/api\/asks\/([\w-]+)$/.exec(key)
        if (app) { store.run('DELETE FROM app WHERE id = ?', app[1]); return json(r, 200, {}) }
        if (ask) return await answer(q, r, ask[1])
        if (phone[key]) return await phone[key](q, r, url)
      } else if (ai[key]) return await ai[key](q, r, url)
      else if (url.pathname === '/mcp') throw new Stop(405, 'Use POST', { allow: 'POST' })
      throw new Stop(404, 'Nothing here')
    } catch (e) {
      if (!(e instanceof Stop)) console.error(new Date().toISOString(), q.method, q.url.split('?')[0], e.message)
      if (r.headersSent) return r.destroy()
      json(r, e.status ?? 500, { error: e instanceof Stop ? e.message : 'Something went wrong' }, e.body)
      q.resume()
    }
  })
  server.on('close', () => hook.stop())
  return server
}

function announce(store) {
  console.log(`\n  To link your iPhone, open Noop+ > Settings > Your server.\n  Enter this server's address and this code:\n\n      ${store.linkCode()}\n`)
}

if (import.meta.main) {
  const store = openStore(process.env.DATA ?? './data')
  if (process.argv[2] === 'code') { console.log(store.linkCode(true)); process.exit() }      // for a new phone when the old one is gone
  const port = Number(process.env.PORT ?? 8080), server = makeServer(store)
  server.listen(port, () => { console.log(`Noop+ server is running on port ${port}.`); if (!store.linked()) announce(store) })
  setInterval(() => store.sweep(), HOUR * 1000).unref()
  for (const s of ['SIGTERM', 'SIGINT']) process.on(s, () => { server.close(); store.close(); process.exit() })
}
