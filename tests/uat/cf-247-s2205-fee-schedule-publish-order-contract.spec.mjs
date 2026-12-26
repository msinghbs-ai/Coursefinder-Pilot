// Guards: CF-247 s2205 FeeSchedule-PublishOrder (COORD-S1 release 266 §2; name approved by COORD-S1 under the Platform Admin's 26 Dec 2026 item 2 delegation): a fee list source's search gate opens only from the pre-publication proof (verdict a) of its whole active and held cohort, and only where it has no gate row; a blocked gate is never touched; consumer_not_showing is never a pass (the validator, verdict b, is untouched); one failing row keeps the gate shut and is named; a second run changes nothing.
// Part 2 (COORD-S1 release 267 sections 1 and 2): the basis is compared by family and each row is judged by its latest receipt.
// Source contract on the migrations (no database). The rolled-back database proof is supabase/tests/s2205_fee_schedule_publish_order.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217227960_cf247_s2205_fee_schedule_publish_order.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2205_fee_schedule_publish_order.sql', 'utf8')
const fn = (name) => { const i = body.indexOf(`create or replace function ${name}(`); return body.slice(i, body.indexOf('$function$;', i)) }
const sql2 = fs.readFileSync('supabase/migrations/20261217227970_cf247_s2205_fee_schedule_publish_order_part2.sql', 'utf8')
const body2 = sql2.replace(/^--.*$/gm, '')
const proof2 = (() => { const i = body2.indexOf('create or replace function security.fee_schedule_prepublication_proof_v1('); return body2.slice(i, body2.indexOf('$function$;', i)) })()
const proof = fn('security.fee_schedule_prepublication_proof_v1'), tg = fn('security.fee_schedule_gate_on_validation_tg_v1'), basis = fn('security.fee_schedule_expected_basis_v1')

test('housekeeping header, md5 pre-checks of the replaced trigger body and the kept helper, grants, read-back; nothing dropped, deleted or temporary; G3 untouched; no catalogue value', () => {
  expect(sql).toMatch(/^-- Replaces: security\.fee_schedule_gate_on_validation_tg_v1 body \(s2071; same signature\)/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*0955dd57bded8faa808e438648ab7b3b[\s\S]*a7cc02ffaf65781091a46f63fea45340[\s\S]*end \$pre\$/)
  expect(body).toMatch(/do \$rb\$[\s\S]*s2205 read-back/)
  expect(body).toContain("security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20'")
  expect(body).toContain('grant execute on function security.fee_schedule_prepublication_proof_v1(uuid, uuid[], text, boolean) to service_role;')
  expect(body).toContain('revoke all on function security.fee_schedule_prepublication_proof_v1(uuid, uuid[], text, boolean) from public, anon, authenticated;')
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger)\b|\btruncate\b|create\s+temp/i)
  expect(body).not.toMatch(/create or replace function security\.pilot_write_valid|create or replace function security\.fee_schedule_search_gate_open_v1/)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\.|\b20[0-9]{2}\b(?! Dec| AEDT)/i)  // RULE 0 §5
  expect(body).not.toMatch(/'cricos'/i)  // RULE 0 §7: codes by the course's own registrations, any scheme
})

test('verdict (a): only a source with no gate row; the whole cohort; each failing row named; the opening through the s2071 helper; check only writes nothing', () => {
  expect(proof).toContain("if v_gate is not null then  -- only a source with no gate row is opened")
  expect(proof).toContain("and (f.status = 'active' or not (f.status = any (v_retired)))")
  for (const why of ['no_receipt', 'receipt_not_this_list', 'written_before_receipt', 'changed_after_receipt', 'differs_from_receipt', 'registration_missing',
    'year_not_registered', 'audience_not_international', 'basis_not_as_registered', 'code_not_registered', 'manually_locked', 'not_validated', 'superseded']) {
    expect(proof).toContain(`'${why}'`)
  }
  expect(proof).toContain("when lo.state = 'cannot_validate' and lo.reason = 'consumer_not_showing' and lo.missing = array['consumer_showing']::text[] then null")
  expect(proof).toContain("else 'held_' || lo.state || coalesce(':' || lo.reason, '')")
  expect(proof).toContain('from pipeline.pilot_write_validator_targets t where t.table_name = \'catalogue.course_fees\'')
  expect(proof.indexOf("if not coalesce(p_open, false) then  -- check only: nothing written")).toBeLessThan(proof.indexOf('insert into pipeline.admin_control_events'))
  expect(proof.indexOf("if v_outcome = 'held' then")).toBeLessThan(proof.indexOf('security.fee_schedule_search_gate_open_v1(p_source, v_courses,'))
  expect(proof).toContain('if v_last is distinct from v_digest then')
  expect(proof).not.toMatch(/insert into search\.enrichment_source_gates|update search\.enrichment_source_gates/)
  expect(basis).toContain("security.fee_basis_family_v1(coalesce(security.fee_schedule_period_v1(p_reg), 'year')) = 'annual' then p_reg.basis")
})

