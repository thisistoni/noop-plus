// Who is asking, and fetching an AI app's own description without letting it point us into a private network.
import { lookup } from 'node:dns'
import { request } from 'node:https'
import { BlockList, isIP } from 'node:net'

const list = (cidrs) => {
  const b = new BlockList()
  for (const c of cidrs) { const [a, n] = c.split('/'); b.addSubnet(a, Number(n), a.includes(':') ? 'ipv6' : 'ipv4') }
  return b
}
// https://www.cloudflare.com/ips/ (they change rarely)
const CLOUDFLARE = list(['173.245.48.0/20', '103.21.244.0/22', '103.22.200.0/22', '103.31.4.0/22', '141.101.64.0/18', '108.162.192.0/18', '190.93.240.0/20', '188.114.96.0/20',
  '197.234.240.0/22', '198.41.128.0/17', '162.158.0.0/15', '104.16.0.0/13', '104.24.0.0/14', '172.64.0.0/13', '131.0.72.0/22',
  '2400:cb00::/32', '2606:4700::/32', '2803:f800::/32', '2405:b500::/32', '2405:8100::/32', '2a06:98c0::/29', '2c0f:f248::/32'])
// Two lists: in one, ::ffff:0:0/96 would match every IPv4 address there is.
const PRIVATE = { ipv4: list(['0.0.0.0/8', '10.0.0.0/8', '100.64.0.0/10', '127.0.0.0/8', '169.254.0.0/16', '172.16.0.0/12', '192.0.0.0/24', '192.0.2.0/24', '192.88.99.0/24', '192.168.0.0/16',
  '198.18.0.0/15', '198.51.100.0/24', '203.0.113.0/24', '224.0.0.0/4', '240.0.0.0/4']), ipv6: list([
  '::/127', '::ffff:0:0/96', '64:ff9b::/96', '64:ff9b:1::/48', '100::/64', '2001::/23', '2001:db8::/32', '2002::/16', 'fc00::/7', 'fe80::/10', 'ff00::/8']) }

const plain = ip => String(ip ?? '').trim().replace(/^\[|\]$/g, '').replace(/^::ffff:(\d+\.\d+\.\d+\.\d+)$/i, '$1')
const family = ip => isIP(ip) === 6 ? 'ipv6' : 'ipv4'
export const isPublic = ip => { ip = plain(ip); return isIP(ip) > 0 && !PRIVATE[family(ip)].check(ip, family(ip)) }
// Where plain http may go: a home network, a VPN like Tailscale (100.64/10, fd7a::/48), this machine. A list of what's
// allowed rather than what isn't, so NAT64, 6to4 and Teredo addresses, which lead to public IPv4 ones, stay out.
const HOME = { ipv4: list(['10.0.0.0/8', '100.64.0.0/10', '127.0.0.0/8', '169.254.0.0/16', '172.16.0.0/12', '192.168.0.0/16']), ipv6: list(['::1/128', 'fc00::/7', 'fe80::/10']) }
/** Whether an address is in the person's own network. ::ffff:7f00:1 is 127.0.0.1, however it's written. */
export const isHome = ip => {
  ip = plain(ip); if (!isIP(ip)) return false
  if (isIP(ip) === 6) {
    const h = new URL(`http://[${ip}]`).hostname.slice(1, -1), m = /^::ffff:([\da-f]{1,4}):([\da-f]{1,4})$/i.exec(h)
    if (m) ip = [m[1], m[2]].flatMap(x => [parseInt(x, 16) >> 8, parseInt(x, 16) & 255]).join('.')
  }
  return HOME[family(ip)].check(ip, family(ip))
}

/** What TRUST_PROXY can be: left out, how many proxies stand in front, or this for a Cloudflare tunnel. */
export const TUNNEL = 'cloudflare-tunnel'
export const trustOk = t => !t || t === TUNNEL || /^\d+$/.test(t)

