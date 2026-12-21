// Guards: COORD-S1 release 89 item 2 (AdmitNow-Field-Deadline, approved by name; SS-Programme-Control 01:14 on s2092): a request for chosen
// courses never writes or counts another course; written rows are counted with their real receipt ids; a proved "nothing applicable" is held by
// reason, and a missing read fails the required work.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217192900_cf247_s2096_deadline_course_scope.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2096_deadline_course_scope.sql', 'utf8')

test('the governed writer takes an optional course scope; the four-argument form is the writer with none (definition pinned)', () => {
  expect(code).toContain("if md5(v_def) <> '8473907cdcc65c032157f2702bdea986' then")
  expect(code).toContain('where (p_courses is null or v.course_id = any (p_courses))')
  expect(code).toContain('select security.d74_deadline_batch_v1(p_provider, p_job, p_year, p_limit, null::uuid[])')
  expect(code).toContain('revoke all on function security.d74_deadline_batch_v1(uuid, uuid, integer, integer, uuid[]) from public, anon, authenticated;')
})

test('Admit now passes its chosen courses before the writer and tells nothing-applicable from a missing read (definition pinned)', () => {
  expect(code).toContain("'38a0a649a672e3ab3a6f03face45fd2f'")
  expect(code).toContain("v_year, security.pipeline_num_v1('d74.extra_rows_per_batch', 40)::int, u.course_ids);")
  expect(code).toContain("v := security.admit_now_hold_v1(v, 'ABSENT_ON_PAGE', v_courses);")
  expect(code).toContain("v := security.admit_now_hold_v1(v, 'NO_STRUCTURED_DEADLINE_ROWS', v_courses);")
  expect(code).toContain("v := jsonb_set(v, '{failed}', to_jsonb(greatest(v_items - v_courses, case when v_complete then 0 else 1 end)));")
})

test('only rows of the chosen courses are counted, each written row with its real receipt id (definitions pinned)', () => {
  expect(code).toContain("'54c23b124ff0c7577d44c4950606da1f'")
  expect(code).toContain("v_receipt_ids := v_receipt_ids || to_jsonb(d.receipt_id);")
  expect(code).toContain("v_receipt_ids := v_receipt_ids || to_jsonb(v_event);")
  expect(code).toContain("'ed2229be0ed35579d69452c9790aadfa'")
  expect(code).toContain("receipts = receipts + coalesce((r->>'receipts')::int, 0),")
})

test('the D74 build is declared for this change only', () => {
  expect(code).toContain("where fn not like 'd74_deadline_batch_v1(%';")
  expect(code).toContain("perform security.d74_build_declare_v1('s2096 AdmitNow-Field-Deadline (release 89 item 2): deadline writer course scope; key kept', false);")
})

test('the rolled-back database test covers both paths for an unchosen course, receipts, a held reason and the no-write negative', () => {
  for (const k of ["'scoped counts: %'", "'the unchosen course B was changed'", "'the chosen course A was not replaced'",
    "'the receipt ids are not the real receipts: %'", "'a scope naming no course still wrote or took rows: %'", 'CF-DBTEST-PASSED s2096']) expect(DBT).toContain(k)
})

test('no university value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