test('the trigger: (a) outcomes or valid ones; no gate row -> the proof; approved -> as s2071 plus one refresh after opening; blocked -> nothing; never stops the validator', () => {
  expect(tg).toContain("where (o.state = 'valid' or (o.state = 'cannot_validate' and o.reason = 'consumer_not_showing' and o.missing = array['consumer_showing']::text[]))")
  expect(tg).toContain("perform security.fee_schedule_prepublication_proof_v1(s.source_id, s.courses,")
  expect(tg).toContain("perform security.fee_schedule_search_gate_open_v1(s.source_id, s.valid_courses,")
  expect(tg).toContain("q.requested_at >= coalesce(v_at, '-infinity'::timestamptz)")
  expect(tg).toContain('exception when others then null;')
  expect(tg).not.toMatch(/insert into pipeline\.pilot_write_outcomes|update pipeline\.pilot_write_outcomes/)
})

test('rolled-back database test: real order, no injected outcome, each case', () => {
  for (const k of ['s2205 (F)', 's2205 (G)', 's2205 (H)']) expect(dbt).toContain(k)
  for (const k of ['s2205 (A1)', 's2205 (A2)', 's2205 (A3)', 's2205 (A4)', 's2205 (B)', 's2205 (C)', 's2205 (D)', 's2205 (E)']) expect(dbt).toContain(k)
  expect(dbt).toContain('r := security.pilot_write_validate_v1(rc);')
  expect(dbt).not.toMatch(/insert into pipeline\.pilot_write_outcomes/)
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED s2205")
  expect(dbt).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|https?:\/\//)
})

test('part 2: basis by family, each row judged by its latest receipt; the trigger, the helper and the validator untouched; housekeeping; no catalogue value', () => {
  expect(sql2).toMatch(/^-- Replaces: security\.fee_schedule_prepublication_proof_v1 body \(s2205 first form; same signature\)/m)
  expect(sql2).toMatch(/^-- Retires: nothing$/m)
  expect(body2).toMatch(/do \$pre\$[\s\S]*b7bb32062ac927cf3ac5e25cdaebe29e[\s\S]*82d47c9db1db5e7940526900591a5434[\s\S]*end \$pre\$/)
  expect(body2).toMatch(/do \$rb\$[\s\S]*1c92e4add6b3bc266114261881856a20[\s\S]*s2205 part 2 read-back/)
  expect(body2).toContain('grant execute on function security.fee_schedule_prepublication_proof_v1(uuid, uuid[], text, boolean) to service_role;')
  expect(body2).not.toMatch(/create or replace function security\.(fee_schedule_search_gate_open_v1|pilot_write_valid|fee_schedule_expected_basis_v1)/)
  // release 271 section 7: the trigger records a failing gate step as one event with its error, and still never stops the validator's insert
  const tg2 = body2.slice(body2.indexOf('create or replace function security.fee_schedule_gate_on_validation_tg_v1('), body2.indexOf('$function$;', body2.indexOf('create or replace function security.fee_schedule_gate_on_validation_tg_v1(')))
  expect(tg2).toContain("jsonb_build_object('verdict', 'pre_publication', 'outcome', 'error', 'source_id', s.source_id, 'error', left(sqlerrm, 300), 'sqlstate', sqlstate,")
  expect(tg2).toContain("exception when others then null;  -- fixed: recording the error never stops the validator's insert either")
  expect(tg2).toContain("perform security.fee_schedule_prepublication_proof_v1(s.source_id, s.courses,")
  expect(proof2).toContain("when security.fee_basis_family_v1(f.basis) is distinct from security.fee_basis_family_v1(reg.expected_basis) then 'basis_not_as_registered'")
  expect(proof2).not.toContain('written_before_receipt')
  expect(proof2).toContain("when la.id is not null and la.action <> 'pilot_write_v1' and coalesce(la.after_status, '') <> 'active' then 'latest_receipt_withdrawal'")
  expect(proof2).toContain("where (e.detail->>'contract' = 'pilot_write_v1' or e.action = 'pilot_write_v1') and e.area = 'fees' and e.detail->>'row_id' = f.id::text")
  expect(proof2).toContain("and not (coalesce(e.detail->>'contract', '') = 'pilot_write_v1' or e.action = 'pilot_write_v1')")
  expect(proof2).toMatch(/order by x\.id desc limit 1\) la on true/)
  expect(proof2).toContain("and rc.detail->>'method' = 'schedule_verified' and rc.detail->>'source_id' = p_source::text))")
  for (const why of ['no_receipt', 'receipt_not_this_list', 'changed_after_receipt', 'differs_from_receipt', 'registration_missing', 'year_not_registered',
    'audience_not_international', 'code_not_registered', 'manually_locked', 'not_validated', 'superseded']) expect(proof2).toContain(`'${why}'`)
  expect(proof2).toContain("if v_gate is not null then  -- only a source with no gate row is opened")
  expect(proof2).toContain("when lo.state = 'cannot_validate' and lo.reason = 'consumer_not_showing' and lo.missing = array['consumer_showing']::text[] then null")
  expect(body2).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger)\b|\btruncate\b|create\s+temp/i)
  expect(body2).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body2).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\.|\b20[0-9]{2}\b(?! Dec| AEDT)/i)  // RULE 0 section 5
})
