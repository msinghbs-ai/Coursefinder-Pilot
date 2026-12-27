// Guards: CF-247 s2221 FeeSlot-NewestHeldCopy (COORD-S1 release 269 §3): before a fee slot replace or fill, every fee writer (the native writer of d74, reader jobs and Admit now, and the fee-list writer) puts the incoming copy to one shared test against the newest copy held for the slot, whatever its row state but withdrawn; an older copy with another value writes nothing (newer_copy_held), and the page and another document that disagree with neither newest are held (page_and_list_disagree).
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2221_fee_slot_newest_held_copy.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228190_cf247_s2221_fee_slot_newest_held_copy.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const cut = (start) => { const i = sql.indexOf(start); return sql.slice(i, sql.indexOf('$function$;', i)) }
const native = cut('CREATE OR REPLACE FUNCTION security.native_fee_admit_v1')
const list = cut('CREATE OR REPLACE FUNCTION public.svc_fee_schedule_apply(')
const shared = sql.slice(sql.indexOf('create or replace function security.fee_slot_newest_held_v1'), sql.indexOf('revoke all on function security.fee_slot_newest_held_v1'))
const dbt = fs.readFileSync('supabase/tests/s2221_fee_slot_newest_held_copy.sql', 'utf8')

test('housekeeping header, guarded bodies, post checks; nothing dropped, deleted or temporary; G3 untouched; no catalogue value', () => {
  expect(sql).toMatch(/^-- Replaces: the active-row-only copy comparison of security\.native_fee_admit_v1/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  for (const m of ['d95fbc88da98cf5c1432a9404b210dbb', '988317c73d0740cb75797d38d9ccd6ec'])
    expect(body).toMatch(new RegExp(`do \\$guard\\$[\\s\\S]*${m}[\\s\\S]*end \\$guard\\$`))
  expect(body).toMatch(/do \$post\$[\s\S]*the native writer does not put rows to the shared test[\s\S]*the fee-list writer does not put rows to the shared test[\s\S]*the validator qualified set moved[\s\S]*the D74 build key moved[\s\S]*the active jobs moved[\s\S]*end \$post\$/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|view|trigger|column|constraint|index)\b|\btruncate\b|create\s+temp|create\s+table/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/cron\.schedule|platform_toolset_settings/)
  // RULE 0 §5: no university, address, course code or amount in the code
  expect(shared).not.toMatch(/https?:|swinburne|\b\d{6}[A-Z]\b|\b\d{4,}\.\d{2}\b/i)
  expect(sql).toContain('revoke all on function security.fee_slot_newest_held_v1(uuid, integer, text, text, uuid, numeric, text) from public, anon, authenticated;')
  expect(sql).toContain("comment on function security.fee_slot_newest_held_v1(uuid, integer, text, text, uuid, numeric, text) is 'CF-247 s2221")
  for (const f of [native, shared]) expect(f).toMatch(/SET search_path TO ''|set search_path to ''/)
  expect(body).not.toMatch(/function\s+security\.(pilot_write_validate_v1|pilot_write_validate_batch_v1|pilot_write_receipt_target_v1|fee_plausibility_row_v1|pilot_write_recover_v1|pilot_write_validator_md5_v1|fee_slot_supersede_v1)\b/i)
})

test('the shared test: newest held copy of any state but withdrawn or never verified; older with another value is held; page and list disagreeing with neither newest is held', () => {
  expect(shared).toMatch(/^stable$/m)
  expect(shared).not.toMatch(/\b(update|insert|delete)\b/i)
  expect(shared.match(/x\.status in \('active', 'superseded'\)/g)).toHaveLength(2)
  expect(shared).toContain("coalesce(e.captured_at, e.created_at) at_")
  expect(shared).toContain("if n.fee_id is not null and n.at_ > m.at_ and not coalesce(n.same_value, false) then")
  expect(shared).toContain("'reason', 'newer_copy_held'")
  expect(shared).toContain("'reason', 'page_and_list_disagree'")
  expect(shared).toContain("and rtrim(split_part(e.source_url, '#', 1), '/') is distinct from m.url")
  expect(shared).toContain("and x.evidence_id <> m.id and coalesce(e.captured_at, e.created_at) >= m.at_) then")
  // both copies are named
  for (const k of ["'incoming', jsonb_build_object('evidence_id', m.id", "'newest', jsonb_build_object('fee_id', n.fee_id", "'active', jsonb_build_object('fee_id', a.fee_id"])
    expect(shared).toContain(k)
})

