// Guards: CF-247 s2220 AdmitNow-AdmitStepOutcomes (COORD-S1 release 262 §4 and release 277 §3, with release 290 §2 and release 297 §4): an admit step that writes nothing records one held outcome per course of its scope with the reader's own reason, and its counts are never null; a switch-on of a field's version after a read's job was submitted makes that bound copy due once, for that field only; an Admit now unit in its read phase says what it waits for.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2220_admit_step_outcomes.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228180_cf247_s2220_admit_step_outcomes.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const cut = (start) => { const i = sql.indexOf(start); return sql.slice(i, sql.indexOf('$function$;', i)) }
const admit = cut('CREATE OR REPLACE FUNCTION security.mdg_cycle_admit_v1')
const due = cut('CREATE OR REPLACE FUNCTION security.read_due_v1')
const status = cut('CREATE OR REPLACE FUNCTION public.admit_now_status_v1')
const empty = sql.slice(sql.indexOf('create or replace function security.mdg_cycle_admit_empty_v1'), sql.indexOf('revoke all on function security.mdg_cycle_admit_empty_v1'))
const wait = sql.slice(sql.indexOf('create or replace function security.admit_now_read_wait_v1'), sql.indexOf('revoke all on function security.admit_now_read_wait_v1'))
const dbt = fs.readFileSync('supabase/tests/s2220_admit_step_outcomes.sql', 'utf8')

test('housekeeping header, guarded bodies, post checks; nothing dropped, deleted or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: the null counts and dropped note of an empty admit step/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  for (const m of ['975b3a77e6cf976f274151ab248649a1', 'e8c8775582cdd1f9e2b63ad9b9d75a0a', '3cd1c5c0b9d26e77626d972a443e8f66'])
    expect(body).toMatch(new RegExp(`do \\$guard\\$[\\s\\S]*${m}[\\s\\S]*end \\$guard\\$`))
  expect(body).toMatch(/do \$post\$[\s\S]*the admit step outcomes are not in place[\s\S]*the switch-on due rule is not in place[\s\S]*the read wait is not in place[\s\S]*the validator qualified set moved[\s\S]*the D74 build key moved[\s\S]*end \$post\$/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|view|trigger|column|constraint|index)\b|\btruncate\b|create\s+temp|insert\s+into\s+(?!pipeline\.mdg_cycle_writes)/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/cron\.schedule|platform_toolset_settings/)
  for (const f of ['security.mdg_cycle_admit_empty_v1(uuid, text, jsonb, uuid[])', 'security.admit_now_read_wait_v1(uuid)']) {
    expect(sql).toContain(`revoke all on function ${f} from public, anon, authenticated;`)
    expect(sql).toContain(`comment on function ${f} is 'CF-247 s2220`)
  }
  for (const f of [admit, due, status, empty, wait]) expect(f).toMatch(/SET search_path TO ''|set search_path to ''/)
  // the validator's qualified set is not redefined
  expect(body).not.toMatch(/function\s+security\.(pilot_write_validate_v1|pilot_write_validate_batch_v1|pilot_write_receipt_target_v1|fee_plausibility_row_v1|pilot_write_recover_v1|pilot_write_validator_md5_v1)\b/i)
})

