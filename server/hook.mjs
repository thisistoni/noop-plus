// Tells another service when a new day is ready, signed the way Standard Webhooks does it (standardwebhooks.com).
// Set only through WEBHOOK_URL and WEBHOOK_SECRET, so nothing the app or an AI app sends can make the server call an address.
import { createHmac, randomBytes } from 'node:crypto'
import { lookup } from 'node:dns'
import { request as http } from 'node:http'
import { request as https } from 'node:https'
import { isIP } from 'node:net'
import { isPublic } from './net.mjs'

const SCORES = ['recovery', 'sleep_score']
const MINUTE = 60_000, PAUSES = [MINUTE, 5 * MINUTE, 30 * MINUTE, 2 * 60 * MINUTE, 6 * 60 * MINUTE]

/** The webhook-signature header: HMAC-SHA256 over id.timestamp.body with the secret's bytes, as v1,base64. */
export const sign = (key, id, ts, body) => 'v1,' + createHmac('sha256', key).update(`${id}.${ts}.${body}`).digest('base64')

/** The address and the key, or null with a line in the log saying why it's off. Unset means off, silently. */
export function hookConfig(url, secret, warn = console.warn) {
  if (!url) return null
  const no = why => { warn(`WEBHOOK_URL is set, but ${why}, so no webhooks are sent.`); return null }
  let u; try { u = new URL(url) } catch { return no('it isn’t an address') }
  if (u.protocol !== 'https:' && u.protocol !== 'http:') return no('it isn’t an http or https address')
  const ip = u.hostname.replace(/^\[|\]$/g, '')
  if (u.protocol === 'http:' && isIP(ip) && isPublic(ip)) return no('plain http is only for addresses in your own network. Use https')
  const s = String(secret ?? '').trim().replace(/^whsec_/, '')
  if (!s) return no('WEBHOOK_SECRET isn’t. Make one with: echo whsec_$(openssl rand -base64 32)')
  const key = /^[A-Za-z0-9+/]+={0,2}$/.test(s) ? Buffer.from(s, 'base64') : Buffer.alloc(0)
  if (key.length < 24) return no('WEBHOOK_SECRET is too short or isn’t base64. Make one with: echo whsec_$(openssl rand -base64 32)')
  return { url: u, key }
}

/** The person's date now, or in UTC while the phone hasn't sent its time zone. */
const today = (tz, ms = Date.now()) => { try { return new Intl.DateTimeFormat('en-CA', { timeZone: tz ?? 'UTC' }).format(ms) } catch { return new Date(ms).toISOString().slice(0, 10) } }
const shift = (d, n) => new Date(Date.parse(d) + n * 864e5).toISOString().slice(0, 10)

/**
 * day.ready once per date, when a synced day first has a sleep or recovery score and is today or yesterday.
 * day.changed when one of those scores changes later. Events wait `settle` ms and are merged per date until
 * they're first tried, so a phone that syncs many times in a row sends one. The queue is in the database, so
 * retries survive a restart; after the last pause it gives up with one line in the log.
 */
export function webhook(store, { url = process.env.WEBHOOK_URL, secret = process.env.WEBHOOK_SECRET, settle = 20_000, pauses = PAUSES, timeout = 10_000, warn = console.warn } = {}) {
  const c = hookConfig(url, secret, warn)
  if (!c) return { days() {}, stop() {} }
  const host = c.url.host, send = c.url.protocol === 'https:' ? https : http
  let timer = null, busy = false, stopped = false

  const post = row => new Promise((resolve, reject) => {
    const ts = Math.floor(Date.now() / 1000)
    // Plain http only to addresses in the person's own network, checked after the name is looked up.
    const guard = (h, o, done) => lookup(h, { all: true, family: o?.family ?? 0 }, (e, found) => {
      if (e) return done(e)
      if (send === http && (!found.length || found.some(a => isPublic(a.address)))) return done(Object.assign(new Error('plain http only goes to addresses in your own network'), { final: true }))
      o?.all ? done(null, found) : done(null, found[0].address, found[0].family)
    })
    const q = send(c.url, { method: 'POST', lookup: guard, timeout, headers: { 'content-type': 'application/json', 'user-agent': 'NoopPlusServer/1',
      'webhook-id': row.id, 'webhook-timestamp': String(ts), 'webhook-signature': sign(c.key, row.id, ts, row.body) } }, res => {
      res.resume()
      res.statusCode >= 200 && res.statusCode < 300 ? resolve() : reject(new Error(`it answered ${res.statusCode}`))
    })
    q.on('timeout', () => q.destroy(new Error('no answer in time')))
    q.on('error', reject)
    q.end(row.body)
  })

  const pump = () => {
    clearTimeout(timer); timer = null
    if (busy || stopped) return
    const row = store.get('SELECT * FROM hook ORDER BY next LIMIT 1')
    if (!row) return
    if (row.next > Date.now()) { timer = setTimeout(pump, Math.min(row.next - Date.now(), 2 ** 31 - 1)); timer.unref(); return }
    busy = true
    post(row).then(() => { if (!stopped) store.run('DELETE FROM hook WHERE id = ?', row.id) }, e => {
      if (stopped) return
      if (e.final || row.tries >= pauses.length) {
        store.run('DELETE FROM hook WHERE id = ?', row.id)
        warn(`Webhook to ${host} gave up on ${row.event} for ${row.date} after ${row.tries + 1} tries: ${e.message}.`)
      } else store.run('UPDATE hook SET tries = tries + 1, next = ? WHERE id = ?', Date.now() + pauses[row.tries], row.id)
    }).finally(() => { busy = false; pump() })
  }

  const queue = (event, date, scores) => {
    // One waiting event per date: a newer sync updates it instead of adding another, as long as it hasn't been tried.
    const w = store.get('SELECT * FROM hook WHERE date = ? AND tries = 0', date)
    if (w) return store.run('UPDATE hook SET body = ?, next = ? WHERE id = ?', JSON.stringify({ ...JSON.parse(w.body), ...scores }), Date.now() + settle, w.id)
    const id = 'msg_' + randomBytes(16).toString('base64url')
    store.run('INSERT INTO hook VALUES (?, ?, ?, ?, 0, ?)', id, event, date, JSON.stringify({ event, id, time: new Date().toISOString(), date, ...scores }), Date.now() + settle)
    for (const r of store.all('SELECT id FROM hook ORDER BY next DESC LIMIT -1 OFFSET 50')) store.run('DELETE FROM hook WHERE id = ?', r.id)
  }

  /** Days a sync just stored. `quiet` for the first sync into an empty server, which only notes what's there. */
  const days = (list, quiet = false) => {
    const now = today(store.one('profile', 'me')?.tz), from = shift(now, -1), seen = JSON.parse(store.meta('hook-days') ?? '{}')
    for (const d of list) {
      const date = d?.date, scores = Object.fromEntries(SCORES.map(k => [k, typeof d?.[k] === 'number' ? d[k] : null]))
      if (typeof date !== 'string' || date < from || date > now || SCORES.every(k => scores[k] == null)) continue
      const before = seen[date]; seen[date] = scores
      if (quiet) continue
      if (!before) queue('day.ready', date, scores)
      else if (SCORES.some(k => before[k] !== scores[k])) queue('day.changed', date, scores)
    }
    store.setMeta('hook-days', JSON.stringify(Object.fromEntries(Object.entries(seen).filter(([k]) => k >= shift(now, -7)))))
    pump()
  }

  console.log(`Webhooks go to ${host}.`)
  pump()      // what was waiting before a restart
  return { days, stop() { stopped = true; clearTimeout(timer) } }
}
