// What an AI may read. Every answer says how fresh the data is and which time zone its times are in.
// Errors are written for the model: what was wrong, and what to call instead.
export class Bad extends Error {}

/** Every reading a day can have, with its unit. nap_min is added up from the naps. */
export const METRICS = {
  recovery: ['0–100', 'recovery. From 67 recovered, 34 to 66 steady, below 34 run down'],
  sleep_score: ['0–100', 'sleep score of the main night'],
  strain: ['0–100', 'strain, the load on the heart that day'],
  asleep_min: ['minutes', 'asleep in the main night'],
  deep_min: ['minutes', 'deep sleep'],
  rem_min: ['minutes', 'REM sleep'],
  light_min: ['minutes', 'light sleep'],
  efficiency_pct: ['%', 'share of the time in bed spent asleep'],
  nap_min: ['minutes', 'asleep in naps that ended that day'],
  sleep_need_min: ['minutes', 'sleep to aim for that night: the need, plus catching up, less naps. The sleep score uses the need alone'],
  sleep_debt_min: ['minutes', 'sleep debt going into the main night'],
  hrv_ms: ['ms', 'heart rate variability asleep'],
  resting_bpm: ['bpm', 'resting heart rate'],
  breathing: ['breaths per minute', 'breathing rate asleep'],
  skin_temp_diff_c: ['°C', 'skin temperature against the person’s normal'],
  spo2_pct: ['%', 'blood oxygen'],
  steps: ['steps', 'steps that day'],
  stress: ['0–3', 'average stress through the day, 0 calm to 3 high'],
  unrecorded_min: ['minutes', 'minutes of the day the strap recorded nothing'],
}
const NAMES = Object.keys(METRICS)
// Things newer versions of the phone app send. Until it does, tools say so instead of treating them as unmeasured.
const NEWER = { naps: 'day.naps', sleep_need_min: 'day.sleep_need_min', sleep_debt_min: 'day.sleep_debt_min', stress: 'day.stress', unrecorded_min: 'day.unrecorded_min',
  logs: 'day.logs', time_zone: 'profile.tz', sleep_tonight: 'profile.sleep_tonight', minute_heart_rate: 'workout.heart_by_minute' }
const notSent = (s, names) => { const f = s.fields(); return names.filter(n => !f.has(NEWER[n])) }
const NOT_SENT = 'The phone app hasn’t sent these yet, so they are missing, not zero.'

// MARK: Dates and times

