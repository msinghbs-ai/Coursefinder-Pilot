// Guards: CF-247 s1410 (PC-20261130-S2-END-TO-END; shared-function claim admin #1293 comment 7265802000): the s1403 adapters are wired into the structured intake by two md5-guarded, exact-text edits of S1-Build's shared functions: submit accepts a provider entry matrix (domain aer, scope provider_minimum) without a course; record sends it to security.gdam_entry_matrix_admit_v1 and a scholarship candidate to security.gdam_scholarship_admit_v1 (replacing HELD:SCHOLARSHIP); exact-course aer and the other domains are unchanged; nothing else is edited
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261202041000_cf247_s1410_gdam_matrix_scholarship_wiring.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const fx = JSON.parse(fs.readFileSync('tests/fixtures/gdam/s1410-wiring-e2e.json', 'utf8'))

test('two md5-guarded exact-text edits of the live shared functions and nothing else', () => {
  expect(code).toContain("if md5(d) <> '463ecf2aa87104dbf2b8759342e4e8e6' then raise exception 'CF-247 s1410: structured_intake_submit_v1")
  expect(code).toContain("if md5(d) <> '0fbc262b7afd65237df4c203b846d069' then raise exception 'CF-247 s1410: structured_intake_record_v1")
  expect(code).toContain("if (length(d) - length(replace(d, v_old, ''))) / length(v_old) <> 1 then raise exception 'CF-247 s1410: submit edit point not found exactly once'")
  expect(code).toContain("if v_old not like '%HELD:SCHOLARSHIP%' or length(v_old) > 1500 then raise exception")
  expect((code.match(/pg_get_functiondef\('security\.[a-z0-9_]+\(/g) || []).sort()).toEqual(["pg_get_functiondef('security.structured_intake_record_v1(", "pg_get_functiondef('security.structured_intake_submit_v1("])
  expect(code).not.toMatch(/create or replace function|alter table|create table|cron\.|drop |delete from/i)
  expect(m).toMatch(/^-- Replaces: the HELD:SCHOLARSHIP hold/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
})

test('the new branches call the s1403 adapters and keep the verification record', () => {
  expect(code).toContain("v_old := $o$if v_err is null and v_dom = 'aer' and v_cid is null then v_err := 'an academic entry candidate names its course'; end if;$o$;")
  expect(code).toContain("and v_scope <> 'provider_minimum' then")
  expect(code).toContain('v_fa := security.gdam_scholarship_admit_v1(i.id, v_proofs);')
  expect(code).toContain("elsif i.domain = 'aer' and i.scope = 'provider_minimum' then")
  expect(code).toContain('v_fa := security.gdam_entry_matrix_admit_v1(i.id, v_proofs);')
  expect(code).toContain("v_rev := nullif(v_fa->'writer_result'->>'review_item_id', '')::uuid;")
  expect((code.match(/v_ver := v_ver \|\| jsonb_build_object\('admission', v_fa - 'status' - 'reason'\);/g) || []).length).toBe(2)
})

test('end-to-end live rehearsal (rolled back) through the real submit and record functions', () => {
  expect(fx.run).toBe('46337338119')
  expect(fx.native_identity.spoof_refused).toBe(true)
  expect(fx.submit).toEqual({ received: 2, refused: ['tafe-nocourse: an academic entry candidate names its course (a provider entry matrix is scope provider_minimum)'] })
  expect(fx.record_matrix.status).toBe('proposed')
  expect(fx.record_matrix.writer).toBe('public.svc_entry_matrix_record')
  expect(fx.record_matrix.review_item_linked).toBe(true)
  expect(fx.record_scholarship.reason).toMatch(/^HELD:VALUE_CONFLICT/)
  expect(fx.unchanged).toEqual({ held_scholarship_text_gone: true, exact_course_branch_kept: true })
})
