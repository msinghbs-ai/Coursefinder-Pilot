// Guards: CF-247 s1601 (Platform Admin 4 Dec 2026 10:51, item 1 (a) to (e): an unchanged fee is not re-admitted; read-back judged by Website v3
// and Zoho v3; refresh revisions wired to the publisher; a governed writer for intakes read by the container; each Stage 6 cycle runs through the
// controller path: bursts, source outcomes, container jobs, governed admission, publication, read-back).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213065000_cf247_s1601_stage6_fixes_unchanged_readback_publish_intakes_cycle.sql', 'utf8')
const fn = (name) => {
  const i = M.indexOf(`create or replace function ${name}(`)
  expect(i, `${name} defined`).toBeGreaterThan(-1)
  return M.slice(i, M.indexOf('$function$;', i))
}

test('(a) an unchanged fee (amount, basis, year, audience, type) is counted unchanged and nothing is written', () => {
  const f = fn('security.native_fee_admit_v1')
  expect(f).toContain("x.amount = (a->>'amount')::numeric and x.basis is not distinct from a->>'basis'")
  expect(f).toContain("x.audience = coalesce(r->>'audience', 'international')")
  expect(f).toContain("v_res := jsonb_build_object('outcome', 'unchanged', 'fee_id', v_same)")
  expect(f).not.toMatch(/update catalogue\.course_fees/)
  expect(M).toContain("md5(pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure)) <> '347d735d581e95d6a49efb46dfec4105'")
})

test('(b) read-back asks the consumers: Website v3 (country IN) and Zoho v3 must both show the year and amount', () => {
  const f = fn('security.fee_readback_v2')
  expect(f).toContain("public.website_v3_course(v_code, 'IN')")
  expect(f).toContain('public.zoho_v3_course(v_code)')
  expect(f).toContain("if v_web and v_zoho then return jsonb_build_object('class', 'showing')")
  expect(f).not.toContain('publication_status')
  expect(fn('security.native_fee_admit_v1')).toContain('security.fee_readback_v2(')
  expect(M).toContain("'gdam.readback_consumer_sample'")
})

test('(c) every admitted course is published through a refresh revision and acknowledged with the document the consumers read', () => {
  const f = fn('security.gdam_publish_v1')
  expect(f).toContain('security.refresh_revision_request_v1(c, p_contract, p_scope, v_rev)')
  expect(f).toContain("pg_try_advisory_xact_lock(hashtext('cf247:search_course_documents_writer'))")
  expect(f).toContain('security.refresh_revision_ack_v1(c, p_contract, p_scope, v_rev')
  expect(fn('security.native_fee_admit_v1')).toContain("security.gdam_publish_v1(v_courses, 'courses', 'fees')")
  expect(fn('security.reader_job_admit_intakes_v1')).toContain("security.gdam_publish_v1(v_courses, 'courses', 'intakes')")
})

test('(d) container intakes: own page, active module, Rule B, governed fence, unchanged dates kept', () => {
  const f = fn('security.reader_job_admit_intakes_v1')
  expect(f).toContain("upper(res.output->>'cricos') = upper(c.course_code)")
  expect(f).toContain("m.module = 'intakes' and m.active_version is not null")
  expect(f).toContain("'rule_b_month_differs'")
  expect(f).toContain("v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id)")
  expect(fn('security.reader_job_admit_intakes_governed_v1')).toContain("security.mdg_governed_begin_v1(coalesce(nullif(btrim(p_owner), ''), 'reader_job:' || p_job::text), v_courses, array['intakes'], null)")
  expect(fn('security.intake_readback_v1')).toContain("public.website_v3_course(v_code, 'IN')")
})

test('(e) a cycle runs through bursts, source outcomes, pinned container jobs, governed admission, publication and read-back', () => {
  const s = fn('security.mdg_cycle_start_v1')
  expect(s).toContain('security.mdg_burst_start_v2(d, v_country, p_providers')
  expect(s).toContain('security.mdg_source_outcome_v1(k.entity_type, k.entity_id, k.domain, k.scope_key')
  expect(s).toContain("public.svc_ondemand_submit_v1(null, 'fields_v1', v_ev")
  expect(s).toContain("'^[a-z0-9-]+@[0-9a-f]{12}$'")
  const a = fn('security.mdg_cycle_admit_v1')
  expect(a).toContain('security.reader_job_admit_fees_governed_v1(jb::uuid')
  expect(a).toContain('security.reader_job_admit_intakes_governed_v1(jb::uuid')
  expect(a).toContain('HELD:WRONG_WRITE')
  expect(fn('security.mdg_cycle_step_v1')).toContain('security.mdg_burst_step_v1(')
  expect(M).toMatch(/comment on table pipeline\.mdg_cycles is/)
})

test('nothing dropped, deleted, scheduled or written into the consumer API', () => {
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(M).not.toMatch(/cron\.schedule/)
  expect(M).not.toMatch(/create or replace function (public\.)?(website_|zoho_|api\.)/)
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).toMatch(/^-- Retires: /m)
})
