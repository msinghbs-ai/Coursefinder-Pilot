// Guards: COORD (S2-COORD) release 100 §1 and release 101 §1 (Engine-ReaderGateMaintenance; S3-Build QA 21 Dec 11:13): a chosen-course Admit now
// request writes only its chosen courses and fields, per field (a join never broadens across fields: A fees with B intakes, in both orders, writes
// exactly A fees and B intakes; all fees with B intakes writes intakes for B only; an empty list denies; no scope is the unrestricted control);
// everything else with a reading is counted out_of_scope, not written; two status reads are
// identical with no null total; a cycle is credited only with the rows its writers wrote, an older cycle only through a row-linked writer receipt.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217197100_cf247_s2117_admit_now_write_scope.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2117_admit_now_write_scope.sql', 'utf8')
const DBTB = fs.readFileSync('supabase/tests/s2117b_admit_now_scope_control.sql', 'utf8')
const DBTC = fs.readFileSync('supabase/tests/s2117c_admit_now_scope_join.sql', 'utf8')
const DBTD = fs.readFileSync('supabase/tests/s2117d_admit_now_joined_counts.sql', 'utf8')

test('every live definition is edited or replaced where it was read', () => {
  for (const [sig, md5] of [
    ['security.reader_job_admit_fees_v1(uuid,jsonb)', '3e25e8d68f1d397b7b265745b3e4f49c'],
    ['security.reader_job_admit_intakes_v1(uuid,jsonb)', '0a2fa34343ced91b88ccf4d848d55e28'],
    ['security.mdg_cycle_admit_v1(uuid)', 'a4e2872d93a72c271ecfec83ab55ff5d'],
    ['public.admin_ondemand_run_v1(jsonb,text[],text)', 'd8bf84122b784f99178fd74764193ddd'],
    ['security.ondemand_start_one_v1(uuid,uuid)', '8ad135c58f9eb1173727a4f5bea7c652'],
    ['security.admit_now_read_v1(uuid)', 'd67989520c997ed33f1733a5fcf9d1ec'],
    ['security.admit_now_zero_v1()', '5a1b3c78780c00215bc060d621187e6f'],
    ['security.admit_now_add_v1(jsonb,jsonb)', '43d2aa0a3d6de42cb6f7ea7c796d3bb8'],
  ]) expect(code).toContain(`'${sig}'::regprocedure, '${md5}',`)
  expect(code).toContain("<> '04bd4f0d447b29c3abd56618ac657a89'")
  expect(code).toContain("<> 'e71a62a981c1ac7d2539f5e483529ba7'")
})

test('the write scope is checked, cut to one university, carried by the run and widened by a joining request', () => {
  expect(code).toContain('create or replace function security.ondemand_write_scope_v1(p_scope jsonb, p_providers uuid[], p_provider uuid default null)')
  expect(code).toContain("k not in ('course_ids', 'fields')")
  expect(code).toContain("x.lifecycle_status = 'active' and x.provider_id = any (coalesce(p_providers, '{}'::uuid[]))")
  expect(code).toContain("e #>> '{}' not in ('fees', 'intakes')")
  expect(code).toContain('perform security.ondemand_write_scope_v1(p_scope, v_providers);')
  expect(code).toContain("'write_scope', security.ondemand_write_scope_v1(q.scope, q.provider_ids, p_provider)))),")
  expect(code).toContain('set stage_state = security.ondemand_run_write_scope_join_v1(')
  // no scope on either side is no limit; otherwise field by field (QA 11:13: a join never lets one request's courses reach another request's field)
  expect(code).toContain("select case when a is null or b is null or jsonb_typeof(a) <> 'object' or jsonb_typeof(b) <> 'object' then null")
  expect(code).toContain("case when a -> k.f = '\"all\"'::jsonb or b -> k.f = '\"all\"'::jsonb then '\"all\"'::jsonb")
  expect(code).toContain("from unnest(coalesce(v_fields, array['fees', 'intakes'])) f);")
  expect(code).toContain("select jsonb_typeof(p_scope) is distinct from 'object' or p_scope ? p_field")
})