/** Who the nearest proxy says it spoke to: the last address in X-Forwarded-For, the ones before it can be made up. */
const forwarded = q => String(q.headers['x-forwarded-for'] ?? '').split(',').map(plain).filter(x => isIP(x))

/**
 * The address a request came from. Headers count only when TRUST_PROXY is set.
 *
 * A number says how many proxies stand in front (Caddy, Traefik or Nginx: 1). Each adds the address it saw to the
 * right of X-Forwarded-For, so we count from the right and never read what the sender wrote on the left. When that
 * address is Cloudflare's, Cloudflare's own CF-Connecting-IP names the person, which nobody else can set on a
 * request that came through Cloudflare.
 *
 * Through a Cloudflare tunnel the request comes from the tunnel's program, at a private address, straight or with a
 * proxy in between. Then CF-Connecting-IP names the person, too. From outside nobody can fake it as long as the
 * tunnel is the only way in, which the server can't see for itself, so it has to be said. Someone who reached the
 * proxy past the tunnel is still told apart where the proxy names a public address that isn't the one in the header.
 */
export function peer(q, trust) {
  let ip = plain(q.socket.remoteAddress)
  const chain = forwarded(q), cf = plain(q.headers['cf-connecting-ip'])
  if (trust === TUNNEL) {
    const last = chain.at(-1)
    if (!isPublic(ip)) ip = last && isPublic(last) ? last : isIP(cf) ? cf : last ?? ip
    return ip.slice(0, 60)
  }
  const n = Number(trust) || 0
  if (n > 0) {
    if (chain.length >= n) ip = chain[chain.length - n]
    if (isIP(cf) && isIP(ip) && CLOUDFLARE.check(ip, family(ip))) ip = cf
  }
  return ip.slice(0, 60)
}
/** Whether this came through a Cloudflare tunnel that TRUST_PROXY doesn't mention, so that everyone looks like one person. */
export const tunnelUnset = (q, trust) => trust !== TUNNEL && isIP(plain(q.headers['cf-connecting-ip'])) > 0 && !isPublic(peer(q, trust))

/**
 * Reads a small JSON document over https from a public address only. The address is checked after the name is
 * looked up, and the connection goes to exactly that address, so a name can't switch to 127.0.0.1 in between.
 * No redirects, no other ports, at most 10 KB, 5 seconds.
 */
export function fetchJson(url, { max = 10_000, timeout = 5000 } = {}) {
  return new Promise((resolve, reject) => {
    let u; try { u = new URL(url) } catch { return reject(new Error('That isn’t an address')) }
    if (u.protocol !== 'https:' || u.port || u.username || u.password) return reject(new Error('Only https on the usual port'))
    if (isIP(plain(u.hostname)) && !isPublic(u.hostname)) return reject(new Error('That address is private'))
    const guard = (host, o, done) => lookup(host, { all: true, family: o?.family ?? 0 }, (e, found) => {
      if (e) return done(e)
      if (!found.length || found.some(a => !isPublic(a.address))) return done(new Error('That address is private'))
      o?.all ? done(null, found) : done(null, found[0].address, found[0].family)
    })
    const r = request(u, { method: 'GET', lookup: guard, timeout, headers: { accept: 'application/json', 'user-agent': 'NoopPlusServer/1' } }, res => {
      if (res.statusCode !== 200) { res.resume(); return reject(new Error(`It answered ${res.statusCode}`)) }
      const c = []; let n = 0
      res.on('data', x => { n += x.length; if (n > max) { r.destroy(); reject(new Error('Too large')) } else c.push(x) })
      res.on('end', () => { try { resolve({ body: JSON.parse(Buffer.concat(c).toString('utf8')), cache: res.headers['cache-control'] ?? '' }) } catch { reject(new Error('That isn’t JSON')) } })
      res.on('error', reject)
    })
    r.on('timeout', () => r.destroy(new Error('No answer in time')))
    r.on('error', reject)
    r.end()
  })
}
