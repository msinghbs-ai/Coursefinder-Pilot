// Guards: CF-247 s2205 FeeSchedule-PublishOrder (COORD-S1 release 266 §2; name approved by COORD-S1 under the Platform Admin's 26 Dec 2026 item 2 delegation): a fee list source's search gate opens only from the pre-publication proof (verdict a) of its whole active and held cohort, and only where it has no gate row; a blocked gate is never touched; consumer_not_showing is never a pass (the validator, verdict b, is untouched); one failing row keeps the gate shut and is named; a second run changes nothing.
// Part 2 (COORD-S1 release 267 sections 1 and 2): the basis is compared by family and each row is judged by its latest receipt.
// Part 3 (COORD-S1 release 278 sections 1 and 2, release 280 section 1): a withdrawn row that is not shown leaves the cohort, named; one proof per source per
// validator run, at the end of the run's transaction, reading that run's outcomes.
// Part 4 (COORD-S1 release 283 section 1): only a withdrawal by contract (setting fees.cohort_withdrawal_actions) leaves the cohort; any other receipt on a row
// that is not active keeps blocking as held_row_<status>.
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

const sql3 = fs.readFileSync('supabase/migrations/20261217227990_cf247_s2205_fee_schedule_publish_order_part3.sql', 'utf8')
const body3 = sql3.replace(/^--.*$/gm, '')
const fn3 = (name) => { const i = body3.indexOf(`create or replace function ${name}(`); return body3.slice(i, body3.indexOf('$function$;', i)) }
const proof3 = fn3('security.fee_schedule_prepublication_proof_v1'), tg3 = fn3('security.fee_schedule_gate_on_validation_tg_v1'), run3 = fn3('security.fee_schedule_gate_after_run_tg_v1')

test('part 3: withdrawn and not shown leaves the cohort, named; still active keeps the gate shut; one proof per source at the end of the run; housekeeping; no catalogue value', () => {
  expect(sql3).toMatch(/^-- Replaces: security\.fee_schedule_prepublication_proof_v1 body \(s2205 part 2; same signature\)/m)
  expect(sql3).toMatch(/^-- Retires: nothing$/m)
  expect(body3).toMatch(/do \$pre\$[\s\S]*993af7aa10500a0aa7b67a45e5792771[\s\S]*2beeea4e51880180d0dcbf50b27e1357[\s\S]*a7cc02ffaf65781091a46f63fea45340[\s\S]*end \$pre\$/)
  expect(body3).toMatch(/do \$rb\$[\s\S]*1c92e4add6b3bc266114261881856a20[\s\S]*s2205 part 3 read-back/)
  // release 278 section 1: a rightly withdrawn row (latest receipt a withdrawal and status not active) leaves the cohort, named; still active: shut
  expect(proof3).toContain("when la.id is not null and la.action <> 'pilot_write_v1' and coalesce(la.after_status, '') <> 'active' and f.status <> 'active' then 'withdrawn_not_shown'")
  expect(proof3.indexOf("then 'withdrawn_not_shown'")).toBeLessThan(proof3.indexOf("then 'latest_receipt_withdrawal'"))
  expect(proof3).toContain("filter (where z.why is not null and z.why <> 'withdrawn_not_shown')")
  expect(proof3).toContain("array_agg(distinct z.course_id) filter (where z.why is distinct from 'withdrawn_not_shown')")
  expect(proof3).toContain("'withdrawn_not_shown', v_wd")
  for (const why of ['no_receipt', 'receipt_not_this_list', 'changed_after_receipt', 'differs_from_receipt', 'registration_missing', 'year_not_registered',
    'audience_not_international', 'basis_not_as_registered', 'code_not_registered', 'manually_locked', 'not_validated', 'superseded', 'latest_receipt_withdrawal']) expect(proof3).toContain(`'${why}'`)
  expect(proof3).toContain("if v_gate is not null then  -- only a source with no gate row is opened")
  expect(proof3).toContain("when lo.state = 'cannot_validate' and lo.reason = 'consumer_not_showing' and lo.missing = array['consumer_showing']::text[] then null")
  // release 278 section 1 and release 280 section 1: the statement trigger only marks; the proof runs once per source at the end of the run
  expect(tg3).not.toContain('fee_schedule_prepublication_proof_v1(')
  expect(tg3).toContain("perform set_config('cf247.fee_gate_marks', v_marks::text, true);")
  expect(tg3).toContain("perform security.fee_schedule_search_gate_open_v1(s.source_id, s.valid_courses,")
  expect(tg3).toContain("q.requested_at >= coalesce(v_at, '-infinity'::timestamptz)")
  expect(run3).toContain("if v_mark is not null and new.id < coalesce((v_mark->>'last')::bigint, 0) then return null; end if;")
  expect(run3).toContain("perform security.fee_schedule_prepublication_proof_v1(v_source, v_courses,")
  expect(run3).toContain("exception when others then null;  -- fixed: recording the error never stops the commit either")
  expect(body3).toMatch(/create constraint trigger fee_schedule_gate_after_run after insert on pipeline\.pilot_write_outcomes\s+deferrable initially deferred for each row/)
  expect(body3).toContain("revoke all on function security.fee_schedule_gate_after_run_tg_v1() from public, anon, authenticated;")
  expect(body3).toContain("'security.fee_schedule_gate_after_run_tg_v1', 'L3 publish'")
  expect(body3).not.toMatch(/create or replace function security\.(fee_schedule_search_gate_open_v1|pilot_write_valid|fee_schedule_expected_basis_v1)/)
  expect(body3).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger)\b|\btruncate\b|create\s+temp/i)
  expect(body3).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body3).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\.|\b20[0-9]{2}\b(?! Dec| AEDT)/i)  // RULE 0 section 5
  // the rolled-back database test: older cases one receipt per run; the new cases deferred, ended as a commit ends a firing
  expect(dbt).toContain('set constraints pipeline.fee_schedule_gate_after_run immediate;')
  for (const k of ['s2205 (J)', 's2205 (K)', 's2205 (L)', 's2205 (M)', 's2205 (T)']) expect(dbt).toContain(k)
  expect(dbt).toContain('set constraints pipeline.fee_schedule_gate_after_run deferred;')
})