test('Admit now sends its chosen courses and fields with the read and reports out_of_scope', () => {
  expect(code).toContain("'write_scope', jsonb_strip_nulls(jsonb_build_object('course_ids', to_jsonb(u.course_ids),")
  expect(code).toContain("'fields', to_jsonb(array(select fx from unnest(u.fields) fx where fx in ('fees', 'intakes') order by fx))))),")
  // QA 11:13: a unit of chosen courses is answered for its own courses only (receipts, admitted) and counts its own out_of_scope
  expect(code).toContain("'out_of_scope', case when u.course_ids is null then 0 else")
  // QA HOLD 21 Dec 14:47: receipts, admitted and HELD:FENCED are the unit's own courses' (fenced courses kept by course and field), never the
  // shared count
  expect(code).toContain("if u.course_ids is not null then o := security.admit_now_unit_project_v1(o, v_cycle, f, u.course_ids); end if;")
  expect(code).toContain("where pg_input_is_valid(r4->>'course_id', 'uuid') and (r4->>'course_id')::uuid = any (p_courses)),")
  expect(code).toContain("- 'HELD:FENCED')")
  // QA HOLDs 21 Dec 16:22: every writer key the run answer summed is replaced by the unit's own courses' writer outcomes (kept by course in the
  // cycle report); unchanged is the unit's own unchanged rows and UNCHANGED_EVIDENCE keys; the cycle-wide key count is for whole universities only
  expect(code).toContain("- coalesce((select array_agg(allk.k) from allk), '{}'::text[]))")
  expect(code).toContain("'unchanged', coalesce((select own.n from own where own.k = 'unchanged'), 0) + ue.n)")
  expect(code).toContain("'outcomes', security.admit_writer_outcomes_v1(v_f #> '{admit,rows}'),")
  expect(code).toContain("'outcomes', security.admit_writer_outcomes_v1(v_i #> '{admit,rows}'),")
  expect(code).toContain("select r->>'course_id' c, (r->>'outcome') || coalesce(':' || (r->>'reason'), '') k, count(*) n")
  expect(code).toContain("+ case when u.course_ids is null then coalesce((select (y.sources->>(f || ':UNCHANGED_EVIDENCE'))::int from pipeline.mdg_cycles y where y.id = v_cycle), 0)")
  expect(code).toContain("'held_courses', coalesce(v_fence->'held', '[]'::jsonb), 'out_of_scope', v_oos, 'admit', v_out);")
  expect(code).toContain("'held_courses', v_f->'held_courses'")
  expect(code).toContain("'held_courses', v_i->'held_courses'")
  expect(code).toContain("'out_of_scope', coalesce((a->>'out_of_scope')::int, 0) + coalesce((b->>'out_of_scope')::int, 0),")
  expect(code).toContain('"held": {}, "out_of_scope": 0}')
})

test('the cycle calls the writers only for the scope\'s fields and courses, and keeps a ledger of what it wrote', () => {
  expect(code).toContain("case when security.ondemand_write_scope_allows_v1(v_ws, 'fees') then security.reader_job_admit_fees_governed_v2(jb::uuid, 'mdg_cycle:' || p_cycle, security.ondemand_write_scope_courses_v1(v_ws, 'fees'))")
  expect(code).toContain("security.reader_job_admit_intakes_governed_v2(jb::uuid, 'mdg_cycle:' || p_cycle, security.ondemand_write_scope_courses_v1(v_ws, 'intakes'))")
  expect(code).toContain("else security.reader_job_out_of_scope_v1(jb::uuid, 'intakes') end end;")
  expect(code).toContain("where u.stage_state->>'cycle' = p_cycle::text and jsonb_typeof(u.stage_state->'ondemand') = 'object' order by u.started_at desc limit 1;")
  expect(code).toContain('insert into pipeline.mdg_cycle_writes (cycle_id, job_id, domain, course_id, row_id)')
  expect(code).toContain("where z.r->>'outcome' = 'admitted'")
  expect(code).toContain("'write_scope', v_ws, 'out_of_scope', v_oos, 'writes_ledger', true)")
  expect(code).toContain("'unchanged', v_unch, 'c23', v_c23, 'stop', null, 'writes_ledger', true)")
  // the row builders take only the fence's scope courses; v1 governed writers are one body with v2
  expect(code.match(/p_fence->'scope_courses' \? g\.course_id::text/g)?.length).toBe(2)
  expect(code).toContain('return security.reader_job_admit_fees_governed_v2(p_job, p_owner, null);')
  expect(code).toContain('return security.reader_job_admit_intakes_governed_v2(p_job, p_owner, null);')
})