test('the native writer (d74, reader jobs, Admit now): the shared test after newer_value_kept and newer_copy_kept; a hold writes nothing; equal values stay unchanged', () => {
  const t = native.indexOf('v_hold := security.fee_slot_newest_held_v1(')
  expect(t).toBeGreaterThan(native.indexOf("v_older := v_newer is not null;"))
  expect(native).toContain("if v_newer is null and nullif(r->>'evidence_id', '') is not null then")
  // the order of the answers: country, newer value/copy kept, withdrawn copy, equal value, then the hold, then the write
  const order = ["v_res := jsonb_build_object('outcome', 'held', 'reason', 'COUNTRY_NOT_CONFIGURED')", "elsif v_newer is not null then",
                 "'withdrawn_from_this_copy'", "elsif v_same is not null and v_hold is not null then", "elsif v_same is not null then",
                 "elsif v_hold is not null then", "begin  -- C31"]
  const at = order.map((s) => native.indexOf(s))
  for (let i = 1; i < at.length; i++) expect(at[i]).toBeGreaterThan(at[i - 1])
  // an equal value never clears another active row when the hold answers; the slot supersede is not called on that path
  const eq = native.slice(native.indexOf('elsif v_same is not null and v_hold is not null then'), native.indexOf('elsif v_same is not null then'))
  expect(eq).toContain("v_res := jsonb_build_object('outcome', 'unchanged', 'fee_id', v_same)")
  expect(eq).not.toContain('fee_slot_supersede_v1')
  expect(native).toContain("v_res := v_hold;")
  expect(native).toContain("v_hold := null;")
})

test('the fee-list writer: a slot with no value of the year is not filled from a copy that fails the shared test; same-year rows unchanged', () => {
  expect(list).toContain("if not (r.cur is not null and (r.cur->>'fee_year')::int = p_fee_year) then")
  expect(list).toContain("v_hold:=security.fee_slot_newest_held_v1(r.course_id, p_fee_year, 'international', 'provider_current_tuition', p_evidence_id, r.amount, v_row_basis);")
  expect(list).toContain("if v_hold is not null then v_skipped:=v_skipped||(jsonb_build_object('code',r.code)||(v_hold-'outcome')); continue; end if;")
  expect(list.indexOf('v_hold:=security.fee_slot_newest_held_v1')).toBeGreaterThan(list.indexOf("'same fee year, different amount (Layer 4)'"))
  expect(list.indexOf('v_hold:=security.fee_slot_newest_held_v1')).toBeLessThan(list.indexOf('public.svc_coursefacts_apply_record('))
})

test('the rolled-back test covers release 269 §3 cases on the live slot and ends with the marker', () => {
  for (const k of ['(S)', '(N)', '(W)', '(E)', '(D)', '(F)', '(C)', 'CF-DBTEST-PASSED s2221', "'d74:s2221-db-test'", "'reader_job:s2221-db-test'",
                   '{"held:newer_copy_held": 1}', '{"held:page_and_list_disagree": 1}', '{"unchanged:newer_copy_kept": 1}', 'public.svc_fee_schedule_apply(',
                   '149d76fc-913d-4cc2-843a-ce91c2152515', '7d2d7c04-6169-472d-aa08-1a1ced52cad6', '1c92e4add6b3bc266114261881856a20', '719137ef2ba5062606911eb48a9f99fa'])
    expect(dbt).toContain(k)
  expect(dbt).not.toMatch(/create\s+temp/i)
})
