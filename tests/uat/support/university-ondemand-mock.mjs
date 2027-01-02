// The one-university panel (Reader workbench › Universities, s2399) for the local specs: a sample 'view', the button that opens it, and a bridge that
// carries its Admit step to the spec's own mocks of public.admin_basic_admit_now_v1 and public.admit_now_status_v1, which is what the database does.
const RPC = 'https://example.supabase.co/rest/v1/rpc/'

export const sampleView = (uni, over = {}) => ({
  provider_id: uni.id, name: uni.name, year: 2027,
  find: { map: { at: '2027-01-01T00:00:00Z', state: 'done', refused: null, addresses: 120 }, profile: null, courses: 12, courses_without_page: 2,
    roles: [{ role: 'course', found: 14, stored: 10, missing: 3, failed: 1 }, { role: 'fee_list', found: 2, stored: 2, missing: 0, failed: 0 }] },
  capture: { pages: 12, oldest: '2026-12-20T00:00:00Z', newest: '2027-01-02T00:00:00Z', missing: 3 },
  settings: [{ field: 'fees', module: 'fees', on_version: 1, on_since: '2026-12-01T00:00:00Z', saved: null, tested: null, checked: null, may_switch_on: false }],
  rules: [], versions: [], tests: [], reviewers: ['reviewer one'],
  admit_fields: ['links', 'fees', 'intakes'].map((field) => ({ field, ready: field === 'links' ? null : true })), last_admit: null,
  can: { test: false, switch_on: false, admit: true, find: false }, ...over,
})

/** Calls one of the spec's own mocks from the page, so its counters and gates see the request. */
const through = (page, name, body) => page.evaluate(async ([u, b]) => { const r = await fetch(u, { method: 'POST', body: b }); return { status: r.status, text: await r.text() } }, [RPC + name, JSON.stringify(body)])

export async function bridgeUniversityOnDemand(page, uni, over = {}) {
  await page.route(`${RPC}admin_university_ondemand_v1`, async (r) => {
    const { p_action, p_args } = r.request().postDataJSON() || {}
    if (p_action === 'view') return r.fulfill({ json: sampleView(uni, over) })
    if (p_action !== 'admit') return r.fulfill({ status: 400, json: { message: 'INVALID_INPUT: action', code: '22023' } })
    const a = await through(page, 'admin_basic_admit_now_v1', { p_request: { universities: [p_args.provider_id], fields: p_args.fields } })
    return r.fulfill(a.status === 200 ? { json: { bundle: JSON.parse(a.text).request_id, requests: [] } } : { status: a.status, body: a.text })
  })
  await page.route(`${RPC}admit_now_university_status_v1`, async (r) => {
    const id = (r.request().postDataJSON() || {}).p_bundle
    const a = await through(page, 'admit_now_status_v1', { p_request: id })
    if (a.status !== 200) return r.fulfill({ status: a.status, contentType: 'application/json', body: a.text })
    const s = JSON.parse(a.text), fields = Object.fromEntries(Object.entries(s.universities?.[0] || {}).filter(([, v]) => v && typeof v === 'object' && !Array.isArray(v)))
    return r.fulfill({ json: { bundle: s.request_id, found: true, settled: s.state !== 'running', provider_id: uni.id, fields } })
  })
}

/** Opens or closes the panel of a university's row. */
export const toggleOnDemand = (page, id) => page.locator(`[data-university-ondemand-row="${id}"]`).click()
/** The workflow's own steps for that university, in the panel's last fold (what the row's Run now button opened before s2399). */
export async function openRowRun(page, id) {
  const b = page.locator(`[data-university-ondemand-row="${id}"]`)
  if (await b.getAttribute('aria-expanded') !== 'true') await b.click()
  await page.locator('[data-university-more] > summary').click()
  return page.locator(`[data-run-now-row-panel="${id}"]`)
}