// Part 4 (COORD-S1 release 283 section 1): only a withdrawal by contract leaves the cohort; any other receipt on a row that is not active blocks.
const sql4 = fs.readFileSync('supabase/migrations/20261217228030_cf247_s2205_fee_schedule_publish_order_part4.sql', 'utf8')
const body4 = sql4.replace(/^--.*$/gm, '')
const proof4 = body4.slice(body4.indexOf('create or replace function security.fee_schedule_prepublication_proof_v1('), body4.indexOf('$function$;', body4.indexOf('create or replace function security.fee_schedule_prepublication_proof_v1(')))

test('part 4: a withdrawal by contract (a setting) leaves the cohort; any other receipt on a row that is not active blocks as held_row_<status>; housekeeping', () => {
  expect(sql4).toMatch(/^-- Replaces: security\.fee_schedule_prepublication_proof_v1 body \(part 3, md5 290e074c; same signature\)$/m)
  expect(sql4).toMatch(/^-- Retires: nothing$/m)
  expect(body4).toMatch(/do \$pre\$[\s\S]*290e074ce50964b33476a855becf404e[\s\S]*end \$pre\$/)
  expect(body4).toMatch(/do \$rb\$[\s\S]*1c92e4add6b3bc266114261881856a20[\s\S]*s2205 part 4 read-back/)
  expect(body4).toContain("values ('pipeline', 'fees.cohort_withdrawal_actions', 'Fee lists: receipt actions that withdraw a row from a list''s cohort',")
  expect(body4).toContain("'list', '[\"value_withdraw\"]'::jsonb, null, null, 'actions', 1118,")
  expect(proof4).toContain("v_wd_actions := coalesce(security.pipeline_list_v1('fees.cohort_withdrawal_actions', '[]'::jsonb), '{}'::text[]);")
  expect(proof4).toContain("when la.id is not null and la.action <> 'pilot_write_v1' and la.action = any (v_wd_actions)\n                    and coalesce(la.after_status, '') <> 'active' and f.status <> 'active' then 'withdrawn_not_shown'")
  expect(proof4).toContain("when la.id is not null and la.action <> 'pilot_write_v1' and f.status <> 'active' then 'held_row_' || f.status")
  expect(proof4.indexOf("then 'withdrawn_not_shown'")).toBeLessThan(proof4.indexOf("then 'held_row_' || f.status\n               when la.id"))
  expect(proof4.indexOf("and f.status <> 'active' then 'held_row_' || f.status")).toBeLessThan(proof4.indexOf("then 'latest_receipt_withdrawal'"))
  expect(proof4).not.toContain("la.action <> 'pilot_write_v1' and coalesce(la.after_status, '') <> 'active' and f.status <> 'active' then 'withdrawn_not_shown'")  // the part 3 defect is gone
  expect(body4).not.toMatch(/create or replace function security\.(fee_schedule_gate_on_validation_tg_v1|fee_schedule_gate_after_run_tg_v1|fee_schedule_search_gate_open_v1|pilot_write_valid)/)
  expect(body4).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger)\b|\btruncate\b|create\s+temp/i)
  expect(body4).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body4).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\./i)  // RULE 0 section 5
  for (const k of ['s2205 (N)', 's2205 (O)', 's2205 (P)', 'held_row_unverified', 'fees.cohort_withdrawal_actions']) expect(dbt).toContain(k)
})

