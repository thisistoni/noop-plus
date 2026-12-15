// Everything the server keeps: one SQLite file, and the newest backups next to it.
import { createHash, randomBytes } from 'node:crypto'
import { mkdirSync } from 'node:fs'
import { join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'

export const now = () => Math.floor(Date.now() / 1000)
export const hash = s => createHash('sha256').update(s).digest('hex')
export const secret = () => randomBytes(32).toString('base64url')
/** Ten letters and digits that can't be mixed up, like K7QM-3XWPA. About 50 bits. */
export const code = () => {
  const a = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ', b = randomBytes(10)
  const s = [...b].map(x => a[x % 32]).join('')
  return s.slice(0, 5) + '-' + s.slice(5)
}
export const clean = s => String(s ?? '').toUpperCase().replace(/[^A-Z0-9]/g, '')

export const KINDS = ['day', 'workout', 'note', 'profile']

export function openStore(dir) {
  mkdirSync(join(dir, 'backups'), { recursive: true })
  const db = new DatabaseSync(join(dir, 'noop.db'))
  db.exec(`
    PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;
    CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS record (kind TEXT, id TEXT, json TEXT NOT NULL, PRIMARY KEY (kind, id));
    CREATE TABLE IF NOT EXISTS app (id TEXT PRIMARY KEY, name TEXT, redirects TEXT, created INTEGER, used INTEGER, approved INTEGER DEFAULT 0);
    CREATE TABLE IF NOT EXISTS token (hash TEXT PRIMARY KEY, kind TEXT, app TEXT REFERENCES app(id) ON DELETE CASCADE, name TEXT, created INTEGER, expires INTEGER, extra TEXT);
  `)
  const q = {}
  const run = (sql, ...a) => (q[sql] ??= db.prepare(sql)).run(...a)
  const get = (sql, ...a) => (q[sql] ??= db.prepare(sql)).get(...a)
  const all = (sql, ...a) => (q[sql] ??= db.prepare(sql)).all(...a)
  const s = {
    dir, run, get, all,
    close: () => db.close(),
    meta: k => get('SELECT v FROM meta WHERE k = ?', k)?.v,
    setMeta: (k, v) => v == null ? run('DELETE FROM meta WHERE k = ?', k) : run('INSERT INTO meta VALUES (?, ?) ON CONFLICT DO UPDATE SET v = excluded.v', k, String(v)),
    tx(f) { db.exec('BEGIN IMMEDIATE'); try { const r = f(); db.exec('COMMIT'); return r } catch (e) { db.exec('ROLLBACK'); throw e } },

    // MARK: tokens. Only their hashes are stored.
    issue(kind, { app = null, name = null, ttl = null, extra = null } = {}) {
      const t = secret()
      run('INSERT INTO token VALUES (?, ?, ?, ?, ?, ?, ?)', hash(t), kind, app, name, now(), ttl && now() + ttl, extra && JSON.stringify(extra))
      return t
    },
    token(kind, t) { return t ? get('SELECT * FROM token WHERE hash = ? AND kind = ? AND (expires IS NULL OR expires > ?)', hash(t), kind, now()) : undefined },
    sweep() {
      run('DELETE FROM token WHERE expires IS NOT NULL AND expires <= ?', now())
      run('DELETE FROM app WHERE approved = 0 AND created < ?', now() - 3600)
    },

    // MARK: readings
    put(kind, id, data) { run('INSERT INTO record VALUES (?, ?, ?) ON CONFLICT DO UPDATE SET json = excluded.json', kind, id, JSON.stringify(data)) },
    drop(kind, id) { run('DELETE FROM record WHERE kind = ? AND id = ?', kind, id) },
    one(kind, id) { const r = get('SELECT json FROM record WHERE kind = ? AND id = ?', kind, id); return r && JSON.parse(r.json) },
    range(kind, from, to) { return all('SELECT json FROM record WHERE kind = ? AND id >= ? AND id <= ? ORDER BY id', kind, from, to + '~').map(r => JSON.parse(r.json)) },
    last(kind) { const r = get('SELECT json FROM record WHERE kind = ? ORDER BY id DESC LIMIT 1', kind); return r && JSON.parse(r.json) },
    counts() { return Object.fromEntries(all('SELECT kind, COUNT(*) n FROM record GROUP BY kind').map(r => [r.kind, r.n])) },

    /** The code that links a phone. Valid until it's used. */
    linkCode(fresh = false) { if (fresh || !s.meta('code')) s.setMeta('code', code()); return s.meta('code') },
    linked: () => get("SELECT COUNT(*) n FROM token WHERE kind = 'phone'").n
  }
  if (!s.meta('epoch')) s.setMeta('epoch', secret().slice(0, 12))      // tells a phone when it talks to a new, empty server
  if (!s.meta('mcp')) s.setMeta('mcp', 'off')
  return s
}
