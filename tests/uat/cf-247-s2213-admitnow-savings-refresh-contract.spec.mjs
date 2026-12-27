// Guards: CF-247 s2213 AdmitNow-SavingsRefresh (COORD-S1 release 294 §1, §2 and §4, release 296 §1, release 298 §3, release 288 §5; name approved by COORD-S1 under the Platform Admin's 26 Dec 2026 delegation of engine pull request names): a saving never outlives the fee it was worked out from. A write that withdraws, replaces, writes or relabels a tuition fee works those courses' savings out again in the same step and publishes each course whose saving changed (courses / fees); only a live fee is used; a live fee in another basis gives no yearly saving and no estimate; after a yearly fee is gone there is no fall-back to the CRICOS estimate, which stays only for courses that never had a yearly fee; s2212's several-rates rule stays; a service route works lists of courses already out of date, within savings.refresh_batch_max, with one receipt; the scheduled job scholarship-savings is retiring and stays off. No university value in code (RULE 0 §5 and §7).
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2213_admitnow_savings_refresh.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228110_cf247_s2213_admitnow_savings_refresh.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2213_admitnow_savings_refresh.sql', 'utf8')
const calc = body.slice(body.indexOf('CREATE OR REPLACE FUNCTION scholarship.refresh_course_financial_calculation(p_mapping_id uuid)'), body.indexOf('end $function$;'))
const fn = (name) => { const i = body.indexOf(`create or replace function ${name}(`); expect(i).toBeGreaterThan(-1); return body.slice(i, body.indexOf('end $$;', i)) }
const courses = fn('security.savings_refresh_courses_v1'), tg = fn('security.savings_on_fee_change_tg_v1'), route = fn('security.savings_refresh_v1')

test('housekeeping header, md5 pre-check on the s2212 body, settings, grants, read-back; nothing dropped, deleted or temporary; G3 untouched; no catalogue value', () => {
  expect(sql).toMatch(/^-- Replaces: scholarship\.refresh_course_financial_calculation body \(md5 a91b95cf, the s2212 form; same signature\); the scheduled job scholarship-savings \(component register\)$/m)
  expect(sql).toMatch(/^-- Retires: the job scholarship-savings \(component register status retiring, replaced_by AdmitNow-SavingsRefresh; it stays switched off\)$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*a91b95cfdd0d3ce6480353f52cdd991d[\s\S]*end \$pre\$/)
  expect(body).toMatch(/do \$rb\$[\s\S]*s2213 read-back[\s\S]*end \$rb\$/)
  expect(body).toContain("values ('pipeline', 'savings.refresh_on_fee_change_on', 'Savings: worked out again when a fee changes',")
  expect(body).toContain("'number', '1'::jsonb, 0, 1, 'switch', 3999,")
  expect(body).toContain("values ('pipeline', 'savings.refresh_batch_max', 'Savings refresh: most courses in one call',")
  for (const sig of ['security.savings_refresh_courses_v1(uuid[], boolean)', 'security.savings_refresh_v1(uuid[], text)']) {
    expect(body).toContain(`revoke all on function ${sig} from public, anon, authenticated;`)
    expect(body).toContain(`grant execute on function ${sig} to service_role;`)
  }
  expect(body).toContain('revoke all on function security.savings_on_fee_change_tg_v1() from public, anon, authenticated;')
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column|constraint)\b|\btruncate\b|create\s+temp|alter\s+table/i)
  expect(body).not.toMatch(/website_v2_|website_v3_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body.replace(/--.*$/gm, '')).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\.|\b20[2-3]\d\b/i)  // RULE 0 §5 (code only, comments aside)
  expect(body).not.toMatch(/cron\.(schedule|alter_job)|update\s+cron\./i)  // no job added, changed or switched on
})

