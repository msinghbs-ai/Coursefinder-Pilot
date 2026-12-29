// Guards: CF-247 s2240 IntakeGate-IdentityStep2 widened (COORD-S1 release 417 §2): the intake writers and security.intake_fill_gate_v2 step 2 accept a page when security.course_identity_v2 gives exactly this course by any GOLD2 step; a printed register code goes through step 2a as before; an ambiguity, contradiction or stated absence of a register code (A14) still stops; RULE 0 §3 and §5.
// Source contract on the migration (no database). The rolled-back database proofs are supabase/tests/s2240_intake_gate_identity_step2.sql and s2240_intake_gate_identity_au_trial_a.sql and _b.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217229833_cf247_s2240_intake_gate_identity_step2.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2240_intake_gate_identity_step2.sql', 'utf8')
const aus = ['a', 'b'].map((h) => fs.readFileSync(`supabase/tests/s2240_intake_gate_identity_au_trial_${h}.sql`, 'utf8'))
const fnOf = (name) => { const i = body.search(new RegExp(`create or replace function security\\.${name}\\(`, 'i')); return body.slice(i, body.indexOf('$function$', body.indexOf('$function$', i) + 10)) }

test('housekeeping header; live md5 of every replaced function checked first; nothing dropped, deleted or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: the printed-register-code-only identity step/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(sql).toMatch(/^-- Guards: tests\/uat\/cf-247-s2240-intake-gate-identity-step2-contract\.spec\.mjs/m)
  expect(body.match(/create or replace function/gi)).toHaveLength(4)
  for (const [sig, md5] of [['intake_fill_gate_v2\\(uuid,text\\[\\],text,text,boolean,text\\[\\],integer\\)', 'bd47c134595aa9613b6adf0dec929c7a'],
    ['reader_job_admit_intakes_v1\\(uuid,jsonb\\)', '1fc501f2e77e97910eae4ff55d875298'],
    ['admit_now_intakes_v1\\(uuid,uuid\\[\\],uuid,uuid\\)', '5b4f1aec2918dde907e4dbf2ad4715f7'],
    ['intake_read_names_course_v1\\(uuid,text,jsonb,text\\)', 'c4b3b009f9c65587466ccaa122eee4b6']]) {
    expect(body).toMatch(new RegExp(`oid = 'security\\.${sig}'::regprocedure\\) is distinct from '${md5}'`))
  }
  expect(body).not.toMatch(/create\s+(temp|table|index|view|trigger)|alter\s+table/i)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+|\btruncate\b/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/cron\.(schedule|unschedule|alter_job)|platform_toolset_settings|reader_rule_set_v1\(/)
  expect(body).toMatch(/revoke all on function security\.intake_read_names_course_v2\(uuid, text, jsonb, text, uuid\) from public, anon, authenticated, service_role;/)
})

test('v2 is v1 or exactly this course by the stored copy\'s identity; the two intake writers call it; v1 and the view binders are untouched', () => {
  const v2 = fnOf('intake_read_names_course_v2')
  expect(v2).toMatch(/select coalesce\(security\.intake_read_names_course_v1\(p_course, p_code, p_output, p_url\), false\)\s+or \(/)
  expect(v2).toMatch(/security\.course_identity_v2\(c\.provider_id, p_evidence\) s\s+where c\.id = p_course\) is not distinct from array\[p_course\]/)
  expect(fnOf('reader_job_admit_intakes_v1')).toMatch(/security\.intake_read_names_course_v2\(g\.course_id, c\.course_code, res\.output, g\.url, res\.evidence_id\) names_course/)
  expect(fnOf('reader_job_admit_intakes_v1')).not.toMatch(/intake_read_names_course_v1\(/)
  expect(fnOf('admit_now_intakes_v1')).toMatch(/security\.intake_read_names_course_v2\(z\.course_id, z\.course_code, z\.output, z\.url, z\.evidence_id\)/)
  expect(fnOf('admit_now_intakes_v1')).not.toMatch(/intake_read_names_course_v1\(/)
  expect(body).not.toMatch(/create or replace function security\.(intake_read_names_course_v1|intake_view_bound_course_v1|field_view_bound_course_v1)\(/i)
})

test('gate step 2: a printed own code goes through step 2a as before; otherwise exactly this course by identity, else COURSE_IDENTITY_UNRESOLVED', () => {
  const g = fnOf('intake_fill_gate_v2')
  expect(g).toMatch(/if v_code is not null and upper\(v_code\) = upper\(coalesce\(i\.course_code, ''\)\) then[\s\S]*?return jsonb_build_object\('hold', 'VARIANT_MISMATCH'\);\s+end if;\s+elsif \(select array_agg\(s\.course_id\) from security\.course_identity_v2\(i\.provider_id, i\.evidence_id\) s\) is distinct from array\[i\.course_id\] then\s+return jsonb_build_object\('hold', 'COURSE_IDENTITY_UNRESOLVED'\);\s+end if;/)
  for (const later of ['OFFICIAL_COURSE_BINDING_MISSING', 'AUDIENCE_DOMESTIC_VIEW', 'INTERNATIONAL_VIEW_UNPROVED', 'AUDIENCE_INTERNATIONAL_EXCLUDED', 'TARGET_YEAR_UNPROVED', 'TERM_FAMILY_NOT_BOUND', 'DEADLINE_HEDGE_RULE_NOT_SET']) expect(g).toContain(`'${later}'`)
  // RULE 0 §5: no university, address, course code or country literal in the migration
  expect(body).not.toMatch(/https?:|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-|'AU'|'NZ'/)
  expect(body).toMatch(/do \$post\$[\s\S]*a definition is not as written[\s\S]*end \$post\$/)
})

test('the rolled-back proofs: the New Zealand university before and after, the gate by reason, the two A14 pages, the Australian gains by university', () => {
  expect(dbt).toMatch(/^-- Guards: CF-247 s2240/)
  expect(dbt).toMatch(/s2240 \(B\): v1 already names/)
  expect(dbt).toMatch(/s2240 \(C\): a row proved by identity still holds at step 2/)
  expect(dbt).toMatch(/s2240 \(C\): a row with no own identity got past step 2/)
  expect(dbt).toMatch(/'096442B', '022342G'/)
  expect(dbt).toMatch(/raise exception 'CF-DBTEST-PASSED s2240/)
  for (const au of aus) {
    expect(au).toMatch(/^-- Guards: CF-247 s2240/)
    expect(au).toMatch(/'by_university'/)
    expect(au).toMatch(/raise exception 'CF-DBTEST-PASSED s2240 AU trial [AB]/)
  }
  expect(aus[0]).toMatch(/c\.provider_id::text < '8'/)
  expect(aus[1]).toMatch(/c\.provider_id::text >= '8'/)
  for (const t of [dbt, ...aus]) expect(t).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
})
