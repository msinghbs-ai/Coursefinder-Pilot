// Guards: CF-247 s2169 Engine-EvidenceRefresh (approved by name 21 Dec 2026 13:37; COORD-S1 release 159 item 3, release 158 item 4): an unchanged fee value read from a newer stored copy of the same registered address moves its evidence to that copy (own receipt, never a fill), a fee work row re-pairs at the year read to the newest readable copy in the registration's form, and the stored object is read back at both writes
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217201700_cf247_s2169_evidence_refresh_fee_copies.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2169_evidence_refresh_fee_copies.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const fn = (name) => {
  const i = CODE.indexOf(`CREATE OR REPLACE FUNCTION ${name}(`)
  expect(i).toBeGreaterThan(-1)
  return CODE.slice(i, CODE.indexOf('$function$;', i))
}
const { sumVerified } = await import(pathToFileURL('supabase/functions/fee-schedule-etl/apply-chunks.ts').href)

test('the live definitions are checked before they are replaced, and read back after', () => {
  expect(MIG).toContain("md5(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) <> 'e037c022aff5493dbabe8530f9c14f11'")
  expect(MIG).toContain("md5(pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure)) <> 'f136fc3b49b2148874a286cc8c888ffc'")
  expect(MIG).toMatch(/do \$rb\$[\s\S]*evidence_refresh_v1[\s\S]*fee_work_repair_v1[\s\S]*end \$rb\$;/)
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('the read-back of the stored object and the registration form are one function each', () => {
  expect(CODE).toMatch(/create or replace function security\.evidence_object_readback_v1\(p_evidence_id uuid\) returns text/)
  for (const r of ['EVIDENCE_NOT_FOUND', 'EVIDENCE_HASH_INVALID', 'EVIDENCE_PATH_MISSING', 'EVIDENCE_OBJECT_MISSING', 'EVIDENCE_OBJECT_EMPTY']) expect(CODE).toContain(`'${r}'`)
  expect(CODE).toContain("x.bucket_id = 'evidence' and x.name = e.storage_path and x.archived_at is null and not coalesce(x.is_delete_marker, false)")
  expect(CODE).toContain("select case when coalesce(p_format, 'pdf') = 'html' then coalesce(p_mime, '') like 'text/html%' else coalesce(p_mime, '') = 'application/pdf' end")
  expect(CODE).toMatch(/revoke all on function security\.evidence_object_readback_v1\(uuid\) from public, anon, authenticated;/)
})

test('the fee writer writes exactly as before and moves the evidence only for an equal value from an older copy of the address', () => {
  const a = fn('public.svc_fee_schedule_apply_verified_v1')
  // the rows written: still only courses with no active fee of this year or later
  expect(a).toContain("select jsonb_agg(b.x order by b.x->>'course_cricos', b.x->>'title') into eligible from jsonb_array_elements(coalesce(v_bound, '[]'::jsonb)) b(x)")
  expect(a).toContain("and f.fee_type='provider_current_tuition' and f.audience='international' and f.fee_year>=p_fee_year);")
  // the refresh: read back, own form, no held golden page; the same value; an older copy of the registered address; one amount per course
  expect(a).toContain('v_refresh_problem := coalesce(security.evidence_object_readback_v1(retained.id),')
  expect(a).toContain("then 'EVIDENCE_FORM_NOT_REGISTERED' end")
  expect(a).toContain("then 'GOLDEN_PAGE_HOLD' end);")
  expect(a).toContain('and f.fee_year = p_fee_year and f.amount = o.amount and f.basis = v_basis')
  expect(a).toContain('join pipeline.evidence_artifacts oe on oe.id = f.evidence_id and oe.source_url = reg.url and oe.captured_at < retained.captured_at')
  expect(a).toContain("group by 1 having count(distinct (b.x->>'printed_amount')::numeric) = 1")
  expect(a).toContain("security.mdg_fence_key_v1(f.course_id, 'fees')")
  // only evidence_id moves; the value columns are never set
  const upd = a.match(/update catalogue\.course_fees f set ([^\n]+)\n/)[1]
  expect(upd).toBe('evidence_id = retained.id, updated_at = now()')
  // own receipt, never a fill
  expect(a).toContain("select 'fees', 'evidence_refresh_v1', m.id::text, jsonb_build_object('contract', 'evidence_refresh_v1'")
  expect(a).toContain("'fill', false, 'value_changed', false")
  expect(a.match(/'pilot_write_v1'/g)?.length).toBe(2)  // the existing write receipt only (action and contract)
  // the older copy left backing nothing is closed, never deleted
  expect(a).toContain("update pipeline.evidence_artifacts e set valid_to = now(),")
  expect(a).toContain('and not exists (select from pipeline.evidence_entity_links l where l.evidence_id = e.id);')
  expect(a).toContain("'evidence_refresh',v_refresh")
})

test('the fee step re-pairs only at the year read, never after an apply, while a request is unanswered, under a pinned hash or a restricted registration', () => {
  const s = fn('security.brain_fee_schedule_step_v1')
  expect(s).toContain("if p_action='year_context_read' and work.evidence_id is not null and work.admission is null and gap.evidence->>'sha256' is null")
  expect(s).toContain('and not coalesce(reg.authorised_scope_required,false)')
  expect(s).toContain('and (work.request_id is null or exists (select from net._http_response n0 where n0.id = work.request_id)) then')
  expect(s).toContain('and security.fee_schedule_copy_form_ok_v1(reg.format, e.mime_type) and security.evidence_object_readback_v1(e.id) is null')
  expect(s).toContain('and (v_pair_fault is not null or e.captured_at > v_paired.captured_at)')
  expect(s).toContain("registration=null, request_action=null, request_id=null, lost_retry_of=null, updated_at=now() where gap_id=p_gap;")
  expect(s).toContain("values ('fees','fee_work_repair_v1',p_gap::text,")
  // a copy that does not read back is never handed to the worker
  expect(s).toMatch(/and security\.evidence_object_readback_v1\(e\.id\) is null  -- CF-247 s2169: a copy whose stored object is gone is never handed to the worker\n    and \(work\.evidence_id is null/)
  expect(s.indexOf('fee_work_repair_v1')).toBeLessThan(s.indexOf('select e.* into artifact'))
})

test('the worker adds up the chunks\' evidence refresh and keeps the first refusal', () => {
  const v = sumVerified([{ applied: 0, reason: 'NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS', evidence_refresh: { moved: 2, receipts: [7, 8], closed: 1 } },
                         { applied: 1, receipts: [9], evidence_refresh: { moved: 1, receipts: [10], closed: 0 } }], 50)
  expect(v.evidence_refresh).toEqual({ moved: 3, receipts: [7, 8, 10], closed: 1 })
  expect(sumVerified([{ applied: 0, evidence_refresh: { moved: 0, receipts: [], closed: 0, refused: 'EVIDENCE_OBJECT_MISSING' } }], 50).evidence_refresh)
    .toEqual({ moved: 0, receipts: [], closed: 0, refused: 'EVIDENCE_OBJECT_MISSING' })
  expect(sumVerified([{ applied: 1, receipts: [1] }], 50).evidence_refresh).toEqual({ moved: 0, receipts: [], closed: 0 })
})

test('the rolled-back database case proves each step, with every fixture picked at run time', () => {
  const body = DBT.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
  for (const n of [1, 2, 3, 4, 5, 6]) expect(body).toContain(`out := array_append(out, '${n} `)
  expect(body).toContain("raise exception 'CF-DBTEST-PASSED s2169_evidence_refresh_fee_copies: % checks: %'")
  const outside = DBT.replace(/(\$[A-Za-z_]*\$)[\s\S]*?\1/g, '')
  expect(outside).not.toMatch(/^\s*(begin|commit|rollback|end)\s*;/im)
  expect(body).not.toMatch(/\bconcurrently\b|pg_temp|create\s+(temp|temporary)\b|delete\s+from|drop\s+/i)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(body).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|\buniversity of\b|\b20[0-9]{2}\b/i)
})

test('no catalogue value in the migration and nothing dropped or deleted', () => {
  expect(CODE).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|\buniversity of\b|\b20[2-3][0-9]\b/i)
  expect(CODE).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(CODE).not.toMatch(/^\s*(drop|truncate)\b|\bdelete\s+from\b/im)
})
