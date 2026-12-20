// Guards: COORD-S1 release 96 §2 and release 97 §3(a), §6 (Engine-ReaderGateMaintenance; QA-10 on s2106, QA-11 on s2110): one strict case
// scope for fees, intakes, english and entry; raw bindings first; the GOLD2 identity path only with no binding.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217196400_cf247_s2114_case_scope_strict.sql', 'utf8')
const body = MIG.split('\n-- read-back')[0].replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2114_case_scope_strict.sql', 'utf8')

test('the live body is replaced only as it was read', () => {
  expect(body).toContain("'security.case_evidence_in_scope_v1(uuid,text,uuid)'::regprocedure), chr(13), '')) <> 'a59692afe88ce9bd78ef144aae59e9c9'")
})

test('raw bindings first; exactly one, active, of this university, and the identity agrees', () => {
  expect(body).toContain("v_raw := array(select distinct g.course_id from pipeline.coverage_course_pages g where g.evidence_id = p_evidence and g.status = 'bound');")
  expect(body).toContain('if cardinality(v_raw) <> 1 then return false; end if;')
  expect(body).toContain("co.id = v_raw[1] and co.provider_id = p_provider and co.lifecycle_status = 'active') then return false; end if;")
  expect(body).toContain('return cardinality(v_ident) = 0 or v_ident[1] = v_raw[1];')
  expect(body).not.toContain('return v_ident[1] = any (v_bound);')
})

test('no binding: entry source, then the GOLD2 identity path with no other binding of the address, then the exact address', () => {
  expect(body).toContain("if p_field = 'entry' and exists (select 1 from pipeline.entry_matrix_sources s")
  expect(body).toContain("where g.status = 'bound' and g.course_id <> v_ident[1] and split_part(e2.source_url, '#', 1) = split_part(v_url, '#', 1));")
  expect(body).toContain("where g.status = 'bound' and e2.source_url = v_url);")
})

test('the rolled-back database test plants every strict negative and the controls', () => {
  for (const k of ["'(1) the control copy is not in scope'", "'(1) a live case left scope for a reason other than release 97 §6: % v% %'", "'(2) an inactive sole binding was in scope'",
    "'(3) a copy bound to two active courses was in scope'", "'(4) a binding the identity disagrees with was in scope'", "'(5) the GOLD2 identity path was refused'",
    "'(6) an address bound to another course was in scope'", "'(7) an unbound registered entry source was not in scope'",
    "'(7) an entry source bound to two courses was in scope'", 'CF-DBTEST-PASSED s2114']) expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(body).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