test('attribution: the ledger, and for older cycles only the job\'s own field with admitted rows and a bounded fee time', () => {
  expect(code).toContain('create or replace view pipeline.mdg_cycle_admitted_rows_v1 as')
  expect(code).toContain("join pipeline.mdg_cycles cy on cy.id = w.cycle_id and cy.report->>'writes_ledger' = 'true'")
  // QA 11:13: an older cycle only through a row-linked writer record, never from shared evidence
  expect(code).toContain("and f.notes like 'reader container job ' || jb.job_id::text || ' %'")
  expect(code).toContain('and f.last_verified_at >= jb.started_at and f.last_verified_at <= coalesce(jb.admitted_at, now())')
  expect(code).toContain('from pipeline.mapping_autoswitch_cycle_receipts rc')
  expect(code).not.toMatch(/join catalogue\.course_intakes ci on ci\.evidence_id/)
  expect(MIG).toMatch(/comment on table pipeline\.mdg_cycle_writes is/)
  expect(code).toContain('revoke all on table pipeline.mdg_cycle_writes from public, anon, authenticated;')
})

// G4 (QA 11:13, release 101 §1): the database proof is split in three rolled-back tests, one cycle each, so each stays inside the answer limit;
// the chosen-course write, the status reads, the five-write control, the joins and row-linked older-cycle credit are each asserted.
test('the rolled-back database tests cover the chosen course, the control, the joins and older-cycle attribution', () => {
  for (const k of ["'(1) the fee writer wrote other courses than the chosen one: % (chosen %) %'", "'(1) fees out_of_scope is not the other courses with a reading: % (expected %)'",
    "'(1) another course''s fee rows changed'", "'(1) a fees-only request wrote an intake: % ledger rows'",
    "'(1) the attribution view does not give the cycle exactly its ledger rows: % view, % ledger'", "'(1) another cycle is credited with this cycle''s rows: %'",
    "'(1) two status reads differ: % / %'", "'(1) a status read has a null total: %'", "'(1) the status names another course than the chosen one: %'",
    "'(1) a repeated admit changed the totals: % % %'", "'(3) a course of another university was accepted'", "'(3) a whole-university join did not make the run unlimited: %'",
    "'(3) a join broadened across fields: %'", "'(3) all fees with B intakes gave intakes beyond B: %'",
    "'(3) an empty list, an unnamed field or no scope is not read as written'", "'(4) out_of_scope is not added'", 'CF-DBTEST-PASSED s2117 '])
    expect(DBT).toContain(k)
  for (const k of ["'(2) a whole-university admit did not write every eligible course: % of % (%)'", "'(2) a whole-university admit reported a scope: % %'",
    "'(2) two status reads differ or carry a null total: % / %'", "'(5) an older cycle was not credited with exactly its receipted intake: % (new %, old %)'",
    "'(5) polling changed the older cycle''s intake credit: % then %'", "'(5) the status credits the old intake: %'",
    "'(5) an older cycle was credited with a fee row that names none of its jobs'", 'CF-DBTEST-PASSED s2117b'])
    expect(DBTB).toContain(k)
  for (const k of ["'(6) the joined scope depends on the order: % / %'", "'(6) the joined scope is not A fees and B intakes: %'",
    "'(7) the writers were not called for exactly one course each: fees %, intakes % (%)'", "'(7) the fee writer did not write A only: % (A %)'",
    "'(7) the intake writer wrote another course than B: % (B %)'", "'(7) a fee of a course other than A changed'", "'(7) an intake of a course other than B changed'",
    "'(7) the status names an opposite pair: %'", 'CF-DBTEST-PASSED s2117c'])
    expect(DBTC).toContain(k)
  for (const k of ["'(%) the joined fees scope is not A and B only: %'", "'(%) the fee writer did not write A only: % (A %, B %)'",
    "'(% %) the cycle report does not keep B as fenced: %'", "'(% %) two reads of the units differ'",
    "'(% %) unit A is not one receipt, no hold and nothing unchanged: %'", "'(% %) unit B is not no receipt and one fenced hold: %'",
    "'(% %) unit B is not no receipt and one writer hold: %'", "'(% %) unit B is not no receipt, no hold and one unchanged: %'",
    "array['fenced', 'writer_held', 'unchanged_writer', 'unchanged_evidence']", 'for ord in 1 .. 2 loop', 'CF-DBTEST-PASSED s2117d'])
    expect(DBTD).toContain(k)
  for (const t of [DBT, DBTB, DBTC, DBTD]) {
    expect(t).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
    expect(t).toContain("set local statement_timeout = '95s';")
  }
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
