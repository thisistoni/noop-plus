// The read-only MCP side: what an AI may look at, over Streamable HTTP. No sessions.
// Speaks 2026-07-28 (every request stands alone) and the earlier versions that open with `initialize`.
const MODERN = ['2026-07-28'], LEGACY = ['2025-11-25', '2025-06-18', '2025-03-26']
const V = 'io.modelcontextprotocol/protocolVersion', INFO = { name: 'noop-plus', title: 'Noop+', version: '0.1.0' }
const CAPS = { tools: {} }

const INSTRUCTIONS = `Readings from the person's own fitness strap, synced from the Noop+ app. Read only.
Recovery, sleep score and strain go from 0 to 100. Recovery from 67 is recovered, 34 to 66 steady, below 34 run down. It compares the night with the person's own normal.
A day belongs to the date the person woke up on: sleep is the night before, strain and steps are that day's. Strain grows more slowly the higher it gets.
Missing values weren't measured. Never invent one. Start with get_today, use get_days for single days and get_trend for anything longer than a few weeks.`

const METRICS = {
  recovery: 'recovery, 0 to 100', sleep_score: 'sleep score, 0 to 100', strain: 'strain, 0 to 100', asleep_min: 'minutes asleep', deep_min: 'minutes of deep sleep',
  rem_min: 'minutes of REM sleep', efficiency_pct: 'share of the time in bed asleep, %', hrv_ms: 'heart rate variability, ms', resting_bpm: 'resting heart rate, bpm',
  breathing: 'breaths per minute asleep', skin_temp_diff_c: 'skin temperature, °C from normal', spo2_pct: 'blood oxygen, %', steps: 'steps'
}
const date = d => ({ type: 'string', pattern: '^\\d{4}-\\d{2}-\\d{2}$', description: d })
const obj = (properties, required = []) => ({ type: 'object', properties, required, additionalProperties: false })

class Bad extends Error {}
const day = (v, name) => {
  if (typeof v !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(v) || isNaN(Date.parse(v))) throw new Bad(`${name} must be a date like 2026-12-15`)
  return v
}
const back = (d, n) => new Date(Date.parse(d) - n * 864e5).toISOString().slice(0, 10)
const span = (a, b) => Math.round((Date.parse(b) - Date.parse(a)) / 864e5) + 1
const mean = v => v.length ? Math.round(v.reduce((a, b) => a + b, 0) / v.length * 10) / 10 : null
const slim = d => { const { heart_by_hour, ...r } = d; return r }

