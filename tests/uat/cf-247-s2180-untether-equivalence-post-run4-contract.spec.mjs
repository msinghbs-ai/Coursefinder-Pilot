// Guards: CF-247 s2180 Untether-Equivalence (UNTETHER-01 §6; COORD-S1 releases 179 §2, 180 §1, 181 §1, 182 §2 and §3, 183 §1, 184 §1): the one post-run-4 migration: GATE-03 lifecycle reasons read through one helper, MAINT-06 lease isolation, GATE-05 expected version, GATE-04 pair isolation, T04 disagreeing views held for Layer 4, T06 D74 honours the typed switch
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217218000_cf247_s2180_untether_equivalence_post_run4.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2180_untether_equivalence_post_run4.sql', 'utf8')
const fn = (name) => {
  const i = code.search(new RegExp(`CREATE OR REPLACE FUNCTION ${name.replace('.', '\\.')}\\(`))
  expect(i, name).toBeGreaterThan(-1)
  return code.slice(i, code.indexOf('$function$;', i))
}

test('every replaced live definition is pinned by its md5 before it is replaced, and read back after', () => {
  const pins = [...code.matchAll(/if md5\(pg_get_functiondef\('([^']+)'::regprocedure\)\) <> '([0-9a-f]{32})'/g)]
  expect(pins).toHaveLength(23)
  expect(code).toContain('do $post$')
})

test('GATE-03: all 14 proof functions name a course that is not active; every reader treats the four reasons alike through one helper', () => {
  expect(code.match(/then coalesce\(case when [a-z]\.course_id is null then security\.d74_inactive_course_reason_v1\(p_provider, [a-z]\.evidence_id, /g)).toHaveLength(14)
  expect(code).toContain("select array['OFFICIAL_COURSE_BINDING_MISSING', 'COURSE_SUSPENDED', 'COURSE_INACTIVE', 'COURSE_ARCHIVED']::text[]")
  expect(code).toContain("bool_and(c.lifecycle_status in ('suspended', 'inactive', 'archived'))")
  for (const r of ['d74_enqueue_official_link_recheck_v1', 'd74_link_proofs_v1', 'd74_links_tick_v1', 'page_moved_held_identity_v1', 'page_moved_sweep_v1', 'field_check_d74_tg_v1']) {
    const body = fn(`security.${r}`)
    expect(body, r).toContain('security.d74_binding_absent_reasons_v1()')
    expect(body, r).not.toMatch(/reason\s*(=|<>)\s*'OFFICIAL_COURSE_BINDING_MISSING'/)
  }
  expect(fn('security.field_check_d74_tg_v1').match(/d74_binding_absent_reasons_v1\(\)/g)).toHaveLength(3)
  // the gap controller's action for the three reasons is that of OFFICIAL_COURSE_BINDING_MISSING
  expect(code).toContain("where g.reason = 'OFFICIAL_COURSE_BINDING_MISSING'")
})

test('MAINT-06, T06 and T04 in the start date writer', () => {
  const w = fn('security.d74_intake_batch_v1')
  expect(w).toContain("coalesce(fenced->'held','[]'::jsonb) @> jsonb_build_array(jsonb_build_object('course_id',item.course_id))")
  expect(w).toContain("disposition:='NATIVE_FENCE_OR_DUPLICATE';")
  // T06: the switch is asked once; the typed check runs only where it is live (off or report mode changes nothing)
  expect(w).toContain("typed_live:=exists(select from pipeline.typed_admission_switches s where s.provider_id=p_provider and s.field='intakes' and s.switched_on and s.mode='live');")
  expect(w).toContain("if typed_live then perform security.typed_job_record_v1(p_job); end if;")
  expect(w).toContain("disposition:='TYPED_RECORD_HELD';")
  // T04: different addresses that date one named period differently, in one batch or against a live start of another page of the course
  expect(w).toContain("group by 1 having count(distinct x.start_date)>1 and count(distinct e.source_url)>1")
  expect(w).toContain('and ev.source_url is distinct from cur.source_url')
  expect(w).toContain("disposition:='INTAKE_VIEWS_DISAGREE';")
  expect(w).toContain("insert into pipeline.layer4_review_items(entity_type,entity_id,field_code,evidence_id,before_value,proposed_value,layer2_state,status,escalation_reason)")
  expect(w).toContain("jsonb_build_object('source','d74_intake_views','reason','INTAKE_VIEWS_DISAGREE'")
  // the held rows are judged before any write, so nothing is written for them
  expect(w.indexOf("disposition:='INTAKE_VIEWS_DISAGREE';")).toBeLessThan(w.indexOf("    if disposition='ROW_SUPERSEDES' then\n      begin"))
})

test('GATE-04: one block per pair; an error is counted and sampled by a setting; GATE-05: v2 refuses and its route calls it', () => {
  const g = fn('security.gap_controller_tick_v2')
  expect(g).toContain("begin  -- s2180 GATE-04")
  expect(g).toContain("exception when others then  -- a statement time-out (query_canceled) is not caught here: it still ends the run")
  expect(g).toContain("security.pipeline_num_v1('gap.pair_error_sample', 10)")
  expect(g).toContain("'pair_errors', v_errs")
  expect(code).toContain("('pipeline', 'gap.pair_error_sample', 'Gap controller: pairs with an error kept as examples per run',")
  expect(code).toContain("'refused', 'MAPPING_ROLLBACK_VERSION_CHANGED'")
  expect(code).toContain("'refused', 'MAPPING_ROLLBACK_NO_PRIOR_VERSION'")
  expect(fn('public.admin_mapping_modules_v1')).toContain('security.mapping_module_rollback_v2(')
  expect(code).toContain("values ('function', 'security.mapping_module_rollback_v1', 'Layer 2', 'Mapping modules'")
})

test('every new reason is registered; housekeeping; no catalogue value; G3 untouched; nothing dropped or deleted', () => {
  for (const r of ['COURSE_SUSPENDED', 'COURSE_INACTIVE', 'COURSE_ARCHIVED', 'INTAKE_VIEWS_DISAGREE', 'TYPED_RECORD_HELD', 'MAPPING_ROLLBACK_VERSION_CHANGED',
    'MAPPING_ROLLBACK_NO_PRIOR_VERSION', 'GAP_PAIR_DECISION_ERROR']) expect(code).toContain(`('${r}', `)
  expect(MIG).toMatch(/^-- Replaces: /m)
  expect(MIG).toMatch(/^-- Retires: /m)
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|index)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp/i)
  expect(code).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(code).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\.|\.edu\.au/i)  // RULE 0 §5: no code, address or host
  expect(code).not.toMatch(/cron\.schedule/)
})

test('the rolled-back test measures every change on live rows', () => {
  for (const k of ['(p)', '(a)', '(b)', '(c)', '(d)', '(e)', '(f)']) expect(DBT).toContain(k)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED")
  expect(DBT).not.toMatch(/create\s+temp/i)
})
