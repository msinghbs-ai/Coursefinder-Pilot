// CF-247 s817 (Platform Admin 20 Nov 2026 10:07): Platform Health as a plain-English executive view. Pure functions over the existing payload of
// admin_read('platform_health') (no new read): the top summary (overall health, AI spend in the last 24 hours against the daily cap, blockers, the
// Layer 4 waiting count) and Needs attention (failed scheduled jobs, stuck work, and connections that are down), each in plain words. Everything
// technical (every check, raw job names, schedules, error text, versions) stays under Technical details on the page.
const num = (v) => (Number.isFinite(Number(v)) ? Number(v) : null)
const detailOf = (c) => (c && c.detail && typeof c.detail === 'object' && !Array.isArray(c.detail) ? c.detail : {})
export const OVERALL_WORDS = { ok: 'Healthy', warning: 'Needs attention', critical: 'Something is broken', unknown: 'Not checked yet' }

// CF-247 UI-Untether-Cleanup (UNTETHER-01 §6, mockup 6 "Only live components"): a check the server marks skipped and has not run for two of the
// longest check cadences belongs to a switched-off job, and so do the issues it raised; an issue of no listed check that has not been seen for that
// long is frozen too. They leave the front of the page and are listed as no longer checked. A live check that goes quiet is not skipped, so it stays.
const at = (v) => { const t = Date.parse(v || ''); return Number.isFinite(t) ? t : null }
export function splitStopped(h) {
  const checks = Array.isArray(h?.checks) ? h.checks : [], issues = Array.isArray(h?.issues) ? h.issues : []
  const latest = Math.max(...checks.map((c) => at(c.checked_at)).filter((t) => t != null)), cadence = Math.max(...checks.map((c) => Number(c.cadence_minutes) || 0), 0)
  const none = { live: h, checks: [], issues: [] }
  if (!Number.isFinite(latest) || !cadence) return none
  const quiet = (v) => { const t = at(v); return t != null && latest - t > 2 * cadence * 60000 }
  const base = (k) => String(k || '').split(':')[0], byKey = new Map(checks.map((c) => [c.key, c]))
  const stoppedCheck = (c) => c.status === 'skipped' && quiet(c.checked_at)
  const stoppedIssue = (i) => { const c = byKey.get(base(i.check_key)); return c ? stoppedCheck(c) : quiet(i.last_seen) }
  const gone = { checks: checks.filter(stoppedCheck), issues: issues.filter(stoppedIssue) }
  if (!gone.checks.length && !gone.issues.length) return none
  const counts = { ...(h.counts || {}) }
  for (const i of gone.issues) if (Number(counts[i.severity]) > 0) counts[i.severity] = Number(counts[i.severity]) - 1
  return { live: { ...h, counts, checks: checks.filter((c) => !stoppedCheck(c)), issues: issues.filter((i) => !stoppedIssue(i)) }, ...gone }
}

export function execSummary(h) {
  const checks = Array.isArray(h?.checks) ? h.checks : [], issues = Array.isArray(h?.issues) ? h.issues : []
  const budget = detailOf(checks.find((c) => c.area === 'budgets'))
  const l4 = detailOf(checks.find((c) => c.area === 'Layer 4'))
  const spend = num(budget.openrouter_spend_24h_usd), cap = num(budget.ai_daily_ceiling_usd ?? budget.openrouter_daily_ceiling_usd)
  return {
    overall: ['ok', 'warning', 'critical'].includes(h?.overall) ? h.overall : 'unknown',
    spend, cap, spendShare: spend != null && cap ? Math.min(1, spend / cap) : null,
    blockers: issues.filter((i) => i.severity === 'critical').length,
    layer4: num(l4.pending), layer4Oldest: l4.oldest || null,
  }
}

const JOB_WORDS = {
  'scholarship-coverage-classify': 'The hourly scholarship classifier', 'scholarship-course-attribute-full': 'The nightly scholarship course loader',
  'no-page-propose': 'The hourly "no course page" proposer', 'admission-rule-runner': 'The admission rule runner', 'admission-rule-runner-b': 'The admission rule runner (B)',
  'admission-rule-runner-c': 'The admission rule runner (C)',
}
const jobWords = (j) => JOB_WORDS[j] || `The scheduled job "${String(j || 'unknown').replace(/[-_]/g, ' ')}"`
const timedOut = (e) => /statement timeout|canceling statement/i.test(String(e || ''))
const CONNECTIONS = [[/zoho/i, 'Zoho'], [/wix/i, 'Wix'], [/firecrawl/i, 'Firecrawl'], [/openrouter|(^|_)ai(_|$)/i, 'AI (OpenRouter)'], [/consumer|website|search_probe|search\/api/i, 'Website API']]

