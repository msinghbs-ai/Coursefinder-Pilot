// Guards: CF-247 s2206 FeeSchedule-BasisAsRegistered (COORD-S1 release 265 sections 2 and 3; name approved by COORD-S1 under the Platform Admin's 26 Dec 2026 item 2 delegation): a fee list's rows store the registration's own basis (indicative_annual stays indicative_annual) with a note that matches it; the fee key keeps the family so no second live fee is written; annual and indicative_annual stay one family for every comparison; rows already written with the wrong label of the family are corrected only through one governed, logged route (rows named, preview by default, receipt citing the corrected one, manual locks honoured, never another family).
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2206_fee_schedule_basis_as_registered.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217227965_cf247_s2206_fee_schedule_basis_as_registered.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2206_fee_schedule_basis_as_registered.sql', 'utf8')
const fn = (name) => { const i = body.indexOf(`CREATE OR REPLACE FUNCTION ${name}(`) >= 0 ? body.indexOf(`CREATE OR REPLACE FUNCTION ${name}(`) : body.indexOf(`create or replace function ${name}(`); return body.slice(i, body.indexOf('$function$;', i)) }
const writer = fn('public.svc_fee_schedule_apply'), verified = fn('public.svc_fee_schedule_apply_verified_v1'), route = fn('security.fee_schedule_basis_as_registered_v1')

test('housekeeping header, md5 pre-checks of both replaced bodies, grants, read-back; nothing dropped, deleted or temporary; G3 untouched; no catalogue value', () => {
  expect(sql).toMatch(/^-- Replaces: public\.svc_fee_schedule_apply body .*public\.svc_fee_schedule_apply_verified_v1 body/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*8281cb2179c59418ded40bc464ff5304[\s\S]*26c2bcdd3a90602390f9913e0e4a8d2b[\s\S]*end \$pre\$/)
  expect(body).toMatch(/do \$rb\$[\s\S]*1c92e4add6b3bc266114261881856a20[\s\S]*s2206 read-back/)
  expect(body).toContain('grant execute on function security.fee_schedule_basis_as_registered_v1(uuid[], text, boolean, text) to service_role;')
  expect(body).toContain('revoke all on function security.fee_schedule_basis_as_registered_v1(uuid[], text, boolean, text) from public, anon, authenticated;')
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger)\b|\btruncate\b|create\s+temp|alter\s+table/i)
  expect(body).not.toMatch(/create or replace function security\.(pilot_write_valid|fee_basis_family_v1|fee_schedule_expected_basis_v1)/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\.|\b20[0-9]{2}\b(?! Dec| AEDT)/i)  // RULE 0 section 5
})

test('the writer stores the registration basis inside the family; the fee key keeps the family; the note matches', () => {
  expect(writer).toContain('v_row_basis:=coalesce(security.fee_schedule_expected_basis_v1(v_reg), v_basis);')
  expect(writer).toContain('if security.fee_basis_family_v1(v_row_basis) is distinct from security.fee_basis_family_v1(v_basis) then v_row_basis:=v_basis; end if;')
  expect(writer).toContain("'fee_basis',v_row_basis,'currency_code','AUD'")
  expect(writer).toContain("||':international:'||p_fee_year||':'||v_basis,")  // the key: the family, so either label's row is found
  expect(writer).toContain("case when v_basis='annual' then replace(v_row_basis,'_',' ')||' fee for one full-time year'")
  expect(writer).not.toContain("'fee_basis',v_basis,")
})

test('the verified apply finds the row of either label of the family; nothing else changes in it', () => {
  expect(verified).toContain('and f.amount = o.amount and security.fee_basis_family_v1(f.basis) = security.fee_basis_family_v1(v_basis)')
  expect(verified).not.toContain('f.amount = o.amount and f.basis = v_basis')
})

test('the label route: rows named, preview by default, each row checked against its own receipt and registration, never another family, locks honoured, receipt cites the corrected one', () => {
  expect(route).toContain('p_apply boolean default false')
  expect(route).toContain("if p_rows is null or cardinality(p_rows) = 0 then raise exception 'INVALID_INPUT: name the fee rows'; end if;")
  expect(route).toContain("if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: give a reason'; end if;")
  expect(route).toContain('perform pg_advisory_xact_lock(security.course_fee_writer_key_v1(')
  for (const why of ['row_missing', 'row_not_active_tuition', 'not_a_fee_list_row', 'no_receipt', 'receipt_not_a_fee_list_write', 'changed_after_receipt',
    'differs_from_receipt', 'registration_missing', 'registration_ambiguous', 'year_not_registered', 'registered_basis_missing', 'already_as_registered',
    'other_family', 'manually_locked']) expect(route).toContain(`'${why}'`)
  expect(route).toContain("when security.fee_basis_family_v1(f.basis) is distinct from security.fee_basis_family_v1(v_exp) then 'other_family'")
  expect(route.indexOf("if v_why is not null or not coalesce(p_apply, false) then")).toBeLessThan(route.indexOf('update catalogue.course_fees set basis = v_exp'))
  expect(route).toContain("update catalogue.course_fees set basis = v_exp, notes = v_note, updated_at = now() where id = f.id;")
  expect(route).not.toMatch(/set[^;]*\b(amount|fee_year|status|evidence_id|source_id)\s*=/)
  expect(route).toContain("'write', 'basis_as_registered', 'corrects_event', rc.id")
  expect(route).toContain("'before', jsonb_build_object('basis', f.basis, 'notes', f.notes)")
  expect(route).toContain("perform search.course_refresh_request_v1(v_courses, 'fee basis as registered (s2206)')")
})

test('the s2205 rolled-back test carries the relabelled-after-write case in the real order (release 271 section 7)', () => {
  const t = fs.readFileSync('supabase/tests/s2205_fee_schedule_publish_order.sql', 'utf8')
  expect(t).toContain("r := security.fee_schedule_basis_as_registered_v1(v_rows, 's2205 test', true, 's2205 test');")
  expect(t).toContain("raise exception 's2205 (I): a relabelled row failed changed_after_receipt: %', r; end if;")
  expect(t).toContain('perform security.pilot_write_validate_v1((v_x->>\'receipt\')::bigint);')
})

test('rolled-back database test: the real writer and validator, each case', () => {
  for (const k of ['s2206 (A)', 's2206 (B)', 's2206 (C)', 's2206 (D)', 's2206 (E)']) expect(dbt).toContain(k)
  expect(dbt).toContain('r := public.svc_fee_schedule_apply(')
  expect(dbt).toContain('r := security.pilot_write_validate_v1(v_new);')
  expect(dbt).not.toMatch(/insert into pipeline\.(pilot_write_outcomes|manual_locks)/)
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED s2206")
  expect(dbt).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|https?:\/\//)
})