// Part 5 (COORD-S1 release 286 section 1): every row the list wrote stays in the cohort; a retired row whose latest receipt is its own write blocks, named;
// a row superseded by a governed supersession route (a setting) leaves the cohort the same way a withdrawal does. With s2207's underscore (section 2).
const sql5 = fs.readFileSync('supabase/migrations/20261217228050_cf247_s2205_fee_schedule_publish_order_part5.sql', 'utf8')
const body5 = sql5.replace(/^--.*$/gm, '')
const proof5 = body5.slice(body5.indexOf('create or replace function security.fee_schedule_prepublication_proof_v1('), body5.indexOf('$function$;', body5.indexOf('create or replace function security.fee_schedule_prepublication_proof_v1(')))

test('part 5: a retired list row on its own write blocks as held_row_<status>_own_write; a governed supersession (a setting) leaves the cohort, named; housekeeping', () => {
  expect(sql5).toMatch(/^-- Replaces: security\.fee_schedule_prepublication_proof_v1 body \(part 4, md5 5f8d3112; same signature\); public\.svc_fee_schedule_apply_verified_v1 body \(s2208, md5 6cb8cb79; same signature\)$/m)
  expect(sql5).toMatch(/^-- Retires: nothing$/m)
  expect(body5).toMatch(/do \$pre\$[\s\S]*5f8d31125aea1b96ac2540c815f2ec8e[\s\S]*6cb8cb79695133271ba7404f05896320[\s\S]*end \$pre\$/)
  expect(body5).toMatch(/do \$rb\$[\s\S]*1c92e4add6b3bc266114261881856a20[\s\S]*s2205 part 5 read-back/)
  expect(body5).toContain("values ('pipeline', 'fees.cohort_supersession_actions', ")
  expect(body5).toContain("'list', '[\"course_fee_year_relabel\", \"fee_slot_replace\"]'::jsonb, null, null, 'actions', 1119,")
  expect(proof5).toContain("v_sup_actions := coalesce(security.pipeline_list_v1('fees.cohort_supersession_actions', '[]'::jsonb), '{}'::text[]);")
  expect(proof5).toContain("where e.area = 'fees' and e.action = any (v_sup_actions)) x")
  expect(proof5).toContain("then e.detail->'superseded_row_ids' else '[]'::jsonb end) k(row_id)")
  expect(proof5).toContain("when sp.id is not null and sp.id >= coalesce(la.id, 0) and f.status = 'superseded' then 'superseded_not_shown'")
  expect(proof5).toContain("when f.status = any (v_retired) then 'held_row_' || f.status || '_own_write'")
  expect(proof5).toContain("or (rc.detail->>'method' = 'schedule_verified' and rc.detail->>'source_id' = p_source::text))")
  expect(proof5).not.toContain("or (la.action <> 'pilot_write_v1' and coalesce(la.after_status, '') <> 'active'")  // (a): no longer dropped before the CASE
  // part 4 is kept: a withdrawal by contract, then held_row_<status>, before the own-write branch
  expect(proof5).toContain("when la.id is not null and la.action <> 'pilot_write_v1' and la.action = any (v_wd_actions)")
  expect(proof5.indexOf("then 'superseded_not_shown'")).toBeLessThan(proof5.indexOf("then 'withdrawn_not_shown'"))
  expect(proof5.indexOf("and f.status <> 'active' then 'held_row_' || f.status")).toBeLessThan(proof5.indexOf("'_own_write'"))
  expect(proof5).toContain("filter (where coalesce(z.why, '') not in ('withdrawn_not_shown', 'superseded_not_shown'))")
  expect((proof5.match(/'superseded_not_shown', v_sup/g) || []).length).toBe(6)  // every answer and record names the rows that left
  expect(body5).not.toMatch(/create or replace function security\.(fee_schedule_gate_on_validation_tg_v1|fee_schedule_gate_after_run_tg_v1|fee_schedule_search_gate_open_v1|pilot_write_valid)/)
  expect(body5).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger)\b|\btruncate\b|create\s+temp/i)
  expect(body5).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body5).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\.|\b20[0-9]{2}\b/i)  // RULE 0 section 5
  for (const k of ['s2205 (Q)', 's2205 (R)', 's2205 (S)', 's2205 (U)', 'held_row_inactive_own_write', 'held_row_superseded_own_write', 'superseded_not_shown', 'fees.cohort_supersession_actions']) expect(dbt).toContain(k)
})
