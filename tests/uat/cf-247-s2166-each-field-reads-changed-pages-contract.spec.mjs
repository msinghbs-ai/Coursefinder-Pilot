// Guards: COORD-S1 release 146 (23 Dec 2026; Engine-Dispatch): in a cycle that reads fees and intakes at different mapping versions, a changed
// (rebound) page is read by each field's job, not only by the job built first; the s1881 in-flight guard holds a page only when the open job reads
// it with the same item inputs; Admit now shows per field the changed pages and how many its jobs read.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217201400_cf247_s2166_each_field_reads_changed_pages.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2166_each_field_reads_changed_pages.sql', 'utf8')

test('each live body is edited only from the definition read live, each fragment exactly once', () => {
  for (const k of ["if md5(v_def) <> 'dce2d864da70850a172c3b204dc39e4d'", "if md5(v_def) <> '453d2cf03641d773981aa8c7f82bfb51'",
    "if md5(v_def) <> '53d625a22503c0b784fa6804f216b231'", 'fragment not found exactly once', "replace(pg_get_functiondef("]) expect(code).toContain(k)
})

test('the in-flight guard holds a page only when the open job reads it with the same item inputs', () => {
  expect(code).toContain('and not exists (select 1 from pipeline.reader_item_inputs pi')
  expect(code).toContain("where pi.job_id = o.job_id and pi.evidence_id::text = x->>'evidence_id' and pi.route = p_route")
  expect(code).toContain("and pi.input_sha256 is distinct from v_inputs->(x->>'evidence_id')->>'input'))")
  // the s1881 guard itself is kept (open or running jobs and queued dispatches on the same route and reader version)
  expect(code).toContain("select array_agg(distinct h.ev), coalesce(jsonb_agg(distinct h.job_id), '[]'::jsonb) into v_queued, v_queued_jobs from held h;")
})

test('the cycle records the pages routed to each field; Admit now counts them per field', () => {
  expect(code).toContain("'pages_by_field', coalesce((select jsonb_object_agg(z.d, z.evs)")
  expect(code).toContain("from (select r->>'d' d, jsonb_agg(distinct r->'e') evs from jsonb_array_elements(v_ready) r group by r->>'d') z)")
  for (const k of ["if jsonb_typeof((select y.report->'pages_by_field' from pipeline.mdg_cycles y where y.id = v_cycle)) = 'object' then",
    "join pipeline.reader_job_items ri on ri.job_id::text = j2.job and ri.evidence_id = pe.ev and ri.status = 'ok'",
    "coalesce(y2.job_domains->>j2.job, 'both') in (f, 'both')",
    "where u.course_ids is null",
    "x := x || jsonb_build_object('changed_pages', v_chg, 'changed_pages_read', v_chg_read);"]) expect(code).toContain(k)
})

test('the rolled-back test covers both jobs, the dispatch mapping, the report, the kept guard and the unit counts', () => {
  for (const k of ['(1) the rebound page did not route READY for both fields', '(2) no fees job of the cycle holds the rebound page',
    '(2) no intakes job of the cycle holds the rebound page', "(2) the intakes job''s dispatch does not carry the switched-on intakes mapping",
    '(3) pages_by_field does not hold the page for both fields', '(4) a repeat submission with the same settings was read again',
    '(5) before any read the unit does not show 1 changed page and 0 read for each field',
    '(5) after the intakes job read the page the unit does not show intakes 1 read and fees 0', 'CF-DBTEST-PASSED s2166']) expect(DBT).toContain(k)
})

test('no catalogue value, nothing dropped or deleted, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b(uts|unsw|monash|swinburne|rmit)\b/i)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate|alter)\b/im)
  expect(code).not.toMatch(/website_v2_|website_v3_|zoho_edge|zoho_v3_|website_edge|website_api_v2|svc_website_settings_v1|function api\./i)
  expect(code).not.toMatch(/temporary table|temp table|pg_temp/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
