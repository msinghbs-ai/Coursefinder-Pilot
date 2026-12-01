// Guards: CF-247 s1523 (Platform Admin decision 1 Dec 2026 22:21 AEDT, DW-33.5; SS-Programme-Control 23:35): proposals may have no named student;
// Study Square offices are a database table seeded from studysquare.com/contact (no list in screens); Portal profiles hold names, display name,
// branch, address and the Report switch; changing another person's profile, the Report switch or a branch needs Curator or above and is logged.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210220000_cf247_s1523_dw335_profiles_branches.sql', 'utf8')
const fn = SQL.slice(SQL.indexOf('create or replace function public.admin_user_profile_v1'), SQL.indexOf('comment on function public.admin_user_profile_v1'))

test('a blank given name is stored as null and every label keeps a string', () => {
  expect(SQL).toContain('alter table pipeline.portal_proposals alter column given_name drop not null;')
  expect(SQL).toContain("o_ins, 'values (v_ref, nullif(v_given, ''''), v_initial,'")
  expect(SQL).toContain("coalesce('' '' || v_p.given_name, '''')")
  expect(SQL).toContain("md5(d_get) <> '0d06e89b131e485febdd24e6918fc7f9'")
})

test('branches: 28 offices from the source page with address fields; profile and Report changes are Curator-gated and logged', () => {
  expect((SQL.match(/^  \('ss-/gm) || []).length).toBe(28)
  for (const c of ['street text', 'suburb_city text', 'state text', 'postcode text', "country_code text not null"]) expect(SQL).toContain(c)
  expect(SQL).toContain("'https://www.studysquare.com/contact'")
  expect(fn).toContain("if v_target <> v_uid and v_rank < 3 then raise exception 'Curator role or above required'")
  expect(fn).toContain("elsif p_action = 'report_toggle' then\n    if v_rank < 3 then raise exception 'Curator role or above required'")
  expect(fn).toContain("'portal_profiles', 'report_toggle'")
  expect(SQL).toMatch(/comment on table pipeline\.org_branches is/)
  expect(SQL).toMatch(/comment on table pipeline\.portal_user_profiles is/)
  expect(SQL).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy|trigger)\b|\bdelete\s+from\b|\btruncate\b|cron\.(un)?schedule/i)
})
