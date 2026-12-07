// Guards: CF-247 s1782 (COORD-20261207-313 U-5 and U-6; s930; G2; G3): the signed Home read counts admitted rows not served from the write validator's own record (never the consumer API), places every row at its university, prices Firecrawl credits by a setting over a window setting, keeps AI platform-wide, pages the cost table in a stated order, and reports the accuracy audit as not measured.
// CF-247 s1782. supabase/migrations/20261213220200_cf247_s1782_served_and_cost_read.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213220200_cf247_s1782_served_and_cost_read.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const screens = fs.readFileSync('admin/src/lib/screens.js', 'utf8')
const panel = fs.readFileSync('admin/src/screens/ServedCost.jsx', 'utf8')

test('signed Platform Admin; signed-in users may execute, anon may not; read only; nothing dropped', () => {
  expect(body).toContain("if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then -- fixed: role rule")
  expect(body).toContain("raise exception 'Signed Platform Admin required' using errcode = '42501';")
  expect(body).toContain('stable security definer')
  expect(body).toContain('revoke all on function public.admin_served_and_cost_v1(integer) from public, anon;')
  expect(body).toContain('grant execute on function public.admin_served_and_cost_v1(integer) to authenticated;')
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/\b(update|insert into) (pipeline\.pilot_write|catalogue|scholarship)\b/)
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).toContain("('function', 'public.admin_served_and_cost_v1', 'Operations', 'Overview',")
})

test('served comes from the validator record of current valid writes on served tables, never from the consumer API (G3)', () => {
  expect(body).toContain("coalesce(o.consumer ->> 'website', 'not_checked') as website")
  expect(body).toContain("where o.state = 'valid'")
  expect(body).toContain("and (o.target_table like 'catalogue.%' or o.target_table = 'scholarship.scholarships')")
  expect(body).toContain('select * from placed where superseded_by_event_id is null')
  expect(body).not.toMatch(/website_v2_|website_v3_|website_edge_|zoho_edge_|\bapi\./)
  for (const t of ['catalogue.courses', 'catalogue.course_fees', 'catalogue.course_intakes', 'catalogue.course_links', 'scholarship.scholarships']) {
    expect(body).toContain(`when '${t}' then`)
  }
})

test('cost uses settings for the window, page size and credit price; AI stays platform-wide; the table is paged in a stated order (G2, s930)', () => {
  for (const key of ['cost.window_days', 'cost.page_size']) {
    expect(body).toMatch(new RegExp(`\\('pipeline','${key.replace('.', '\\.')}','[^']+',\\s*\\n\\s*'[^']+',\\s*\\n\\s*'number','\\d+',\\d+,\\d+,'(days|universities)',\\d+,'Cost','public\\.admin_served_and_cost_v1`))
  }
  expect(body).toContain("v_days := greatest(1, security.pipeline_num_v1('cost.window_days', 7)::integer);")
  expect(body).toContain("v_size := greatest(1, security.pipeline_num_v1('cost.page_size', 50)::integer);")
  expect(body).toContain("v_price := security.pipeline_num_v1('ops_cost.fc_usd_per_credit', 0);")
  expect(body).toContain("select coalesce(sum(l.cost_usd), 0) as usd from pipeline.ai_spend_ledger l where l.at > v_since and l.source <> 'opening'")
  expect(body).toContain('from window_rows w full join credits k on k.provider_id = w.provider_id')
  expect(body).toContain("order by c.credits desc, c.rows desc, coalesce(pr.display_name, 'Not placed')")
  expect(body).toContain('offset (v_page - 1) * v_size limit v_size')
  expect(body.match(/\blimit\b/g)).toHaveLength(1)
  for (const key of ["'credits_without_rows'", "'universities_spending_without_rows'", "'rows_tier1_only'", "'usd_per_row'", "'tier', case when z.credits = 0 then 'tier1' else 'tier2' end"]) {
    expect(body).toContain(key)
  }
})

test('the accuracy audit is reported as not measured until an independent sample exists', () => {
  expect(body).toContain("'accuracy', jsonb_build_object('measured', false,")
  expect(panel).toContain('Not measured yet.')
})

test('Home reads it; the panel types no figures and pages the cost table', () => {
  expect(screens).toContain("['admin_brain_overview_v1', 'admin_brain_streams_v1', 'admin_served_and_cost_v1'], null, 'Dashboard',")
  expect(panel).toContain('const read = useRpc(name, { p_page: page })')
  expect(panel).not.toMatch(/\b0\.00099\b|\b\d{3,}\b credits/)
})
