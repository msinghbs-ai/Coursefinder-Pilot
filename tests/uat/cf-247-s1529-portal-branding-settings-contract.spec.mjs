// Guards: CF-247 s1529 (S1 consolidated prompt 2 Dec 2026, Step 3; Platform Admin 05:2x "Extend existing settings"): Settings › Portal UI & Branding
// keeps its values as governed Portal settings, drafts them, previews them and publishes each through admin_toolsets_write with a reason (Platform
// Admin only); the Portal reads them at sign-in (logo, colours, announcement, links, footer, disclaimers, badges, fee display, view, tabs).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const read = p => fs.readFileSync(p, 'utf8')
const SQL = read('supabase/migrations/20261211002000_cf247_s1529_portal_branding_settings.sql')

test('the settings are governed: Platform Admin only, drafts, defaults for reset, publish through admin_toolsets_write with a reason', () => {
  const fn = SQL.slice(SQL.indexOf('create or replace function public.admin_portal_settings_v1'), SQL.indexOf('revoke all on function public.admin_portal_settings_v1'))
  expect(fn).toContain("if v_uid is null or coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin required'")
  expect(fn).toContain("v_res := public.admin_toolsets_write('setting', jsonb_build_object('toolset', 'portal', 'key', r.key, 'value', r.value, 'reason', v_reason));")
  expect(fn).toContain("if length(v_reason) < 4 then raise exception 'INVALID_INPUT: give a reason")
  expect(fn).toContain("values ('portal_settings', 'publish',")
  expect(fn).toMatch(/v_key in \('header_links', 'footer_links'\)[\s\S]*https:\/\//)
  for (const k of ['brand_logo_url', 'brand_color_primary', 'announcement_on', 'header_links', 'footer_text', 'disclaimer_banner_text', 'accuracy_notice', 'proposal_pdf_disclaimer', 'cricos_badges', 'fee_display', 'default_view', 'destination_tabs'])
    expect(SQL, k).toContain(`('portal', '${k}',`)
  expect(SQL).toMatch(/comment on table pipeline\.portal_settings_drafts is/)
  expect(SQL).toMatch(/comment on table pipeline\.portal_settings_defaults is/)
  expect(SQL).toContain("array['image/png', 'image/jpeg', 'image/webp', 'image/x-icon', 'image/vnd.microsoft.icon']")   // no SVG in a public bucket
})

test('the Admin screen: Platform Admin tab, draft, preview, reset, reason and publish; no value written in the code', () => {
  expect(read('src/nav-map.js')).toContain("{ key: 'portal', label: 'Portal UI & Branding', min: 6 }")
  expect(read('src/mature-main.jsx')).toContain("if(tab==='portal')return rank>=6?<PortalBrandingSettings onError={err}/>:null;")
  const scr = read('src/PortalBrandingSettings.jsx')
  expect(scr).toContain("supabase.rpc('admin_portal_settings_v1'")
  expect(scr).toContain('aria-label="Live mini-preview"')
  expect(scr).toContain("call('reset_section',{section:sec.key})")
  expect(scr).toContain("reason.trim().length<4")
  expect(scr).toContain("supabase.storage.from('portal-brand')")
  expect(read('docs/UI-MAP.md')).toContain('Portal UI & Branding')
})

const SUPA = 'https://example.supabase.co'
test.describe('mocked browser: s1529 the Portal applies the branding settings', () => {
  test('announcement, header and footer links, no course code badge, the total fee, the disclaimer and the accuracy notice', async ({ page }) => {
    test.setTimeout(120_000)
    process.env.VITE_SUPABASE_URL = SUPA
    process.env.VITE_SUPABASE_PUBLISHABLE_KEY = 'sb_publishable_synthetic_test_key'
    const { createServer } = await import('vite')
    const srv = await createServer({ root: path.resolve('portal'), configFile: path.join(path.resolve('portal'), 'vite.config.js'), logLevel: 'error', server: { host: '127.0.0.1', port: 0, strictPort: false } })
    await srv.listen()
    try {
      const b = `http://127.0.0.1:${srv.httpServer.address().port}`
      await page.addInitScript(([key]) => {
        const now = Math.floor(Date.now() / 1000)
        localStorage.setItem(key, JSON.stringify({ access_token: 'synthetic', refresh_token: 'synthetic', token_type: 'bearer', expires_in: 3600, expires_at: now + 3600,
          user: { id: '00000000-0000-4000-8000-000000000001', email: 'counsellor@example.test', aud: 'authenticated', role: 'authenticated', user_metadata: { full_name: 'Synthetic Counsellor' } } }))
      }, ['sb-example-auth-token'])
      const course = { course_id: '11111111-1111-4111-8111-111111111111', title: 'Bachelor of Nursing', provider_name: 'Example Institute (synthetic)', level: 'Bachelor', city: 'SYDNEY', state_code: 'NSW',
        duration_value: 3, duration_unit: 'years', fee: { amount: 38500, currency: 'AUD', basis: 'annual', year: 2027, source: 'provider' }, regulator: { scheme: 'cricos', label: 'CRICOS', code: '000000A' }, intakes: [], course_url: 'https://example.test/c' }
      await page.route(`${SUPA}/**`, async (route) => {
        const url = new URL(route.request().url())
        if (url.pathname.includes('/functions/v1/')) return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ items: [] }) })
        const m = /\/rest\/v1\/rpc\/([a-z0-9_]+)/.exec(url.pathname)
        const reply = {
          admin_read: { authenticated: true, role_rank: 2, role: 'counsellor' },
          portal_settings_v1: { search_function_version: 'v2', priority_source_countries: ['IN', 'NP'], announcement_on: true, announcement_text: 'Feb 2027 intakes are open.',
            header_links: [{ label: 'Study Square', url: 'https://www.studysquare.com' }, { label: 'bad', url: 'javascript:alert(1)' }], footer_text: '© Study Square (synthetic)', footer_links: [{ label: 'Privacy', url: 'https://example.test/privacy' }],
            cricos_badges: false, fee_display: 'total', disclaimer_banner_on: true, disclaimer_banner_text: 'Published information only (synthetic).', accuracy_notice: 'Fees can change (synthetic).',
            destination_tabs: ['NZ'], default_view: 'cards', match_pill: false },
          portal_lookups_v1: { destinations: [{ code: 'AU', name: 'Australia', providers: 3 }, { code: 'NZ', name: 'New Zealand', providers: 1 }], markets: [{ code: 'IN', name: 'India' }] },
          portal_saved_list_v1: { items: [], saved_max: 50, compare_max: 4 },
          portal_course_search_v2: { understood: [], unresolved: [], exact: [course], exact_total: 1, alternatives: [], alternatives_total: 0, alternative_groups: [], statement: '1 course.', sort: 'best', sorts: ['best'], removed_kinds: [], total: 1 },
        }[m ? m[1] : '']
        await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(reply === undefined ? {} : reply) })
      })
      await page.goto(`${b}/#/courses?q=nursing`)
      await expect(page.locator('p.statement')).toBeVisible({ timeout: 30_000 })
      await expect(page.locator('.announce')).toHaveText('Feb 2027 intakes are open.')
      await expect(page.locator('.head-links a')).toHaveText(['Study Square'])                          // the unsafe link is dropped
      await expect(page.locator('.portal-foot')).toContainText('© Study Square (synthetic)')
      await expect(page.locator('.reg-badge')).toHaveCount(0)
      await expect(page.locator('article.card.course .fee-line')).toContainText('A$115,500')
      await expect(page.locator('.disclaimer-banner')).toHaveText('Published information only (synthetic).')
      await expect(page.locator('.accuracy-note')).toHaveText('Fees can change (synthetic).')
      await expect(page.locator('.studyin .spill')).toHaveText(['All', 'New Zealand'])
      await page.screenshot({ path: 'uat-artifacts/s1529-portal-branding.png', fullPage: false })
    } finally { await srv.close() }
  })
})
