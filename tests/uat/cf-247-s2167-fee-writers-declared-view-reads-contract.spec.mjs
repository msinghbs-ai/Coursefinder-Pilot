// Guards: COORD-S1 release 147 (P0, 23 Dec 2026; Engine-Writers, fees): the fee writers (the row builder and the governed route the Admit now
// cycle runs) take a signed, fenced read of the switched-on fees module's declared view of the course's bound page (page_view data_path or
// query, same own host, the course's own CRICOS printed, international view) as they take the bound page itself; one course or none; the row
// keeps the view copy as evidence and names the bound page; every other gate unchanged.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217201500_cf247_s2167_fee_writers_declared_view_reads.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2167_fee_writers_declared_view_reads.sql', 'utf8')

test('the view proof: signed fenced item in the job, switched-on version of the module, own host, international view, the view of one bound page', () => {
  for (const k of ["if p_module is null or p_module not in ('fees', 'intakes')",
    "if p_module = 'fees' and jsonb_typeof(p_output -> 'fee') is distinct from 'object' then return null; end if;",
    "if p_output -> 'international_view' is distinct from 'true'::jsonb then return null; end if;",
    "where b.evidence_id = p_evidence and b.status = 'bound') then return null; end if;",
    'where it.job_id = p_job and it.evidence_id = p_evidence and it.fenced',
    'r.evidence_sha256 = a.content_hash',
    'where s.provider_id = v_prov and s.module = p_module and s.active_version is not null;',
    "coalesce(v_pv ->> 'type', '') not in ('data_path', 'query')",
    "not (v_mp ->> 'mapping_version' = v_act::text or v_mp ->> 'mapping_sha256' = v_act_sha)",
    "security.provider_page_host_v1(v_prov, a.source_url) is distinct from 'own'",
    'security.page_view_declared_v1(v_prov, a.source_url)',
    'security.d74_same_course_page_v2(v_prov, g.url, a.source_url)',
    "security.page_view_data_path_rx_v1(v_pv ->> 'template', sl.s)",
    "upper(coalesce(p_output ->> 'cricos', '')) = upper(btrim(c.course_code))",
    'security.intake_read_names_course_v1(g.course_id, c.course_code, p_output, g.url)',
    'if coalesce(cardinality(v_hits), 0) <> 1 then return null; end if;']) expect(code).toContain(k)
})

test('the two fee writers take the view read; the row names both the view copy and the bound page', () => {
  expect(code).toContain("'55d63c69c38fa1a35ae0c0b2f49d5916'")
  expect(code).toContain("'9e31896873d3ce130d514be19123a105'")
  expect(code).toContain("from (select security.field_view_bound_course_v1('fees', r.job_id, r.evidence_id, r.output) cid) vw")
  expect(code).toContain("select security.field_view_bound_course_v1('fees', r.job_id, r.evidence_id, r.output)) g")
  expect(code).toContain("and jsonb_typeof(r.output->'fee') = 'object' and g.course_id is not null;")
  expect(code).toContain("'read_at', k.recorded_at, 'bound_evidence_id', k.bound_evidence_id,")
  expect(code).toContain("then 'declared fees view of the bound page '")
  expect(code).toContain("'declared_view_rows', coalesce(")
  expect(code).toContain("raise exception 's2167 read-back:")
  expect(code).not.toMatch(/pg_temp|temporary table|temp table/i)
})

test('the rolled-back test covers naming, the refusals and the governed write on the named job', () => {
  for (const k of ["left(rj.id::text, 8) = 'c61881fa'", "('d10e5d64', 'b18e64c6', '5bdf3cea')",
    '(2) a read that is not the international view was named', "(2) a read printing another course''s code was named",
    '(2) a read with no fee object was named for the fee writers', '(2) a copy was named under a job that did not read it',
    '(2) a bound page was named as a view copy', '(2) an unknown module was named',
    "security.reader_job_admit_fees_governed_v2(j, 's2167-test', v_courses)", "declared_view_rows",
    '(4) % written fee rows carry an amount their evidence read does not print', 'CF-DBTEST-PASSED s2167']) expect(DBT).toContain(k)
})

test('no catalogue value, nothing dropped or deleted, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/latrobe|la trobe|eftsl|https?:\/\/[a-z]|january|february|march|july|semester|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b20[0-9]{2}\b/i)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate|alter)\b/im)
  expect(code).not.toMatch(/create or replace function (public|api)\.|website_v2_|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
