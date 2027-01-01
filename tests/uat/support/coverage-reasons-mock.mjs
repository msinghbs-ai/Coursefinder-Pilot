// Sample data for Coverage & completeness with the recorded reasons (UI-CompletenessReasons). Invented providers and counts.
const REGIONS = [{ iso: 'AU', name: 'Australia', currency: 'AUD', tracked: true }]
const AT = '2026-12-30T00:00:00.000Z'
const id = (n) => `11111111-1111-1111-1111-11111111111${n}`
const PROVIDERS = [
  { n: 1, name: 'Sample University North', courses: 200, filled: [150, 180, 120, 130, 90, 190, 170] },
  { n: 2, name: 'Sample University South', courses: 80, filled: [70, 80, 20, 60, 10, 75, 80] },
]
const zeros = () => Array(7).fill(0)
export function coverageRows(section) {
  const rows = ['dashboard', 'international'].flatMap((scope) => PROVIDERS.map((p, i) => ({ scope, p, i })))
  return rows.map(({ scope, p }, k) => {
    const base = { scope, provider_id: id(p.n), yr: 2027, courses: p.courses, measured_at: AT, report_rows: rows.length }
    if (section === 'readers') return { ...base, readers: Array(7).fill('Yes'), cycle_copies: 10, fields_results: 5, fee_rule: true, schedules: 1, intake_rule: true, calendar_year: 2027, entry_sources: 1 }
    if (section === 'activity') return { ...base, activity: [] }
    return { ...base, country: 'AU', kind: 'university', display_name: p.name, cricos: `T0${p.n}`, complete: 5, priority_complete: 6, filled: p.filled, last_gaps: zeros(),
      core: [p.filled[1], p.filled[2], p.filled[3]], core_last: [0, 0, 0], matrix_signal: 0, matrix_last: 0, regions: k ? null : REGIONS }
  })
}
// official link and scholarships: nothing records "not published" for them (as the live read answers, 30 Dec 2026)
export const RECORDED = [true, false, true, true, true, true, false]
// Each missing value under one reason: a quarter not published, some held, some withdrawn (start dates only), the rest not fetched yet.
export function reasonRows() {
  return coverageRows('coverage').map((r) => {
    const missing = r.filled.map((n) => r.courses - n)
    const not_published = missing.map((n, i) => (RECORDED[i] ? Math.floor(n / 4) : 0)), held = missing.map((n) => Math.floor(n / 10)), withdrawn = missing.map((n, i) => (i === 3 ? Math.min(3, n) : 0))
    const not_fetched = missing.map((n, i) => n - not_published[i] - held[i] - withdrawn[i])
    return { scope: r.scope, provider_id: r.provider_id, yr: r.yr, courses: r.courses, measured_at: AT, report_rows: r.report_rows, missing, not_published,
      not_published_check_again: not_published.map((n) => Math.floor(n / 5)), held, withdrawn, not_fetched, not_fetched_page_stored: not_fetched.map((n) => Math.floor(n / 2)), not_published_recorded: RECORDED,
      oldest_not_published_check: '2026-12-11T02:00:00.000Z' }
  })
}
// reasons: a function of the call number, so a test can answer differently the second time
export const providerId = id
export async function mockCoverage(page, { reasons = () => reasonRows(), claims = [], readers } = {}) {
  const calls = []
  await page.route('**/rest/v1/rpc/admin_course_delivery_v1', (route) => {
    const section = route.request().postDataJSON().p_section
    calls.push(section)
    return route.fulfill({ json: coverageRows(section) })
  })
  await page.route('**/rest/v1/rpc/admin_university_claims_v1', (route) => {
    calls.push('claims')
    return claims.status ? route.fulfill({ status: claims.status, json: claims.json }) : route.fulfill({ json: claims })
  })
  await page.route('**/rest/v1/rpc/admin_reader_gap_queue_v1', (route) => {
    const args = route.request().postDataJSON().p_args
    calls.push('readers ' + args.offset)
    const answer = readers(args)
    return answer.status ? route.fulfill({ status: answer.status, json: answer.json }) : route.fulfill({ json: answer })
  })
  let n = 0
  await page.route('**/rest/v1/rpc/admin_coverage_reasons_v1', (route) => {
    calls.push('reasons')
    const answer = reasons(++n)
    return answer?.status ? route.fulfill({ status: answer.status, json: answer.json }) : route.fulfill({ json: answer })
  })
  return calls
}
