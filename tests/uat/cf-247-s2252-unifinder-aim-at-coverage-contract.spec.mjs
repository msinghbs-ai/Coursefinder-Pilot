// Guards: CF-247 s2252 UniFinder-AimAtCoverage (COORD-S1 release 426 §3): UniFinder's candidates come from live coverage (active courses that lack fees, dated starts, English or entry, and universities with no published scholarship, counted only where a stored page can be read), never from pipeline.gap_register; groups with no switched-on version first, then the largest; a run can be aimed at one university and one field; an unknown one is refused by name; the daily cap, sample, model lane and submit of the runner are unchanged; the first functions keep their names and call the new ones.
// Source contract on the migration and its rolled-back test (no database).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations'
const sql = fs.readFileSync(`${dir}/${fs.readdirSync(dir).find((f) => /_cf247_s2252_unifinder_aim_at_coverage\.sql$/.test(f))}`, 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const fn = (name) => { const i = body.indexOf(`create or replace function ${name}(`); expect(i, name).toBeGreaterThan(-1); return body.slice(i, body.indexOf('$function$;', i)) }
const cand = fn('security.unifinder_candidates_v2')
const pairs = [...sql.matchAll(/o := \$o\$([\s\S]*?)\$o\$;\s*n := \$n\$([\s\S]*?)\$n\$;/g)].map((m) => ({ o: m[1], n: m[2] }))
const dbt = fs.readFileSync('supabase/tests/s2252_unifinder_aim_at_coverage.sql', 'utf8')

test('checked against the live definitions; nothing dropped, scheduled, granted or set; G3 untouched', () => {
  for (const m of ['16c77a097cfd59be250c66d889f45180', '27fc6699da6945e339efe270d298044b']) expect(body).toContain(m)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+\w+|\btruncate\b|cron\.|\bgrant\b|create\s+temp|platform_toolset_settings/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|\bapi\./)
  expect(body).toMatch(/revoke all on function security\.unifinder_candidates_v2[\s\S]*from public, anon, authenticated, service_role;/)
})

test('candidates: live coverage of the reporting year, readable gaps only, no switched-on version first, then size', () => {
  expect(cand).toContain('stable security definer')
  expect(cand).not.toContain('gap_register')
  expect(cand).toContain('security.d74_reporting_year_v1() y')
  expect(cand).toMatch(/coalesce\(g\.status = 'bound' and g\.evidence_id is not null\s+and exists \(select from pipeline\.reader_job_results x where x\.evidence_id = g\.evidence_id and x\.route = 'page_text_v1' and x\.status = 'ok'\), false\) readable/)
  expect(cand).toContain("a.absence_class in ('not_on_this_page', 'explicitly_not_stated', 'not_published_for_year')")
  for (const t of ['course_fees', 'course_intakes', 'course_english_requirements', 'course_entry_requirements']) expect(cand).toMatch(new RegExp(`not exists \\(select from catalogue\\.${t} `))
  expect(cand).toContain('per.readable_gaps > 0')
  expect(cand).toContain('order by m.switched_on, per.readable_gaps desc, per.provider_id, per.field')
  expect(cand).toContain("security.pipeline_num_v1('unifinder.retry_hours', 24)")
  expect(cand).toContain('(p_provider is not null and p_field is not null)')
  // the countries are a setting, never written here (RULE 0 §7); a named university is taken from any country
  expect(cand).toContain('case when p_provider is not null then p.id = p_provider')
  expect(cand).toContain("security.toolset_setting('pipeline', 'd74.countries')")
  expect(cand).not.toMatch(/'[A-Z]{2}'/)
})

test('the runner is the live one with four exact edits: its name, the named refusals, the list and the receipt', () => {
  expect(pairs).toHaveLength(4)
  expect(sql.match(/not found once'; end if;/g)).toHaveLength(4)
  expect(pairs[1].n.endsWith(pairs[1].o)).toBe(true)
  expect(pairs[1].n).toContain("from pipeline.module_registry m where m.module = p_field and m.state = 'active'")
  expect(pairs[2].n).toContain('security.unifinder_candidates_v2(')
  expect(pairs[3].n).toContain(pairs[3].o.slice(0, -3))
  expect(body).toContain("not like '%unifinder.daily_cap_usd%'")
  expect(fn('security.unifinder_run_v1')).toContain('select security.unifinder_run_v2(null, null)')
  expect(fn('security.unifinder_candidates_v1')).toContain('from security.unifinder_candidates_v2(p_limit) v')
})

test('the rolled-back test starts no run and counts the first groups again by hand', () => {
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', 'by hand', "'UNIFINDER_FIELD_NOT_AUTHORED'", "'UNIFINDER_PROVIDER_NOT_FOUND'", 'a run was started', 'CF-DBTEST-PASSED s2252']) expect(dbt).toContain(k)
  expect([...dbt.matchAll(/security\.unifinder_run_v[12]\(([^;]*)\);/g)].map((m) => m[1])).toEqual(["null, 'not_a_field'", 'gen_random_uuid(), null'])
})

test('the second rolled-back test sends a named run through a submit that cannot reach the reader or a model', () => {
  const run = fs.readFileSync('supabase/tests/s2252_unifinder_named_run.sql', 'utf8')
  expect(run).toMatch(/^-- Guards: CF-247 s2252/)
  expect(run.indexOf('create or replace function public.svc_ondemand_submit_v1(')).toBeLessThan(run.indexOf('security.unifinder_run_v2(r.p, r.f)'))
  expect(run).toMatch(/as \$stub\$\s+select jsonb_build_object\('jobs', jsonb_build_array\(gen_random_uuid\(\)\)/)
  for (const k of ["'UNIFINDER_DAILY_CAP'", "detail->'named'->>'field'", 'security.unifinder_run_v1()', 'CF-DBTEST-PASSED s2252']) expect(run).toContain(k)
})