// failed jobs, stuck work and connections down: what a Platform Admin acts on. Each item: { kind, tone, title, why, fix? }
export function needsAttention(h) {
  const out = [], issues = Array.isArray(h?.issues) ? h.issues : []
  for (const i of issues) {
    const k = String(i.check_key || ''), d = typeof i.detail === 'object' && i.detail ? i.detail : {}
    if (/(^|:)layer3_/.test(k)) continue      // Layer 3 retired on 12 Oct 2026: the page leaves its sub-checks out, and so does this list
    if (k.startsWith('cron:failed:')) {
      const fails = /(\d+) failure\(s\) in the last 24 hours/.exec(String(i.title || ''))?.[1], lastFailed = /the last run failed/.test(String(i.title || ''))
      if (i.severity !== 'critical' && !lastFailed) continue      // a job that failed now and then but whose last run worked is a detail, not an action
      out.push({ kind: 'job', tone: i.severity === 'critical' ? 'critical' : 'warning', title: `${jobWords(d.job || k.slice(12))} ${lastFailed ? 'failed on its last run' : 'is failing'}`,
        why: `${timedOut(d.last_error) ? 'It ran out of time' : 'It stopped with an error'}${fails ? `; ${fails} failure${fails === '1' ? '' : 's'} in the last 24 hours` : ''}.` })
    } else if (k.startsWith('queue_watch:')) {
      out.push({ kind: 'stuck', tone: i.severity === 'critical' ? 'critical' : 'warning', title: `${String(i.title || '').replace(/:\s*stuck$/i, '')} is stuck`,
        why: d.reason ? `${String(d.reason).replace(/^\d+ waiting and nothing finished since/, 'Waiting work has not moved since')}.` : 'Work is waiting and not moving.', fix: d.resolve || null })
    } else {
      const conn = CONNECTIONS.find(([re]) => re.test(k) || re.test(String(i.area || '')))
      if (conn && (i.severity === 'critical' || /fail|down|not answer|unreachable/i.test(String(i.title || '')))) {
        out.push({ kind: 'connection', tone: i.severity === 'critical' ? 'critical' : 'warning', title: `${conn[1]}: a check is failing`, why: String(i.title || '').replace(/\s*\([^)]*\)\s*$/, '') + '.' })
      }
    }
  }
  const order = { critical: 0, warning: 1 }
  return out.sort((a, b) => (order[a.tone] ?? 9) - (order[b.tone] ?? 9))
}

// CF-247 s836 (Platform Admin 20 Nov 2026 14:40, S1-UI-Parity): the Dashboard's Active failures. Genuine failures and warnings only, from the open
// issues the Platform Health read already returns (no extra read): each issue is read through needsAttention above (a job whose last run failed or
// that is failing, stuck work, a connection that fails), and any other open critical or warning issue keeps its own title. Coverage watchdogs
// ("Fields below target are moving", field_stalled), a job that failed now and then but whose last run worked, Layer 3 (retired) and notes are left out.
const FAIL_HREF = { job: '#scheduled-jobs', stuck: '#platform-health', connection: '#platform-health', check: '#platform-health' }
export function dashboardFailures(h) {
  h = splitStopped(h).live
  const out = [], issues = Array.isArray(h?.issues) ? h.issues : []
  for (const i of issues) {
    const k = String(i.check_key || '')
    if (i.severity !== 'critical' && i.severity !== 'warning') continue
    if (/^field_stalled(:|$)/.test(k) || /(^|:)layer3_/.test(k)) continue
    const r = needsAttention({ issues: [i] })[0]
    if (r) { out.push({ ...r, key: k, href: FAIL_HREF[r.kind] }); continue }
    if (k.startsWith('cron:failed:') || k.startsWith('queue_watch:')) continue
    out.push({ kind: 'check', key: k, tone: i.severity, title: String(i.title || k).replace(/\s*\([^)]*\)\s*$/, ''), why: '', href: FAIL_HREF.check })
  }
  const order = { critical: 0, warning: 1 }
  return out.sort((a, b) => (order[a.tone] ?? 9) - (order[b.tone] ?? 9))
}
