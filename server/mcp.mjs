// The read-only MCP side: what an AI may look at, over Streamable HTTP. No sessions.
// Speaks 2026-07-28 (every request stands alone) and the earlier versions that open with `initialize`.
import { Bad, TOOLS } from './tools.mjs'

const MODERN = ['2026-07-28'], LEGACY = ['2025-11-25', '2025-06-18', '2025-03-26']
const V = 'io.modelcontextprotocol/protocolVersion', INFO = { name: 'noop-plus', title: 'Noop+', version: '0.2.0' }
const CAPS = { tools: {} }

const INSTRUCTIONS = `Readings from the person's own fitness strap, synced from the Noop+ app on their phone. Read only.
Recovery, sleep score and strain go from 0 to 100. Recovery from 67 is recovered, 34 to 66 steady, below 34 run down. It compares the night with the person's own normal. Stress goes from 0 (calm) to 3 (high).
A day belongs to the date the person woke up on: sleep is the night before, strain and steps are that day's.
Missing values weren't measured; never invent one. Fields listed in not_sent_yet are ones the phone app doesn't send yet. Every answer has data_as_of: check days_since_sync before saying anything about "today".
Start with get_today. Use get_days for single days, compare_periods to set periods side by side, get_trend for a reading over months, get_habit_effect for what a habit does (always say on how many days), list_workouts and get_heart_rate for training, and list_options for the names of readings, sports and habits.`

const LIST = TOOLS.map(({ run, ...t }) => ({ ...t, annotations: { title: t.title, readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false } }))
/** Header values that aren't plain ASCII come as =?base64?…?=. */
const decoded = v => { const m = /^=\?base64\?([A-Za-z0-9+/=]*)\?=$/.exec(v ?? ''); return m ? Buffer.from(m[1], 'base64').toString('utf8') : v }

const fail = (id, code, message, data) => ({ jsonrpc: '2.0', id: id ?? null, error: { code, message, ...data && { data } } })

/** One JSON-RPC message in, `{ status, body }` out. */
export function handle(store, m, headers) {
  if (!m || Array.isArray(m) || typeof m !== 'object' || m.jsonrpc !== '2.0' || typeof m.method !== 'string') return { status: 400, body: fail(m?.id, -32600, 'Send one JSON-RPC request at a time') }
  if (m.id === undefined) return { status: 202 }
  const p = m.params && typeof m.params === 'object' ? m.params : {}, asked = p._meta?.[V], modern = asked !== undefined
  if (modern) {
    if (!MODERN.includes(asked)) return { status: 400, body: fail(m.id, -32022, 'Unsupported protocol version', { supported: [...MODERN, ...LEGACY], requested: asked }) }
    const bad = headers['mcp-protocol-version'] !== asked || headers['mcp-method'] !== m.method || (m.method === 'tools/call' && decoded(headers['mcp-name']) !== p.name)
    if (bad) return { status: 400, body: fail(m.id, -32020, 'The MCP headers are missing or don’t match the request') }
  } else if (headers['mcp-protocol-version'] && ![...MODERN, ...LEGACY].includes(headers['mcp-protocol-version'])) {
    return { status: 400, body: fail(m.id, -32022, 'Unsupported protocol version', { supported: [...MODERN, ...LEGACY], requested: headers['mcp-protocol-version'] }) }
  }
  const ok = (r, cache) => ({
    status: 200, body: { jsonrpc: '2.0', id: m.id, result: modern ? { resultType: 'complete', ...r, ...cache && { ttlMs: 3600000, cacheScope: 'private' }, _meta: { 'io.modelcontextprotocol/serverInfo': INFO } } : r }
  })
  switch (m.method) {
    case 'server/discover': return ok({ supportedVersions: [...MODERN, ...LEGACY], capabilities: CAPS, instructions: INSTRUCTIONS }, true)
    case 'initialize': if (modern) break; return ok({ protocolVersion: LEGACY.includes(p.protocolVersion) ? p.protocolVersion : LEGACY[0], capabilities: CAPS, serverInfo: INFO, instructions: INSTRUCTIONS })
    case 'ping': if (modern) break; return ok({})
    case 'tools/list': return ok({ tools: LIST }, true)
    case 'tools/call': {
      const t = TOOLS.find(x => x.name === p.name)
      if (!t) return { status: 200, body: fail(m.id, -32602, `Unknown tool: ${p.name}. Call tools/list for the tools there are.`) }
      try {
        const args = p.arguments ?? {}
        if (typeof args !== 'object' || Array.isArray(args)) throw new Bad('arguments must be an object')
        const r = t.run(store, args)
        return ok({ content: [{ type: 'text', text: JSON.stringify(r) }], structuredContent: r })
      } catch (e) {
        if (!(e instanceof Bad)) throw e
        return ok({ content: [{ type: 'text', text: e.message }], isError: true })
      }
    }
  }
  return { status: modern ? 404 : 200, body: fail(m.id, -32601, 'Method not found') }
}
