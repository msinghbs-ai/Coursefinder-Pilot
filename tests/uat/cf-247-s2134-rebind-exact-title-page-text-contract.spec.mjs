// Guards: COORD-S1 release 120 §1 and §2 (Engine-ReaderGateMaintenance; MARATHON-PLAN-22-23-DEC §4, P0): a course page rebind asks for the page
// text its exact-title proof needs (the exact unique title is proved from the stored copy's signed page text, never from the caller's word),
// explains a read copy that proves nothing (shared title to Layer 4, partial title or another page), and refuses a NULL or blank address.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217198100_cf247_s2134_rebind_exact_title_page_text.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2134_rebind_exact_title_page_text.sql', 'utf8')

test('both rebinds refuse an empty address before any write (edited against the definitions read)', () => {
  expect(code).toContain("'security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure, 'db9a874637267e7d2401e0ebf78e010a'")
  expect(code).toContain("'security.course_page_rebind_v2(uuid,text,text,text)'::regprocedure, '29a11e460f766b01c7b39a26f88948b4'")
  const guard = "if p_url is null or p_url !~ '\\S' then\n    raise exception 'INVALID_INPUT: a course page address is required (none or a blank one was given)' using errcode = '22023';"
  expect(code.split(guard).length - 1).toBe(2)
})

test('the rebind asks for the page text of the newest stored copy when the address is not proved, and keeps the healthy-binding guard', () => {
  expect(code).toContain("security.page_text_ensure_v1(v_pid, array[v_ev], 'course page rebind: exact-title identity (s2134): '")
  expect(code).toContain("and r.evidence_sha256 = e.content_hash")
  expect(code).toContain('and i.result_reader_version = r.reader_version and i.fenced)')
  expect(code).toContain("if v_res !~ '^(relinked|read again|kept): '")
  // a read is in flight from its manifest on (not yet claimed included), inside the existing wait window setting
  expect(code).toContain("'security.page_text_ensure_v1(uuid,uuid[],text,integer)'::regprocedure, 'a284d997db813daf001172bb45d6d47a'")
  expect(code).toContain('pipeline.reader_job_manifests m left join pipeline.reader_jobs j on j.id = m.job_id')
  expect(code).toContain("and coalesce(j.created_at, m.created_at) >= now() - make_interval(mins => security.pipeline_num_v1('reader.page_text_ensure_wait_minutes', 30)::integer)")
  expect(code).toContain("raise exception using errcode = 'P0001', message = 'S1988_KEEP_HEALTHY', detail = v_res;")
  // the caller's identity word is never an identity: the binding's identity is still set only by course_page_rebind_v1
  expect(code).not.toMatch(/update pipeline\.coverage_course_pages/i)
  expect(code).not.toContain('course_page_check_v1')
})

test('a read copy that proves nothing is explained: a shared title goes to Layer 4', () => {
  expect(code).toContain("active courses of the university share it, so a title is not unique and identity goes to Layer 4'")
  expect(code).toContain("does not show this course''s exact title (a partial title goes to Layer 4; another page needs the course''s own page captured again)'")
})

test('the rolled-back test covers every case and fails on a missing prerequisite', () => {
  for (const k of ["'(1) rebind_v2 took an empty address (%): % % %'", "'(1) rebind_v1 took an empty address (%): % % %'",
    "'(1) an empty address changed the binding or logged a rebind: %'", "'(2) the page text read was not requested: % (manifests %, identity %)'",
    "'(3) a read in flight was sent again: %'", "'(4) the exact unique title on the read copy did not prove identity: % %'",
    "'(5) a partial title proved identity or asked again: % %'", "'(6) another page proved identity or was not named: % %'",
    "'(7) a shared title proved identity or was not sent to Layer 4: % %'", "'s2134-setup: ", 'CF-DBTEST-PASSED s2134'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(MIG).not.toMatch(/sydney|085860G|381e279a/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