const back = (d, n) => new Date(Date.parse(d) - n * 864e5).toISOString().slice(0, 10)
const span = (a, b) => Math.round((Date.parse(b) - Date.parse(a)) / 864e5) + 1
const day = (v, name) => {
  const t = typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) ? Date.parse(v + 'T00:00:00Z') : NaN
  if (isNaN(t) || new Date(t).toISOString().slice(0, 10) !== v) throw new Bad(`${name} must be a real date like 2026-12-15`)
  return v
}
const valid = (v, name) => v === undefined ? undefined : day(v, name)
const order = (f, t, most) => {
  if (f > t) throw new Bad('from must not be later than to. Swap them.')
  if (most && span(f, t) > most) throw new Bad(`At most ${most} days at once.`)
}
const zone = tz => { try { return typeof tz === 'string' && new Intl.DateTimeFormat('en', { timeZone: tz }) ? tz : null } catch { return null } }
const parts = (ms, tz) => Object.fromEntries(new Intl.DateTimeFormat('en-CA', { timeZone: tz, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit' })
  .formatToParts(ms).map(p => [p.type, p.value]))
const offset = (ms, tz) => { const p = parts(ms, tz); return Math.round((Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second) - Math.floor(ms / 1000) * 1000) / 6e4) }
const plus = m => (m < 0 ? '-' : '+') + String(Math.floor(Math.abs(m) / 60)).padStart(2, '0') + ':' + String(Math.abs(m) % 60).padStart(2, '0')
/** A phone time like 2026-12-01T18:00, with its offset once the time zone is known. Times that have one stay as they are. */
const at = (local, tz) => {
  if (typeof local !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/.test(local) || /(Z|[+-]\d{2}:\d{2})$/.test(local) || !tz) return local ?? null
  const guess = Date.parse(local.slice(0, 16) + ':00Z'), o = offset(guess - offset(guess, tz) * 6e4, tz)
  return local.slice(0, 16) + plus(o)
}
const wall = t => String(t).slice(0, 16)                  // the clock time on the phone, whatever offset follows
const later = (local, min) => new Date(Date.parse(wall(local) + ':00Z') + min * 6e4).toISOString().slice(0, 16)
const nowIn = tz => { const ms = Date.now(); if (!tz) return new Date(ms).toISOString().slice(0, 16) + 'Z'; const p = parts(ms, tz); return `${p.year}-${p.month}-${p.day}T${p.hour}:${p.minute}` + plus(offset(ms, tz)) }

// MARK: Numbers

const round = (v, n = 1) => v == null ? null : Math.round(v * 10 ** n) / 10 ** n
const mean = v => v.length ? round(v.reduce((a, b) => a + b, 0) / v.length) : null
const median = v => { if (!v.length) return null; const s = [...v].sort((a, b) => a - b), m = s.length >> 1; return round(s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2) }
const stats = v => ({ average: mean(v), median: median(v), lowest: v.length ? Math.min(...v) : null, highest: v.length ? Math.max(...v) : null, days: v.length })
const value = (d, m) => m === 'nap_min' && Array.isArray(d.naps) ? d.naps.reduce((a, n) => a + (Number(n.asleep_min) || 0), 0) : typeof d[m] === 'number' ? d[m] : null
const metric = (m, name = 'metric') => { if (!METRICS[m]) throw new Bad(`Unknown ${name} "${m}". Use one of: ${NAMES.join(', ')}.`); return m }
/** Normal approximation of Welch's test, as the app does it. Two-sided. */
const chance = (a, b) => {
  const ma = a.reduce((x, y) => x + y, 0) / a.length, mb = b.reduce((x, y) => x + y, 0) / b.length
  const v = (l, m) => l.length > 1 ? l.reduce((x, y) => x + (y - m) ** 2, 0) / (l.length - 1) : 0
  const se = Math.sqrt(v(a, ma) / a.length + v(b, mb) / b.length)
  if (!se) return ma === mb ? 1 : 0
  const z = Math.abs(ma - mb) / se / Math.SQRT2, t = 1 / (1 + 0.3275911 * z)
  const erf = 1 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * Math.exp(-z * z)
  return 1 - erf
}

// MARK: What every answer shares

const about = s => {
  const tz = zone(s.one('profile', 'me')?.tz), synced = s.meta('synced') ?? null, newest = s.last('day')?.date ?? null, now = nowIn(tz)
  const since = synced ? round((Date.now() - Date.parse(synced)) / 864e5) : null
  const o = { time_zone: tz, now_local: now, synced_at: synced, days_since_sync: since, newest_day: newest, days_behind: newest ? Math.max(0, span(newest, now.slice(0, 10)) - 1) : null }
  if (!tz) o.note = 'The phone hasn’t sent its time zone yet. Times are its clock times without an offset, and now_local is in UTC.'
  if (since > 2) o.warning = `The phone last synced ${Math.floor(since)} days ago, so the newest days are missing. Opening Noop+ on the phone syncs it.`
  return o
}
const dayOut = (d, tz, note, only) => {
  const { heart_by_hour, naps, logs, ...r } = d
  if (Array.isArray(naps)) r.naps = naps.map(n => ({ ...n, start: at(n.start, tz), end: at(n.end, tz) }))
  if (Array.isArray(logs)) r.logs = logs.map(l => ({ at: at(l.at, tz), what: l.what }))
  if (note) r.noted_about_the_day_before = { yes: note.yes ?? [], no: note.no ?? [] }
  if (!only) return r
  const keep = new Set(['date', ...only, ...only.includes('nap_min') ? ['naps'] : []])
  return Object.fromEntries(Object.entries(r).filter(([k]) => keep.has(k) || (k === 'noted_about_the_day_before' && keep.has('noted'))))
}

// MARK: Schemas

// Nullable as anyOf rather than a list of types, which some clients can't read.
const orNull = x => ({ anyOf: [x, { type: 'null' }] })
const N = orNull({ type: 'number' }), S = orNull({ type: 'string' }), STR = { type: 'string' }, OBJ = orNull({ type: 'object' })
const arr = items => ({ type: 'array', items })
const obj = (properties, required = []) => ({ type: 'object', properties, required, additionalProperties: false })
const date = d => ({ type: 'string', pattern: '^\\d{4}-\\d{2}-\\d{2}$', description: d })
const ABOUT = { type: 'object', description: 'How fresh the data is', properties: { time_zone: S, now_local: STR, synced_at: S, days_since_sync: N, newest_day: S, days_behind: N, note: STR, warning: STR }, required: ['now_local', 'days_since_sync'] }
const DAY = { type: 'object', required: ['date'], properties: { date: STR, ...Object.fromEntries(NAMES.filter(n => n !== 'nap_min').map(n => [n, N])), fell_asleep: S, woke_up: S,
  naps: arr({ type: 'object', properties: { start: S, end: S, asleep_min: N } }), logs: arr({ type: 'object', properties: { at: S, what: S } }),
  noted_about_the_day_before: { type: 'object', properties: { yes: arr(STR), no: arr(STR) } } } }
const out = (properties, required = []) => ({ type: 'object', properties: { ...properties, data_as_of: ABOUT, not_sent_yet: arr(STR), note: STR }, required: [...required, 'data_as_of'] })
const STATS = { type: 'object', properties: { average: N, median: N, lowest: N, highest: N, days: { type: 'integer' } } }
const metricIn = d => ({ type: 'string', enum: NAMES, description: d })
const UNITS = 'Units: ' + NAMES.map(n => `${n} ${METRICS[n][0]}`).join(', ') + '.'

// MARK: Habits and logs

/** Each night's start as a phone clock time, from the day it ends in. */
const nights = days => days.filter(d => /^\d{2}:\d{2}/.test(d.fell_asleep ?? '')).map(d => ({ start: (d.fell_asleep >= '12:00' ? back(d.date, 1) : d.date) + 'T' + d.fell_asleep.slice(0, 5), date: d.date }))
/** A log belongs to the morning after the next night that starts within 18 hours, as in the app. */
const morning = (t, n) => {
  const w = wall(t), x = n.find(z => z.start > w && Date.parse(z.start + ':00Z') - Date.parse(w + ':00Z') < 18 * 36e5)
  return x ? x.date : w.slice(11) < '04:00' ? w.slice(0, 10) : back(w.slice(0, 10), -1)
}
/** Everything answered or logged, with the days it was there and the days it wasn't. */
const habits = s => {
  const out = new Map(), days = s.every('day'), add = (name, source) => { const k = source + '|' + name.toLowerCase(); if (!out.has(k)) out.set(k, { name, source, with: new Set(), without: new Set() }); return out.get(k) }
  for (const n of s.every('note')) { for (const q of n.yes ?? []) add(q, 'answer').with.add(n.date); for (const q of n.no ?? []) add(q, 'answer').without.add(n.date) }
  const n = nights(days), logs = days.flatMap(d => Array.isArray(d.logs) ? d.logs.filter(l => l?.what && l.at) : [])
  for (const l of logs.sort((a, b) => wall(a.at) < wall(b.at) ? -1 : 1)) { const h = add(String(l.what), 'log'); h.first ??= wall(l.at).slice(0, 10); h.with.add(morning(l.at, n)) }
  for (const h of out.values()) if (h.source === 'log') for (const d of days) if (d.date > h.first && !h.with.has(d.date)) h.without.add(d.date)
  return [...out.values()]
}

// MARK: The tools

export const TOOLS = [
  {
    name: 'get_today', title: 'Today',
    description: 'Start here. The newest day and the one before with all readings, the person’s normal ranges, the strain that suits today, tonight’s sleep need, and how fresh the data is.',
    inputSchema: obj({}),
    outputSchema: out({ today: DAY, yesterday: orNull(DAY), normal_ranges: OBJ, strain_that_suits_today: OBJ, sleep_tonight: OBJ, person: OBJ }, ['today']),
    run: s => {
      const d = s.last('day')
      if (!d) throw new Bad('Nothing has been synced yet. The person needs to link Noop+ on their phone to this server, under Settings, Your server.')
      const p = s.one('profile', 'me') ?? {}, tz = zone(p.tz), y = s.one('day', back(d.date, 1)), a = about(s)
      const r = { today: dayOut(d, tz, s.one('note', d.date)), yesterday: y ? dayOut(y, tz, s.one('note', y.date)) : null, normal_ranges: p.normal ?? null,
        strain_that_suits_today: p.strain_target ?? null, sleep_tonight: p.sleep_tonight ?? null, person: p.person ?? null, data_as_of: a }
      if (d.date !== a.now_local.slice(0, 10)) r.note = `Today isn’t synced yet. "today" is ${d.date}, the newest day there is.`
      const miss = notSent(s, ['naps', 'sleep_need_min', 'sleep_debt_min', 'sleep_tonight', 'stress', 'logs', 'time_zone'])
      if (miss.length) { r.not_sent_yet = miss; r.note = [r.note, NOT_SENT].filter(Boolean).join(' ') }
      return r
    }
  },
  {
    name: 'get_days', title: 'Single days',
    description: 'Every reading for each day in a range, with naps, logs (what the person tapped, with times) and their answers about the day before. At most 92 days; use get_trend or compare_periods for longer. A day is the date the person woke up on: its sleep is the night before.',
    inputSchema: obj({ from: date('First day'), to: date('Last day, included'), fields: { type: 'array', items: { type: 'string', enum: [...NAMES, 'naps', 'logs', 'noted', 'fell_asleep', 'woke_up'] }, description: 'Only these readings, to keep the answer short. Leave out for everything.' } }, ['from', 'to']),
    outputSchema: out({ days: arr(DAY) }, ['days']),
    run: (s, a) => {
      const f = day(a.from, 'from'), t = day(a.to, 'to'), tz = zone(s.one('profile', 'me')?.tz)
      order(f, t, 92)
      if (a.fields != null && (!Array.isArray(a.fields) || !a.fields.length)) throw new Bad('fields must be a list of reading names, or left out.')
      const notes = new Map(s.range('note', f, t).map(n => [n.date, n]))
      const r = { days: s.range('day', f, t).map(d => dayOut(d, tz, notes.get(d.date), a.fields)), data_as_of: about(s) }
      if (!r.days.length) r.note = `No days between ${f} and ${t}. The data runs up to ${r.data_as_of.newest_day ?? 'nothing yet'}.`
      return r
    }
  },
  {
    name: 'compare_periods', title: 'Compare periods',
    description: 'Average, median, lowest and highest of some readings in up to four periods, for questions like "sleep this week against last month". ' + UNITS,
    inputSchema: obj({
      metrics: { type: 'array', items: metricIn('A reading'), minItems: 1, maxItems: 8 },
      periods: { type: 'array', minItems: 1, maxItems: 4, items: obj({ from: date('First day'), to: date('Last day, included'), label: { type: 'string', description: 'A name, like "this week"' } }, ['from', 'to']) }
    }, ['metrics', 'periods']),
    outputSchema: out({ units: { type: 'object' }, periods: arr({ type: 'object', properties: { label: S, from: STR, to: STR, days_with_data: { type: 'integer' }, readings: { type: 'object', additionalProperties: STATS }, change_from_first: { type: 'object' } } }) }, ['periods']),
    run: (s, a) => {
      if (!Array.isArray(a.metrics) || !a.metrics.length || a.metrics.length > 8) throw new Bad('metrics must be a list of one to eight readings.')
      if (!Array.isArray(a.periods) || !a.periods.length || a.periods.length > 4) throw new Bad('periods must be a list of one to four {from, to} pairs.')
      const ms = a.metrics.map(m => metric(m))
      const periods = a.periods.map((p, i) => {
        const f = day(p?.from, `periods[${i}].from`), t = day(p?.to, `periods[${i}].to`); order(f, t, 3700)
        const days = s.range('day', f, t)
        return { label: p.label ?? null, from: f, to: t, days_with_data: days.length, readings: Object.fromEntries(ms.map(m => [m, stats(days.map(d => value(d, m)).filter(v => v != null))])) }
      })
      for (const p of periods.slice(1)) p.change_from_first = Object.fromEntries(ms.map(m => [m, p.readings[m].average != null && periods[0].readings[m].average != null ? round(p.readings[m].average - periods[0].readings[m].average) : null]))
      const r = { units: Object.fromEntries(ms.map(m => [m, METRICS[m][0]])), periods, data_as_of: about(s) }
      const miss = notSent(s, ms.filter(m => NEWER[m] || m === 'nap_min').map(m => m === 'nap_min' ? 'naps' : m))
      if (miss.length) { r.not_sent_yet = miss; r.note = NOT_SENT }
      return r
    }
  },
  {
    name: 'get_trend', title: 'A reading over time',
    description: 'One reading by day, week or month over months or years: average, lowest, highest and number of days in each. Weeks start on Monday. ' + UNITS,
    inputSchema: obj({ metric: metricIn('The reading'), from: date('First day'), to: date('Last day, included'), by: { type: 'string', enum: ['day', 'week', 'month'], default: 'week' } }, ['metric', 'from', 'to']),
    outputSchema: out({ metric: STR, unit: STR, meaning: STR, by: STR, periods: arr({ type: 'object', properties: { start: STR, average: N, lowest: N, highest: N, days: { type: 'integer' } } }) }, ['metric', 'periods']),
    run: (s, a) => {
      const m = metric(a.metric), f = day(a.from, 'from'), t = day(a.to, 'to'), by = a.by ?? 'week'
      if (!['day', 'week', 'month'].includes(by)) throw new Bad('by must be day, week or month')
      order(f, t, by === 'day' ? 366 : null)
      const g = new Map()
      for (const d of s.range('day', f, t)) {
        const v = value(d, m); if (v == null) continue
        const k = by === 'month' ? d.date.slice(0, 7) + '-01' : by === 'week' ? back(d.date, (new Date(d.date).getUTCDay() + 6) % 7) : d.date
        g.set(k, [...g.get(k) ?? [], v])
      }
      const r = { metric: m, unit: METRICS[m][0], meaning: METRICS[m][1], by, periods: [...g].map(([k, v]) => { const x = stats(v); return { start: k, average: x.average, lowest: x.lowest, highest: x.highest, days: x.days } }), data_as_of: about(s) }
      const miss = notSent(s, NEWER[m] ? [m] : m === 'nap_min' ? ['naps'] : [])
      if (miss.length) { r.not_sent_yet = miss; r.note = NOT_SENT }
      else if (!r.periods.length) r.note = `No ${m} between ${f} and ${t}.`
      return r
    }
  },
  {
    name: 'get_habit_effect', title: 'What a habit does',
    description: 'For something the person answers (alcohol, late coffee…) or logs with a tap (Coffee, Sauna…): a reading on days with it against days without, the difference, and on how many days. Answers are compared with the morning they were given, logs with the morning after the next night. Always tell the person the number of days; below five on either side it means nothing yet.',
    inputSchema: obj({ habit: { type: 'string', description: 'Its name, like Alcohol or Coffee. Leave out for all of them. list_options names them.' }, metric: { ...metricIn('The reading to compare'), default: 'recovery' } }),
    outputSchema: out({ metric: STR, unit: STR, how: STR, effects: arr({ type: 'object', properties: { habit: STR, source: { type: 'string', enum: ['answer', 'log'] }, with: { type: 'object' }, without: { type: 'object' }, difference: N, enough_days: { type: 'boolean' }, could_be_chance: orNull({ type: 'boolean' }), says: STR } }) }, ['metric', 'effects']),
    run: (s, a) => {
      const m = metric(a.metric ?? 'recovery'), all = habits(s)
      if (!all.length) throw new Bad('Nothing has been answered or logged yet, so there is nothing to compare.' + (notSent(s, ['logs']).length ? ' The phone app hasn’t sent logs yet either.' : ''))
      const pick = a.habit == null ? all : all.filter(h => h.name.toLowerCase() === String(a.habit).trim().toLowerCase())
      if (!pick.length) throw new Bad(`Nothing called "${a.habit}". There is: ${[...new Set(all.map(h => h.name))].join(', ')}.`)
      const vals = new Map(s.every('day').map(d => [d.date, value(d, m)]))
      const effects = pick.map(h => {
        const w = [...h.with].map(d => vals.get(d)).filter(v => v != null), wo = [...h.without].map(d => vals.get(d)).filter(v => v != null)
        const enough = Math.min(w.length, wo.length) >= 5, diff = w.length && wo.length ? round(mean(w) - mean(wo)) : null, p = diff == null ? null : chance(w, wo)
        const counts = `${w.length} day${w.length === 1 ? '' : 's'} with it and ${wo.length} without`
        const says = diff == null ? `Nothing to compare yet: ${counts}.`
          : !enough ? `${counts}. That’s too few to mean anything yet; it takes at least five of each.`
          : `${diff === 0 ? 'The same' : `${Math.abs(diff)} ${METRICS[m][0] === '0–100' ? 'points' : METRICS[m][0]} ${diff > 0 ? 'higher' : 'lower'}`} with it, over ${counts}.${p >= 0.05 ? ' That could be chance.' : ''}`
        return { habit: h.name, source: h.source, with: { average: mean(w), days: w.length }, without: { average: mean(wo), days: wo.length }, difference: diff, enough_days: enough, could_be_chance: diff == null ? null : !enough || p >= 0.05, says }
      })
      return { metric: m, unit: METRICS[m][0], how: 'An answer is given in the morning about the day before and is compared with that morning’s readings. A log counts for the morning after the next night; days without it count from the first time it was logged.', effects, data_as_of: about(s) }
    }
  },
  {
    name: 'list_workouts', title: 'Workouts',
    description: 'Workouts with sport, start time, length, strain, heart rate and distance, newest first. Use an id with get_heart_rate to see the heart rate minute by minute.',
    inputSchema: obj({ from: date('First day. Leave out for the newest.'), to: date('Last day, included'), sport: { type: 'string', description: 'Only sports whose name contains this, like run' }, limit: { type: 'integer', minimum: 1, maximum: 200, default: 50 }, offset: { type: 'integer', minimum: 0, default: 0 } }),
    outputSchema: out({ total: { type: 'integer' }, offset: { type: 'integer' }, next_offset: orNull({ type: 'integer' }), workouts: arr({ type: 'object', properties: { id: STR, start: S, sport: S, minutes: N, strain: N, average_bpm: N, highest_bpm: N, distance_m: N, energy_kcal: N, minute_heart_rate: { type: 'boolean' } } }) }, ['total', 'workouts']),
    run: (s, a) => {
      const f = valid(a.from, 'from') ?? '0000', t = valid(a.to, 'to') ?? '9999', tz = zone(s.one('profile', 'me')?.tz)
      if (a.from && a.to) order(f, t)
      const limit = a.limit ?? 50, skip = a.offset ?? 0
      if (!Number.isInteger(limit) || limit < 1 || limit > 200 || !Number.isInteger(skip) || skip < 0) throw new Bad('limit must be 1 to 200 and offset 0 or more.')
      let w = s.pairs('workout', f, t).reverse()
      if (a.sport) w = w.filter(([, x]) => String(x.sport ?? '').toLowerCase().includes(String(a.sport).trim().toLowerCase()))
      const page = w.slice(skip, skip + limit).map(([id, x]) => {
        const { heart_by_minute, start, ...r } = x
        return { id, start: at(start, tz), ...r, minute_heart_rate: Array.isArray(heart_by_minute) && heart_by_minute.some(Boolean) }
      })
      const r = { total: w.length, offset: skip, next_offset: skip + limit < w.length ? skip + limit : null, workouts: page, data_as_of: about(s) }
      if (!w.length && a.sport) r.note = `No workouts match "${a.sport}". Sports there are: ${[...new Set(s.every('workout').map(x => x.sport).filter(Boolean))].join(', ') || 'none yet'}.`
      return r
    }
  },
  {
    name: 'get_heart_rate', title: 'Heart rate',
    description: 'Heart rate in bpm: minute by minute through one workout (give workout_id from list_workouts), or the average of each hour of one day (give date).',
    inputSchema: obj({ workout_id: { type: 'string', description: 'An id from list_workouts' }, date: date('A day, for hourly heart rate') }),
    outputSchema: out({ resolution: { type: 'string', enum: ['minute', 'hour'] }, workout: OBJ, date: S, average: N, highest: N, lowest: N, readings: arr({ type: 'object', properties: { at: S, bpm: N } }) }, ['resolution', 'readings']),
    run: (s, a) => {
      if (!!a.workout_id === !!a.date) throw new Bad('Give one of the two: workout_id (an id from list_workouts) or date.')
      const tz = zone(s.one('profile', 'me')?.tz)
      const hourly = (d, from = '00', to = '23') => (d?.heart_by_hour ?? []).map((bpm, h) => ({ at: at(`${d.date}T${String(h).padStart(2, '0')}:00`, tz), bpm, h: String(h).padStart(2, '0') }))
        .filter(x => x.bpm && x.h >= from && x.h <= to).map(({ h, ...x }) => x)
      const sum = l => { const v = l.map(x => x.bpm); return { average: mean(v), highest: v.length ? Math.max(...v) : null, lowest: v.length ? Math.min(...v) : null } }
      if (a.date) {
        const d = s.one('day', day(a.date, 'date')), l = hourly(d)
        if (!l.length) throw new Bad(d ? `There is no heart rate for ${a.date}.` : `${a.date} isn’t synced. The data runs up to ${s.last('day')?.date ?? 'nothing yet'}.`)
        return { resolution: 'hour', date: d.date, ...sum(l), readings: l, data_as_of: about(s) }
      }
      const w = s.one('workout', String(a.workout_id))
      if (!w) throw new Bad('No workout with that id. Call list_workouts and copy an id from there.')
      const { heart_by_minute, ...info } = w, start = wall(w.start ?? '')
      const workout = { id: a.workout_id, ...info, start: at(w.start, tz) }
      if (Array.isArray(heart_by_minute) && heart_by_minute.some(Boolean)) {
        const l = heart_by_minute.map((bpm, i) => ({ at: at(later(start, i), tz), bpm })).filter(x => typeof x.bpm === 'number' && x.bpm > 0)
        return { resolution: 'minute', workout, ...sum(l), readings: l, data_as_of: about(s) }
      }
      const end = later(start, Math.max(0, (w.minutes ?? 60) - 1)), l = hourly(s.one('day', start.slice(0, 10)), start.slice(11, 13), end.slice(0, 10) === start.slice(0, 10) ? end.slice(11, 13) : '23')
      const why = notSent(s, ['minute_heart_rate']).length ? 'The phone app hasn’t sent minute-by-minute heart rate for workouts yet.' : 'There is no minute-by-minute heart rate for this workout.'
      return { resolution: 'hour', workout, ...sum(l), readings: l, note: why + ' These are averages of whole clock hours, so they mix in the time before and after the workout.', data_as_of: about(s) }
    }
  },
  {
    name: 'list_options', title: 'What there is',
    description: 'The names to use with the other tools: readings with units and how many days have each, the sports, the habits and logs, and which days exist.',
    inputSchema: obj({}),
    outputSchema: out({ first_day: S, last_day: S, days: { type: 'integer' }, metrics: arr({ type: 'object', properties: { name: STR, unit: STR, meaning: STR, days: { type: 'integer' } } }), sports: arr({ type: 'object', properties: { name: STR, workouts: { type: 'integer' } } }), habits: arr({ type: 'object', properties: { name: STR, source: STR, days_with: { type: 'integer' }, days_without: { type: 'integer' } } }) }, ['metrics']),
    run: s => {
      const days = s.every('day'), sports = new Map()
      for (const w of s.every('workout')) if (w.sport) sports.set(w.sport, (sports.get(w.sport) ?? 0) + 1)
      const r = { first_day: days[0]?.date ?? null, last_day: days.at(-1)?.date ?? null, days: days.length,
        metrics: NAMES.map(n => ({ name: n, unit: METRICS[n][0], meaning: METRICS[n][1], days: days.filter(d => value(d, n) != null).length })),
        sports: [...sports].sort((a, b) => b[1] - a[1]).map(([name, workouts]) => ({ name, workouts })),
        habits: habits(s).map(h => ({ name: h.name, source: h.source, days_with: h.with.size, days_without: h.without.size })), data_as_of: about(s) }
      const miss = notSent(s, Object.keys(NEWER))
      if (miss.length) { r.not_sent_yet = miss; r.note = NOT_SENT }
      return r
    }
  }
]
