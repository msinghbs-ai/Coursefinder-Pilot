// Guards: COORD-S1 release 142 (P0, 22 Dec 2026; Engine-Writers, intakes): the intake writers (the cycle writer, the governed job writer and
// Admit now's insert path) take a signed, fenced read of the switched-on intakes module's declared view of the course's bound page (page_view
// data_path or query, same own host, own code printed, international view) as they take the bound page itself; one course or none; every other
// gate unchanged.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217200900_cf247_s2161_intake_writers_declared_view_reads.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2161_intake_writers_declared_view_reads.sql', 'utf8')

test('the view proof: signed fenced read in the job, switched-on intakes version, own host, international view, the view of one bound page', () => {
  for (const k of ["if p_output -> 'international_view' is distinct from 'true'::jsonb then return null; end if;",
    "where b.evidence_id = p_evidence and b.status = 'bound') then return null; end if;",
    'and it.result_reader_version = r.reader_version and it.fenced',
    'r.evidence_sha256 = a.content_hash',
    "where s.provider_id = v_prov and s.module = 'intakes' and s.active_version is not null;",
    "coalesce(v_pv ->> 'type', '') not in ('data_path', 'query')",
    "not (v_mp ->> 'mapping_version' = v_act::text or v_mp ->> 'mapping_sha256' = v_act_sha)",
    "security.provider_page_host_v1(v_prov, a.source_url) is distinct from 'own'",
    'security.page_view_declared_v1(v_prov, a.source_url)',
    'security.d74_same_course_page_v2(v_prov, g.url, a.source_url)',
    "security.page_view_data_path_rx_v1(v_pv ->> 'template', sl.s)",
    'security.intake_read_names_course_v1(g.course_id, c.course_code, p_output, g.url)',
    'if coalesce(cardinality(v_hits), 0) <> 1 then return null; end if;']) expect(code).toContain(k)
})

test('the three writers take the view read; Admit now prefers a view read only when it read intakes', () => {
  expect(code).toContain("'693686c77b54470ec58f8881a2943e87'")
  expect(code).toContain("'9562c4e44b6f584a70b68f7759960624'")
  expect(code).toContain("'5bdb7fa678758ff26edb52bafca398ab'")
  expect(code).toContain('from (select security.intake_view_bound_course_v1(res.job_id, res.evidence_id, res.output) cid) vw')
  expect(code).toContain('select security.intake_view_bound_course_v1(r.job_id, r.evidence_id, r.output)) g')
  expect(code).toContain("and g.course_id is not null;")
  expect(code).toContain('cross join lateral security.intake_view_reads_v1(g.course_id) vr')
  expect(code).toContain("case when vr.output->>'intake_status' = 'read' then 0 else 2 end, true")
  expect(code).toContain('order by q.course_id, q.rank, q.recorded_at desc) z')
  expect(code).toContain("raise exception 's2161 read-back:")
})

test('the rolled-back test covers naming, negatives, Admit now and the governed route on the two jobs', () => {
  for (const k of ["left(x.id::text, 8) in ('6282db02', '2ee1ff61')", '(2) a read that is not the international view was named',
    '(2) a copy was named under a job that did not read it', '(2) a bound page was named as a view copy',
    '(3) the newest view read of a named course was not returned', '(4) Admit now wrote no row from a view read',
    "security.reader_job_admit_intakes_governed_v2(j, 's2161-test', null)", '(5) % written rows carry a date their evidence read does not print',
    'CF-DBTEST-PASSED s2161']) expect(DBT).toContain(k)
})

test('no catalogue value, nothing dropped or deleted, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/melbourne|unimelb|how-to-apply|international student|https?:\/\/[a-z]|january|february|march|july|semester|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate|alter)\b/im)
  expect(code).not.toMatch(/create or replace function (public|api)\.|website_v2_|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(code).not.toMatch(/temporary table|temp table/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