test('the calculation: only a live fee; another basis gives none; no estimate after a yearly fee is gone; the estimate only for a course that never had one; s2212 kept', () => {
  expect(calc.split("coalesce(f.status,'active') = 'active'").length - 1).toBe(3)  // the yearly fee, the other-basis fee, the same-year ambiguity
  expect(calc).not.toContain("not in ('inactive','retired','superseded')")
  expect(calc).toContain("v_status:='not_applicable'; v_code:='fee_basis_not_yearly';")
  expect(calc).toContain("', not per year; no yearly saving is worked out from it.'")
  expect(calc).toContain("v_status:='fee_not_found'; v_code:='yearly_fee_not_live';")
  expect(calc).toContain('no saving is shown, and no estimate is made in its place.')
  // the order: a live yearly fee; else another basis; else a yearly fee that was recorded; else the estimate (Decision 247)
  const i1 = calc.indexOf('if v_other.id is not null then'), i2 = calc.indexOf("v_code:='yearly_fee_not_live'"), i3 = calc.indexOf('-- Decision 247: no annual fee from the provider, ever')
  expect(i1).toBeGreaterThan(-1); expect(i2).toBeGreaterThan(i1); expect(i3).toBeGreaterThan(i2)
  expect(calc).toContain("The award has several rates and none is assigned to this course; no saving is worked out.")
  expect(calc).toContain("v_code:='award_rate_unassigned';")
  expect(calc).toContain("'reason_code',v_code,'fee_seen_id',v_other.id,'fee_seen_basis',v_other.basis,'rule','s2213'")
  expect(calc).toContain("RETURNS scholarship.course_financial_calculations")  // same signature and the table's own statuses
  for (const s of calc.match(/v_status\s*:=\s*'([a-z_]+)'/g)) {
    expect(['calculated', 'award_not_structured', 'award_scope_unresolved', 'fee_not_found', 'fee_ambiguous', 'currency_mismatch', 'not_applicable']).toContain(s.replace(/.*'([a-z_]+)'.*/, '$1'))
  }
})

test('the same step: statement triggers on fee writes work the touched courses out again and publish the changed ones (courses / fees); a write that changes nothing read does nothing', () => {
  for (const [op, ref] of [['insert', 'referencing new table as new_rows'], ['update', 'referencing old table as old_rows new table as new_rows'], ['delete', 'referencing old table as old_rows']]) {
    expect(body).toContain(`create trigger savings_on_fee_change_${op.slice(0, 3)} after ${op} on catalogue.course_fees\n  ${ref} for each statement execute function security.savings_on_fee_change_tg_v1();`)
  }
  expect(tg).toContain("if security.pipeline_num_v1('savings.refresh_on_fee_change_on', 1) < 1 then return null; end if;")
  expect(tg).toContain('(n.status, n.amount, n.basis, n.fee_year, n.audience, n.fee_type, n.currency_code, n.course_id, n.source_id)')
  expect(tg).toContain('is distinct from (o.status, o.amount, o.basis, o.fee_year, o.audience, o.fee_type, o.currency_code, o.course_id, o.source_id)')
  expect(tg).not.toMatch(/last_verified_at|notes/)
  expect(tg).toContain('perform security.savings_refresh_courses_v1(v_courses, true);')
  expect(courses).toContain('perform scholarship.refresh_course_financial_calculations(c, null);')
  expect(courses).toContain("v_pub := security.gdam_publish_v1(v_changed, 'courses', 'fees');")
  expect(courses).toContain('if v_after is distinct from v_before then v_changed := v_changed || c; end if;')
})

test('the service route: a reason, at most savings.refresh_batch_max courses, one receipt; scholarship-savings retiring and left off', () => {
  expect(route).toContain("raise exception 'INVALID_INPUT: a reason is required'")
  expect(route).toContain("v_max := security.pipeline_num_v1('savings.refresh_batch_max', 50)::int;")
  expect(route).toContain("values ('scholarships', 'savings_refresh',")
  expect(body).toContain("set status = 'retiring', replaced_by = 'AdmitNow-SavingsRefresh (s2213: security.savings_on_fee_change_tg_v1, security.savings_refresh_v1)',")
  expect(body).toContain("where kind = 'job' and name = 'scholarship-savings' and status is distinct from 'retiring';")
  expect(body).toContain("if exists (select 1 from cron.job where jobname = 'scholarship-savings' and active) then")
})

test('the rolled-back database proof covers release 294 §4 and 296 §1 and keeps nothing', () => {
  expect(dbt).toMatch(/^-- Guards: CF-247 s2213 AdmitNow-SavingsRefresh/)
  for (const c of ['(A) withdrawn', '(B) replaced by one yearly fee', '(C) a session (or other non-yearly) fee only', '(D) several rates, none assigned', '(E) an unverified yearly fee only',
    '(F) never had a yearly fee', '(G) a verified date only', '(H) switch off', '(I) the service route']) expect(dbt).toContain(`-- ${c}`)
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED s2213: %', v_out;")
  expect(dbt).toContain("(o->>'saving_per_year')::numeric = old_a")
  expect(dbt).toContain("(o->>'saving_per_year')::numeric = round(amt_b * pct_b / 100.0, 2)")
  expect(dbt).not.toMatch(/create\s+(temp|temporary|unlogged)|pg_temp|\bcommit\s*;|^\s*rollback\s*;/im)
})