test('release 277 §3: an empty writer result records held:<reader status> per course of its scope; counts and held are never null', () => {
  expect(empty).toContain("when p_domain = 'fees' then coalesce(nullif(btrim(r.output->>'fee_status'), ''), 'no_fee_reading')")
  expect(empty).toContain("else coalesce(nullif(btrim(r.output->>'intake_status'), ''), 'no_intake_reading') end) k")
  expect(empty).toContain("when r.status <> 'ok' then 'read_' || r.status")
  expect(empty).toContain('and (p_courses is null or g.course_id = any (p_courses))')
  expect(empty).toContain("jsonb_typeof(p_result #> '{admit,counts}') = 'object' then null")
  expect(empty).toContain("'key', 'held:' || per.k, 'n', 1")
  // a field outside the write scope passes no courses
  expect(admit).toMatch(/security\.mdg_cycle_admit_empty_v1\(jb::uuid, 'fees', v_f,\s+case when security\.ondemand_write_scope_allows_v1\(v_ws, 'fees'\) then security\.ondemand_write_scope_courses_v1\(v_ws, 'fees'\) else '\{\}'::uuid\[\] end\)/)
  expect(admit).toMatch(/security\.mdg_cycle_admit_empty_v1\(jb::uuid, 'intakes', v_i,\s+case when security\.ondemand_write_scope_allows_v1\(v_ws, 'intakes'\) then security\.ondemand_write_scope_courses_v1\(v_ws, 'intakes'\) else '\{\}'::uuid\[\] end\)/)
  for (const d of [['f', 'fe'], ['i', 'ie']]) {
    expect(admit).toContain(`'outcomes', coalesce(v_${d[1]}->'outcomes', security.admit_writer_outcomes_v1(v_${d[0]} #> '{admit,rows}'))`)
    expect(admit).toContain(`'held', coalesce(v_${d[0]}->'held', '0'::jsonb)`)
    expect(admit).toContain(`'counts', coalesce(v_${d[1]}->'counts', v_${d[0]}->'admit'->'counts', '{}'::jsonb), 'note', v_${d[0]}->'note'`)
  }
  // the writers, the fence and the write attribution are not touched
  expect(admit).toContain("security.reader_job_admit_fees_governed_v2(jb::uuid, 'mdg_cycle:' || p_cycle, security.ondemand_write_scope_courses_v1(v_ws, 'fees'))")
  expect(admit).toContain('insert into pipeline.mdg_cycle_writes (cycle_id, job_id, domain, course_id, row_id)')
})

test('release 290 §2: a switch-on after the read was submitted makes the copy due once, for that field; the hash alone never decides it', () => {
  const rule = due.slice(due.indexOf('CF-247 s2220 (release 290 §2)'))
  expect(rule).toMatch(/if v_on is not null and v_job_at < v_on then\s+return jsonb_build_object\('due', true, 'why', 'switched_on_after_read', 'module', v_mod/)
  // it sits inside the switched-on module branch, after the version proof, so it is per field and only for a switched-on module
  expect(due.indexOf("'switched_on_after_read'")).toBeGreaterThan(due.indexOf("'why', 'module_switched_on'"))
  expect(due.indexOf("'switched_on_after_read'")).toBeLessThan(due.indexOf("'why', 'rules_changed', 'field'"))
  expect(due).toContain("if v_act is not null then")
})

test('release 297 §4: a unit in its read phase says what it waits for; additive key; read-only', () => {
  expect(status).toContain("'waiting_on', case when u.state = 'running' and u.phase = 'read' then security.admit_now_read_wait_v1(u.id) end")
  for (const w of ['READ_REQUEST_MISSING', 'READ_SETTLED_CHECK_DUE', 'RUN_IN_PROGRESS', 'RUN_START_PENDING', 'RUNS_ENDED_SETTLE_DUE']) expect(wait).toContain(`'${w}'`)
  expect(wait).toContain("from pipeline.university_run_steps s where s.run_id = ru.id order by s.id desc limit 1")
  expect(wait).toMatch(/^stable$/m)
  expect(wait).not.toMatch(/\b(update|insert|delete)\b/i)
})

test('the rolled-back test covers the five parts on live rows and ends with the marker', () => {
  for (const k of ['(A)', '(E)', '(W)', '(C)', 'CF-DBTEST-PASSED s2220', '8f8dd5d4-b7a7-4c60-ac1e-bc5a2dbe487f', 'ac1588ca-3b9a-4312-897a-2c9eb6e558dd',
                   '74da72c7-11de-49ec-8177-e26be48650a5', "'switched_on_after_read'", 'RUN_IN_PROGRESS', 'READ_SETTLED_CHECK_DUE',
                   '1c92e4add6b3bc266114261881856a20', '719137ef2ba5062606911eb48a9f99fa']) expect(dbt).toContain(k)
  expect(dbt).not.toMatch(/create\s+temp/i)
})