export const TOOLS = [
  {
    name: 'get_today', title: 'Today', description: "The newest day with all of its readings, the person's normal ranges, the strain that suits today, and what they noted about the day before.",
    inputSchema: obj({}),
    run: s => {
      const d = s.last('day')
      if (!d) throw new Bad('Nothing has been synced yet.')
      const p = s.one('profile', 'me') ?? {}
      return { today: slim(d), noted_the_day_before: s.one('note', d.date)?.yes ?? null, person: p.person ?? null, normal_ranges: p.normal ?? null, strain_that_suits_today: p.strain_target ?? null, synced_at: s.meta('synced') ?? null }
    }
  },
  {
    name: 'get_days', title: 'Single days', description: 'Every reading for each day in a range: scores, sleep, heart, temperature, steps. At most 92 days at once.',
    inputSchema: obj({ from: date('First day'), to: date('Last day, included') }, ['from', 'to']),
    run: (s, a) => {
      const f = day(a.from, 'from'), t = day(a.to, 'to')
      if (f > t) throw new Bad('from must not be later than to')
      if (span(f, t) > 92) throw new Bad('At most 92 days at once. Use get_trend for longer periods.')
      return { days: s.range('day', f, t).map(slim) }
    }
  },
  {
    name: 'get_trend', title: 'Averages over time', description: 'Weekly or monthly averages of one reading, for months or years.',
    inputSchema: obj({ metric: { type: 'string', enum: Object.keys(METRICS), description: Object.entries(METRICS).map(([k, v]) => `${k}: ${v}`).join('; ') }, from: date('First day'), to: date('Last day, included'), by: { type: 'string', enum: ['week', 'month'], default: 'week' } }, ['metric', 'from', 'to']),
    run: (s, a) => {
      if (!METRICS[a.metric]) throw new Bad('Unknown metric. Use one of: ' + Object.keys(METRICS).join(', '))
      const f = day(a.from, 'from'), t = day(a.to, 'to'), by = a.by ?? 'week', g = new Map()
      if (!['week', 'month'].includes(by)) throw new Bad('by must be week or month')
      for (const d of s.range('day', f, t)) {
        if (typeof d[a.metric] !== 'number') continue
        const k = by === 'month' ? d.date.slice(0, 7) : back(d.date, (new Date(d.date).getUTCDay() + 6) % 7)
        g.set(k, [...g.get(k) ?? [], d[a.metric]])
      }
      return { metric: a.metric, meaning: METRICS[a.metric], by, periods: [...g].map(([k, v]) => ({ [by === 'week' ? 'week_starting' : 'month']: k, average: mean(v), lowest: Math.min(...v), highest: Math.max(...v), days: v.length })) }
    }
  },
  {
    name: 'get_workouts', title: 'Workouts', description: 'Workouts in a range with sport, length, strain and heart rate. Newest first, at most 200.',
    inputSchema: obj({ from: date('First day'), to: date('Last day, included'), sport: { type: 'string', description: 'Only this sport, for example Running' } }, ['from', 'to']),
    run: (s, a) => {
      let w = s.range('workout', day(a.from, 'from'), day(a.to, 'to')).reverse()
      if (a.sport) w = w.filter(x => String(x.sport).toLowerCase() === String(a.sport).toLowerCase())
      return { count: w.length, workouts: w.slice(0, 200) }
    }
  },
  {
    name: 'get_heart_rate', title: 'Heart rate through a day', description: 'Average heart rate in each clock hour of one day, in bpm.',
    inputSchema: obj({ date: date('The day') }, ['date']),
    run: (s, a) => {
      const d = s.one('day', day(a.date, 'date'))
      if (!d?.heart_by_hour) throw new Bad('There is no hourly heart rate for that day.')
      return { date: d.date, hours: d.heart_by_hour.map((bpm, h) => ({ hour: String(h).padStart(2, '0') + ':00', bpm })).filter(x => x.bpm) }
    }
  },
  {
    name: 'get_habits', title: 'What habits do to recovery', description: 'For everything the person notes (alcohol, late coffee, stress and so on): average recovery the morning after, with it and without it, and on how many days.',
    inputSchema: obj({}),
    run: s => {
      const h = new Map(), add = (q, k, v) => { if (!h.has(q)) h.set(q, { with: [], without: [] }); h.get(q)[k].push(v) }
      for (const n of s.range('note', '0', '9')) {
        const r = s.one('day', n.date)?.recovery
        if (typeof r !== 'number') continue
        for (const q of n.yes ?? []) add(q, 'with', r)
        for (const q of n.no ?? []) add(q, 'without', r)
      }
      return { note: 'A few days prove nothing. Be careful below five on either side.', habits: [...h].map(([habit, v]) => ({ habit, recovery_with: mean(v.with), days_with: v.with.length, recovery_without: mean(v.without), days_without: v.without.length })) }
    }
  }
]
const LIST = TOOLS.map(({ run, ...t }) => ({ ...t, annotations: { title: t.title, readOnlyHint: true, openWorldHint: false } }))

const fail = (id, code, message, data) => ({ jsonrpc: '2.0', id: id ?? null, error: { code, message, ...data && { data } } })

/** One JSON-RPC message in, `{ status, body }` out. */
export function handle(store, m, headers) {
  if (!m || Array.isArray(m) || typeof m !== 'object' || m.jsonrpc !== '2.0' || typeof m.method !== 'string') return { status: 400, body: fail(m?.id, -32600, 'Send one JSON-RPC request at a time') }
  if (m.id === undefined) return { status: 202 }
  const p = m.params && typeof m.params === 'object' ? m.params : {}, asked = p._meta?.[V], modern = asked !== undefined
  if (modern) {
    if (!MODERN.includes(asked)) return { status: 400, body: fail(m.id, -32022, 'Unsupported protocol version', { supported: [...MODERN, ...LEGACY], requested: asked }) }
    const bad = headers['mcp-protocol-version'] !== asked || headers['mcp-method'] !== m.method || (m.method === 'tools/call' && headers['mcp-name'] !== p.name)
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
      if (!t) return { status: 200, body: fail(m.id, -32602, `Unknown tool: ${p.name}`) }
      try {
        const r = t.run(store, p.arguments ?? {})
        return ok({ content: [{ type: 'text', text: JSON.stringify(r) }], structuredContent: r })
      } catch (e) {
        if (!(e instanceof Bad)) throw e
        return ok({ content: [{ type: 'text', text: e.message }], isError: true })
      }
    }
  }
  return { status: modern ? 404 : 200, body: fail(m.id, -32601, 'Method not found') }
}
