// Mocked answers for public.admin_firecrawl_acceptance_v1 and public.admin_automation_control (OPS/UI lane). Shapes follow the server functions in
// supabase/migrations-archive/20261108170000_cf247_lane_funnels.sql. Nothing reaches a real backend.
const NOW = new Date().toISOString()
const ago = (h) => new Date(Date.now() - h * 3600000).toISOString()
const soon = (m) => new Date(Date.now() + m * 60000).toISOString()

export const FIRECRAWL = {
  at: NOW, unit: 'credits', note: 'Credits are counted by the platform; the vendor bill is not shown here and credits are not money.',
  allowance: { plan_credits: 100000, monthly_limit_credits: 100000, stop_at_remaining_credits: 3000, plan_tier: 'standard', period_start: ago(24 * 20), period_end: soon(60 * 24 * 10) },
  vendor: { remaining_credits: 100228, read_at: ago(0.2), age_minutes: 12, fresh: true, estimated_now_credits: 100190, used_since_reading_credits: 38, above_plan: true },
  sync: { job: 'firecrawl-credit', schedule: '*/15 * * * *', active: true, next_run: soon(3), last_start: ago(0.2), last_status: 'succeeded' },
  floor: { setting: 'firecrawl / priority_floor_course_search', credits: 20000, applies: true, room_credits: 80190, under_floor: false, switched_off: false },
  daily: { budget_on: true, total_credits: 4000, used_today: 2020, billed_today: 40,
    groups: [{ group: 'course_search', label: 'Finding course pages', share: 800, used: 1776, refused: 209, left: 0 }, { group: 'reads', label: 'Reading pages', share: 1200, used: 153, refused: 90, left: 1047 },
      { group: 'scholarships', label: 'Scholarships', share: 800, used: 0, refused: 864, left: 800 }],
    days: [{ day: '2026-11-08', group: 'reads', credits: 153 }, { day: '2026-11-07', group: 'reads', credits: 900 }, { day: '2026-11-07', group: 'course_search', credits: 760 }], days_shown: 7 },
  usage: { window_hours: 24, by_group: [{ group: 'reads', credits_window: 153, credits_period: 5100, on_demand_window: 0 }, { group: 'scholarships', credits_window: 0, credits_period: null, on_demand_window: 0 }],
    by_purpose: [{ purpose: 'scrape', group: 'reads', credits_window: 153, calls_window: 51, last_at: ago(0.5) }] },
}

// controls: the audited control calls the page made are collected in `calls`
// The lane funnels panel is retired (UI-Untether-Cleanup, 25 Dec 2026); this helper keeps its name and mocks the Firecrawl allowance read and the job control.
export async function mockLaneFunnels(page, { firecrawl = FIRECRAWL } = {}) {
  const calls = []
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_firecrawl_acceptance_v1', (r) => r.fulfill({ json: firecrawl }))
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_automation_control', async (r) => { calls.push(r.request().postDataJSON()); await r.fulfill({ json: { ok: true } }) })
  return calls
}
