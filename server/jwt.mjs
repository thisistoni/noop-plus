// The signed note an AI app may send with a token request instead of a secret (private_key_jwt, RFC 7523).
// ChatGPT does this: its client ID document names a jwks_uri with its public keys.
import { createPublicKey, verify } from 'node:crypto'

export const ASSERTION = 'urn:ietf:params:oauth:client-assertion-type:jwt-bearer'
const ALGS = { RS256: { kty: 'RSA' }, ES256: { kty: 'EC', crv: 'P-256', dsaEncoding: 'ieee-p1363' } }
export const ALG_NAMES = Object.keys(ALGS)
const part = s => JSON.parse(Buffer.from(s, 'base64url').toString('utf8'))
const now = () => Math.floor(Date.now() / 1000)
const bare = u => String(u).replace(/\/+$/, '')

/** Who the note says it's from, read without checking anything: only to find the app when client_id is left out. */
export const peek = jwt => { try { return part(String(jwt).split('.')[1])?.iss } catch { return undefined } }

/** The claims of a JWT that one of these public keys signed, or null. Only RS256 (2048 bits and up) and ES256. */
export function signed(jwt, keys) {
  const p = typeof jwt === 'string' && jwt.length < 8000 ? jwt.split('.') : []
  if (p.length !== 3 || !p.every(x => /^[\w-]+$/.test(x))) return null
  let h, c; try { h = part(p[0]); c = part(p[1]) } catch { return null }
  const a = ALGS[h?.alg]
  if (!a || h.crit || !c || typeof c !== 'object' || Array.isArray(c)) return null
  const data = Buffer.from(p[0] + '.' + p[1]), sig = Buffer.from(p[2], 'base64url')
  for (const k of keys) {
    // A key says what it's for; one meant for something else, or for another alg, never counts.
    if (k?.kty !== a.kty || (a.crv && k.crv !== a.crv) || (k.use && k.use !== 'sig') || (k.alg && k.alg !== h.alg) || (h.kid != null && k.kid !== h.kid)) continue
    try {
      const key = createPublicKey({ key: k, format: 'jwk' })
      if (a.kty === 'RSA' && key.asymmetricKeyDetails.modulusLength < 2048) continue
      if (verify('sha256', data, { key, dsaEncoding: a.dsaEncoding }, sig)) return c
    } catch {}
  }
  return null
}

/**
 * Checks client assertions against the keys an app publishes. Keys are fetched with the same guarded fetch as client
 * ID documents and kept for as long as they say (one minute to one hour); an unknown key fetches them again, at most
 * once a minute, so a rotated key works without letting a stranger make us fetch on every request.
 */
export function assertions(fetchClient) {
  const sets = new Map(), used = new Map()      // jwks_uri → { keys, until, at }; client + jti → when it runs out
  const keysOf = async (uri, fresh) => {
    let s = sets.get(uri)
    if (!s || s.until < now() || (fresh && s.at < now() - 60)) {
      const got = await fetchClient(uri, { max: 50_000 }), keys = got?.body?.keys
      if (!Array.isArray(keys)) throw new Error('No keys there')
      const age = Number(/max-age=(\d+)/.exec(got.cache ?? '')?.[1] ?? 300)
      s = { keys: keys.slice(0, 20), until: now() + Math.min(3600, Math.max(60, age)), at: now() }
      if (sets.size > 100) sets.delete(sets.keys().next().value)
      sets.set(uri, s)
    }
    return s.keys
  }
  /** Whether the note is the app's own (its keys signed it, it names itself), for us (issuer or token endpoint), fresh and new. */
  // `why` is told which check failed, for the server's log: without it a refused app is a riddle. Nothing secret goes there.
  return async (jwt, { client, auth, audiences, why = () => {} }) => {
    let c = null
    if (Array.isArray(auth.jwks)) c = signed(jwt, auth.jwks)
    else if (auth.jwks_uri) { try { c = signed(jwt, await keysOf(auth.jwks_uri)) ?? signed(jwt, await keysOf(auth.jwks_uri, true)) } catch (e) { why('its keys could not be read: ' + e.message); return false } }
    if (!c) { why('no published key signed it, or it is not RS256 or ES256'); return false }
    if (c.iss !== client || c.sub !== client) { why('iss or sub is not the client_id'); return false }
    const aud = [c.aud].flat(), t = now()
    if (!aud.length || !aud.every(x => typeof x === 'string') || !aud.some(x => audiences.some(y => bare(x) === bare(y)))) { why('aud is ' + JSON.stringify(c.aud ?? null).slice(0, 200)); return false }
    // At most an hour ahead: a note that's good for days could be replayed long after it leaks.
    if (!Number.isFinite(c.exp) || c.exp <= t || c.exp > t + 3600 || (c.nbf != null && !(c.nbf <= t + 60)) || (c.iat != null && !(c.iat <= t + 60))) { why(`its times don't fit: exp ${c.exp}, nbf ${c.nbf}, iat ${c.iat}, now ${t}`); return false }
    if (c.jti != null) {
      if (typeof c.jti !== 'string' || !c.jti || c.jti.length > 200) { why('its jti is not a short string'); return false }
      const k = client + ' ' + c.jti
      if (used.get(k) > t) { why('its jti was used before'); return false }
      if (used.size > 10_000) for (const [x, until] of used) if (until <= t || used.size > 10_000) used.delete(x)
      used.set(k, c.exp)
    }
    return true
  }
}
